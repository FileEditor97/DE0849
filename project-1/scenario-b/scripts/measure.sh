#!/usr/bin/env bash
# Scenario B - Step 3: baseline and degraded conditions, repeated. Saves raw output only.
#   sudo bash scripts/measure.sh quick    # one short repetition to check the mechanics (about 4 min)
#   sudo bash scripts/measure.sh          # full series: 3 repetitions of 7 conditions (about 20 min)
# Output: $RESULTS_DIR/step3_<time>/ ; analyse with: python3 analysis/step3_analyze.py <that directory>
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."

MODE=${1:-full}
case $MODE in
  full)  REPS=${REPS:-3}; PING_COUNT=20; DURATION=10; HTTP_COUNT=20;;
  quick) REPS=1;          PING_COUNT=5;  DURATION=3;  HTTP_COUNT=5;;
  *) echo "Usage: $0 [quick]"; exit 1;;
esac
UDP_RATE=${UDP_RATE:-30M}              # offered UDP load, above the 20 Mbit/s limit on purpose
APP=10.20.6.20                         # nginx
PERF=10.20.6.21                        # iperf3 server
CONDITIONS="none:baseline n3:delay n6:delay n3:loss n6:loss n3:rate n6:rate"
NOMON="not (tcp port 9090 or tcp port 9100 or tcp port 9115)"

ue()     { docker exec p1-scenario-b-ue "$@"; }
pid_of() { docker inspect -f '{{.State.Pid}}' "p1-scenario-b-$1"; }
say()    { echo "[$(date -u +%H:%M:%S)] $*"; }
impair() { bash scripts/impair.sh "$@"; }

for c in ue gnb upf nginx iperf3 pushgateway; do
  [[ $(docker inspect -f '{{.State.Running}}' "p1-scenario-b-$c" 2>/dev/null) == true ]] ||
    { echo "Container p1-scenario-b-$c is not running"; exit 1; }
done
[[ $(docker inspect -f '{{.State.Health.Status}}' p1-scenario-b-ue) == healthy ]] || { echo "UE has no PDU session"; exit 1; }
modprobe -a sch_netem sch_tbf || { echo "This kernel has no sch_netem / sch_tbf module"; exit 1; }
command -v tc >/dev/null && command -v tcpdump >/dev/null || { echo "tc and tcpdump are required"; exit 1; }
UE_IP=$(ue ip -4 -o addr show uesimtun0 | awk '{split($4,a,"/"); print a[1]}')
[[ -n $UE_IP ]] || { echo "No address on uesimtun0"; exit 1; }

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
  echo "kernel=$(uname -r)"; tc -V; ue iperf3 --version | head -1
  docker ps --filter name=p1-scenario-b- --format '{{.Names}} {{.Image}}'
} >"$OUT/environment.txt" 2>&1

# cap <file> <interface> [container]
cap() {
  local pre=()
  [[ -n ${3:-} ]] && pre=(nsenter -t "$(pid_of "$3")" -n)
  "${pre[@]}" tcpdump -i "$2" -nn -U -s 200 -Z root -w "$1" "$NOMON" >/dev/null 2>&1 &
  CAPS+=($!)
}

# counters <test> <before|after> : appends CSV lines test,when,where,name,value
counters() {
  local c loc pid
  for c in ue gnb upf; do
    pid=$(pid_of "$c")
    # /proc/<pid>/net/snmp shows the counters of that container's network namespace
    awk -v t="$1" -v w="$2" -v c="$c" '
      $1=="Udp:" || $1=="Tcp:" {
        if (!($1 in seen)) { seen[$1]=1; for (i=2;i<=NF;i++) name[$1,i]=$i; next }
        for (i=2;i<=NF;i++) if (name[$1,i]=="RcvbufErrors" || name[$1,i]=="RetransSegs")
          print t "," w "," c "," name[$1,i] "," $i }' "/proc/$pid/net/snmp"
  done
  for loc in n3 n6; do
    c=gnb; [[ $loc == n6 ]] && c=upf
    nsenter -t "$(pid_of "$c")" -n tc -s qdisc show dev "$loc" |
      awk -v t="$1" -v w="$2" -v c="$loc" '$1=="Sent" { gsub(/[(,]/,"")
        print t "," w "," c ",qdisc_sent," $4; print t "," w "," c ",qdisc_dropped," $7; exit }'
  done
}

