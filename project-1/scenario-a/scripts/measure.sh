#!/usr/bin/env bash
# Scenario A - Step 3: baseline and degraded conditions, repeated. Saves raw output only.
#   sudo bash scripts/measure.sh quick    # one short repetition to check the mechanics (about 4 min)
#   sudo bash scripts/measure.sh          # full series: 3 repetitions of 7 conditions (about 20 min)
# Needs the topology (scripts/setup.sh) and the Docker services.
# Output: $RESULTS_DIR/step3_<time>/ ; analyse from the scenario-a directory with:
#   python3 ../scenario-b/analysis/step3_analyze.py results/step3_<time>
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."

MODE=${1:-full}
case $MODE in
  full)  REPS=${REPS:-3}; PING_COUNT=20; DURATION=10; HTTP_COUNT=20;;
  quick) REPS=1;          PING_COUNT=5;  DURATION=3;  HTTP_COUNT=5;;
  *) echo "Usage: $0 [quick]"; exit 1;;
esac
UDP_RATE=${UDP_RATE:-30M}              # same offered load as Scenario B
APP=10.0.4.10
PERF=10.0.4.20
UE_IP=10.0.1.10
NGINX=first-scenario-a-nginx
IPERF=first-scenario-a-iperf3
CONDITIONS="none:baseline access-core:delay core-host:delay access-core:loss core-host:loss access-core:rate core-host:rate"

ue()     { ip netns exec ue "$@"; }
say()    { echo "[$(date -u +%H:%M:%S)] $*"; }
impair() { bash scripts/impair.sh "$@"; }

for ns in ue access core; do
  ip netns list | grep -w "$ns" >/dev/null || { echo "Namespace $ns is missing: run scripts/setup.sh"; exit 1; }
done
for c in $NGINX $IPERF; do
  [[ $(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null) == true ]] || { echo "Container $c is not running"; exit 1; }
done
ue ping -c 1 -W 2 "$APP" >/dev/null && ue ping -c 1 -W 2 "$PERF" >/dev/null ||
  { echo "UE cannot reach the services: run scripts/verify.sh"; exit 1; }
modprobe -a sch_netem sch_tbf || { echo "This kernel has no sch_netem / sch_tbf module"; exit 1; }
SERVER_PID=$(docker inspect -f '{{.State.Pid}}' $IPERF)