# Ping and HTTP while iperf3 is loading the link: what an application would notice
loaded_probes() { # <run dir>
  sleep 1
  ue ping -c $(((DURATION - 2) * 5)) -i 0.2 -W 2 "$APP" >"$1/ping_load.txt" 2>&1 &
  ue sh -c 'i=0; while [ $i -lt '"$((DURATION - 2))"' ]; do i=$((i+1))
      curl -s -o /dev/null --max-time 5 -w "%{http_code},%{time_connect},%{time_starttransfer},%{time_total},%{size_download},%{exitcode}
" http://'"$APP"'/
      sleep 1
    done' >"$1/http_load.csv" 2>&1
  wait
}

# One iperf3 test with its drop counters. A failed attempt (e.g. a lost setup packet) is repeated once,
# and only the counters of the attempt that is kept are recorded.
iperf_run() { # <tcp|udp> <run dir> <iperf3 args...>
  local test=$1 dir=$2 try before after probes=; shift 2
  for try in 1 2; do
    before=$(counters "$test" before)
    if [[ $test == udp ]]; then loaded_probes "$dir" & probes=$!; fi
    docker exec p1-scenario-b-ue timeout $((DURATION + 30)) iperf3 -c "$PERF" -t "$DURATION" -J --connect-timeout 5000 "$@" >"$dir/$test.json" 2>&1
    after=$(counters "$test" after)
    [[ -n $probes ]] && wait "$probes"
    grep -q '"error"' "$dir/$test.json" || break
    say "    iperf3 $test error (try $try): $(grep '"error"' "$dir/$test.json" | tr -s ' 	' ' ')"
    [[ $try -eq 2 ]] || sleep 8
  done
  printf '%s
%s
' "$before" "$after" >>"$dir/counters.csv"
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

  { echo "rep=$rep"; echo "location=$loc"; echo "kind=$kind"; echo "udp_rate=$UDP_RATE"; echo "ue_ip=$UE_IP"
    echo "direction=uplink"; echo "condition=$desc"; echo "start_utc=$(date -u +%FT%TZ)"; } >"$dir/meta.txt"
  : >"$dir/counters.csv"

  if [[ $rep -eq 1 ]]; then    # packet captures for the first repetition only
    cap "$dir/cap_ue-tun.pcap" uesimtun0 ue
    cap "$dir/cap_n3.pcap" br-n3
    cap "$dir/cap_n6.pcap" br-n6
    sleep 2
  fi
  counters ping before >>"$dir/counters.csv"
  ue ping -c "$PING_COUNT" -i 0.2 -W 2 "$APP" >"$dir/ping.txt" 2>&1
  counters ping after >>"$dir/counters.csv"

  counters http before >>"$dir/counters.csv"
  ue sh -c 'i=0; while [ $i -lt '"$HTTP_COUNT"' ]; do i=$((i+1))
      curl -s -o /dev/null --max-time 5 -w "%{http_code},%{time_connect},%{time_starttransfer},%{time_total},%{size_download},%{exitcode}\n" http://'"$APP"'/
    done' >"$dir/http.csv" 2>&1
  counters http after >>"$dir/counters.csv"
  stop_caps

  iperf_run tcp "$dir"
  sleep 3
  iperf_run udp "$dir" -u -b "$UDP_RATE"

  nsenter -t "$(pid_of gnb)" -n tc -s qdisc show dev n3 >"$dir/qdisc.txt"
  nsenter -t "$(pid_of upf)" -n tc -s qdisc show dev n6 >>"$dir/qdisc.txt"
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