OUT="${RESULTS_DIR:-results}/step3_$(date -u +%Y%m%d_%H%M%S)"
mkdir -p "$OUT/runs"
CAPS=()
stop_caps() {
  local p
  [[ ${#CAPS[@]} -gt 0 ]] || return 0
  sleep 1
  for p in "${CAPS[@]}"; do kill -TERM "$p" 2>/dev/null; done
  for p in "${CAPS[@]}"; do wait "$p" 2>/dev/null; done
  CAPS=()
}
cleanup() { stop_caps; impair clear >/dev/null; }
trap cleanup EXIT
trap 'exit 130' INT TERM
impair clear >/dev/null || exit 1

{
  echo "start_utc=$(date -u +%FT%TZ) mode=$MODE reps=$REPS ping_count=$PING_COUNT duration_s=$DURATION http_count=$HTTP_COUNT"
  echo "udp_rate=$UDP_RATE ue_ip=$UE_IP"
  echo "kernel=$(uname -r)"; tc -V
  echo "client: $(iperf3 --version | head -1)"
  echo "server: $(docker exec $IPERF iperf3 --version | head -1)"
  echo "loadavg=$(cat /proc/loadavg)"
  echo "scenario_b_containers_running=$(docker ps -q --filter name=scenario-b- | wc -l)"
  docker ps --format '{{.Names}} {{.Image}}' --filter name=first-scenario-a
} >"$OUT/environment.txt" 2>&1

# cap <file> <snaplen> <interface> [namespace]
cap() {
  local pre=()
  [[ -n ${4:-} ]] && pre=(ip netns exec "$4")
  "${pre[@]}" tcpdump -i "$3" -nn -U -B 8192 -s "$2" -Z root -w "$1" >/dev/null 2>&1 &
  CAPS+=($!)
}
# Capture points: at the UE, and after each of the two impaired links
cap_points() { # <prefix> <snaplen>
  cap "$1_ue.pcap"   "$2" ue-eth0  ue
  cap "$1_core.pcap" "$2" core-acc core
  cap "$1_host.pcap" "$2" host-core
}

# Kernel counters that explain TCP retransmissions: drops, reordering and unnecessary resends
WANTED="RcvbufErrors RetransSegs TCPDSACKRecv TCPDSACKOfoRecv TCPSACKReorder TCPLostRetransmit TCPSpuriousRTOs"
WANTED="$WANTED TCPRcvQDrop TCPBacklogDrop PruneCalled TCPOFODrop"
snmp() { # <test> <when> <where> <snmp or netstat file> : CSV lines test,when,where,name,value
  awk -v t="$1" -v w="$2" -v c="$3" -v wanted="$WANTED" '
    BEGIN { n = split(wanted, list, " "); for (i=1;i<=n;i++) want[list[i]] = 1 }
    $1=="Udp:" || $1=="Tcp:" || $1=="TcpExt:" {
      if (!($1 in seen)) { seen[$1]=1; for (i=2;i<=NF;i++) name[$1,i]=$i; next }
      for (i=2;i<=NF;i++) if (name[$1,i] in want) print t "," w "," c "," name[$1,i] "," $i }' "$4"
}
softnet_dropped() { # packets dropped by the kernel receive backlog (all namespaces, hex per CPU)
  local d s=0 _
  while read -r _ d _; do s=$((s + 0x$d)); done <"${1:-/proc/net/softnet_stat}"
  echo "$s"
}
counters() { # <test> <before|after>
  local loc ns dev
  snmp "$1" "$2" ue <(ue cat /proc/net/snmp)
  snmp "$1" "$2" ue <(ue cat /proc/net/netstat)
  snmp "$1" "$2" server "/proc/$SERVER_PID/net/snmp"
  snmp "$1" "$2" server "/proc/$SERVER_PID/net/netstat"
  echo "$1,$2,host,softnet_dropped,$(softnet_dropped)"
  for loc in access-core core-host; do
    ns=access dev=acc-core; [[ $loc == core-host ]] && ns=core dev=core-host
    ip netns exec "$ns" tc -s qdisc show dev "$dev" |
      awk -v t="$1" -v w="$2" -v c="$loc" '$1=="Sent" { gsub(/[(,]/,"")
        print t "," w "," c ",qdisc_sent," $4; print t "," w "," c ",qdisc_dropped," $7; exit }'
  done
}

http_loop() { # <count> <pause s>
  ue sh -c 'i=0; while [ $i -lt '"$1"' ]; do i=$((i+1))
      curl -s -o /dev/null --max-time 5 -w "%{http_code},%{time_connect},%{time_starttransfer},%{time_total},%{size_download},%{exitcode}\n" http://'"$APP"'/
      sleep '"$2"'
    done'
}
# Ping and HTTP while iperf3 is loading the link
loaded_probes() { # <run dir>
  sleep 1
  ue ping -c $(((DURATION - 2) * 5)) -i 0.2 -W 2 "$APP" >"$1/ping_load.txt" 2>&1 &
  http_loop $((DURATION - 2)) 1 >"$1/http_load.csv" 2>&1
  wait
}

# One iperf3 test with its drop counters; a failed attempt is repeated once
iperf_run() { # <tcp|udp> <run dir> <iperf3 args...>
  local test=$1 dir=$2 try before after probes=; shift 2
  for try in 1 2; do
    before=$(counters "$test" before)
    if [[ $test == udp ]]; then loaded_probes "$dir" & probes=$!; fi
    ue timeout $((DURATION + 30)) iperf3 -c "$PERF" -t "$DURATION" -J --connect-timeout 5000 "$@" >"$dir/$test.json" 2>&1
    after=$(counters "$test" after)
    [[ -n $probes ]] && wait "$probes"
    grep -q '"error"' "$dir/$test.json" || break
    say "    iperf3 $test error (try $try): $(grep '"error"' "$dir/$test.json" | tr -s ' \t' ' ')"
    [[ $try -eq 2 ]] || sleep 8
  done
  printf '%s\n%s\n' "$before" "$after" >>"$dir/counters.csv"
  echo "${test}_attempts=$try" >>"$dir/meta.txt"
}

run_condition() { # <rep> <location> <kind>
  local rep=$1 loc=$2 kind=$3 dir="$OUT/runs/r$1_$2_$3" desc="no impairment" rtt
  mkdir -p "$dir"
  say "rep $rep/$REPS: $loc $kind"
  if [[ $loc == none ]]; then impair clear >/dev/null || exit 1
  else desc=$(impair apply "$loc" "$kind") || { echo "$desc"; exit 1; }; fi
  sleep 5

  # Is the condition really there? Stop rather than record a mislabelled run
  rtt=$(ue ping -c 3 -W 2 "$APP" | awk -F'/' '/^rtt|^round-trip/ {print int($5)}')
  if [[ $kind == delay && ${rtt:-0} -lt 40 ]]; then echo "Delay not visible (avg ${rtt:-?} ms)"; exit 1; fi
  if [[ $kind == baseline && ${rtt:-999} -gt 20 ]]; then echo "Baseline RTT is ${rtt:-?} ms; something is still impaired"; exit 1; fi

  { echo "scenario=A"; echo "rep=$rep"; echo "location=$loc"; echo "kind=$kind"; echo "udp_rate=$UDP_RATE"; echo "ue_ip=$UE_IP"
    echo "cap_points=ue,core,host"; echo "cap_labels=UE,core,host"
    echo "direction=uplink"; echo "condition=$desc"; echo "start_utc=$(date -u +%FT%TZ)"; } >"$dir/meta.txt"
  : >"$dir/counters.csv"

  if [[ $rep -eq 1 ]]; then cap_points "$dir/cap" 200; sleep 2; fi
  ue ping -c "$PING_COUNT" -i 0.2 -W 2 "$APP" >"$dir/ping.txt" 2>&1
  http_loop "$HTTP_COUNT" 0 >"$dir/http.csv" 2>&1
  stop_caps

  if [[ $rep -eq 1 ]]; then    # TCP packet evidence: a short rate-limited transfer, headers only
    cap_points "$dir/tcpcap" 96; sleep 2
    ue timeout 30 iperf3 -c "$PERF" -t 3 -b 20M >"$dir/tcpcap_iperf3.txt" 2>&1
    stop_caps; sleep 2
  fi

  iperf_run tcp "$dir"
  sleep 3
  iperf_run udp "$dir" -u -b "$UDP_RATE"

  ip netns exec access tc -s qdisc show dev acc-core >"$dir/qdisc.txt"
  ip netns exec core tc -s qdisc show dev core-host >>"$dir/qdisc.txt"
  echo "end_utc=$(date -u +%FT%TZ)" >>"$dir/meta.txt"
  impair clear >/dev/null || exit 1
  sleep 5
}

# Interleaved: every condition once per repetition, so slow drift is not mistaken for an effect
for ((rep = 1; rep <= REPS; rep++)); do
  for c in $CONDITIONS; do run_condition "$rep" "${c%%:*}" "${c##*:}"; done
done

echo "end_utc=$(date -u +%FT%TZ)" >>"$OUT/environment.txt"
[[ -n ${SUDO_USER:-} ]] && chown -R "$SUDO_USER": "$OUT"
say "done: $OUT ($(du -sh "$OUT" | cut -f1))"
