#!/usr/bin/env bash
# Scenario B - Step 2 captures at observation points P1-P7 plus SBI, with matching logs.
#
#   sudo bash scripts/capture.sh            # startup procedures + user traffic
#   sudo bash scripts/capture.sh startup    # only registration / PDU session (restarts the stack)
#   sudo bash scripts/capture.sh traffic    # only ICMP / TCP / UDP / HTTP (no restarts)
#   sudo bash scripts/capture.sh decode results/step2_<time>   # rewrite decoded.txt only
#
# Output: $RESULTS_DIR/step2_<timestamp>/ (default results/). Works with Komodo or CLI deployments.
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."

MODE=${1:-all}
case $MODE in all|startup|traffic|decode) ;; *) echo "Usage: $0 [all|startup|traffic|decode <dir>]"; exit 1;; esac

NFS="nrf scp udr udm ausf pcf nssf bsf upf smf amf"
APP=10.20.6.20
PERF=10.20.6.21
# Leave Prometheus scrapes out of the captures
NOMON="not (tcp port 9090 or tcp port 9100 or tcp port 9115)"
SIDECARS="ue-probe ue-node gnb-node upf-node"
if [[ $MODE == decode ]]; then
  OUT=${2:?Usage: $0 decode results/step2_<time>}
  OUT=${OUT%/}
fi

TS=$(date +%Y%m%d_%H%M%S)
[[ $MODE == decode ]] || OUT="${RESULTS_DIR:-results}/step2_$TS"

# Optional decoded message lists (apt install tshark). Reads $OUT, writes $OUT/decoded.txt
decode_all() {
  local NAS=()
  tshark -o nas-5gs.null_decipher:TRUE -v >/dev/null 2>&1 && NAS=(-o nas-5gs.null_decipher:TRUE)
  dec() { local title=$1 f=$2 max=$3; shift 3
          [[ -e $f ]] || return 0
          printf '
== %s (%s)
' "$title" "${f#"$OUT"/}"; tshark -n -r "$f" "$@" 2>/dev/null | head -n "$max"; }
  {
    dec "N2: NGAP / NAS" "$OUT/startup/p2_n2.pcap" 100 "${NAS[@]}" -Y ngap
    dec "N4: PFCP"       "$OUT/startup/p4_n4.pcap" 100 -Y 'pfcp && pfcp.msg_type > 2'
    # NF registration traffic first, then everything else (authentication, subscriber data, session, policy)
    local sbi=(-d tcp.port==7777,http2 -T fields -e frame.time_relative -e ip.src -e ip.dst
               -e http2.headers.method -e http2.headers.path)
    dec "SBI: procedures (without NF management)" "$OUT/startup/sbi.pcap" 300         "${sbi[@]}" -Y 'http2.headers.path && !(http2.headers.path contains "/nnrf-nfm/")'
    dec "SBI: NF registration and subscriptions" "$OUT/startup/sbi.pcap" 40         "${sbi[@]}" -Y 'http2.headers.path contains "/nnrf-nfm/"'
    local t flt
    for t in icmp http tcp udp; do
      flt=ip; [[ $t == udp ]] && flt=udp.port==5201
      dec "$t on N3 (GTP-U)" "$OUT/traffic/${t}_p3_n3.pcap" 12 -Y "$flt"
      dec "$t on N6"         "$OUT/traffic/${t}_p5_n6.pcap" 12 -Y "$flt"
      dec "$t protocol hierarchy on N3" "$OUT/traffic/${t}_p3_n3.pcap" 40 -q -z io,phs
    done
  } >"$OUT/decoded.txt"
}

PIDS=()
RESTART_NEEDED=0

say() { echo "[$(date +%H:%M:%S)] $*"; }
ue()  { docker exec p1-scenario-b-ue "$@"; }

# cap <file.pcap> <snaplen> <interface> [container]   (with container: capture inside its namespace)
cap() {
  local file=$1 snap=$2 ifc=$3 ctr=${4:-} pre=()
  if [[ -n $ctr ]]; then
    local pid; pid=$(docker inspect -f '{{.State.Pid}}' "p1-scenario-b-$ctr")
    pre=(nsenter -t "$pid" -n)
  fi
  # -Z root: keep write access to the results directory
  "${pre[@]}" tcpdump -i "$ifc" -nn -U -B 8192 -s "$snap" -Z root -w "$file" "$NOMON" 2>"$file.log" &
  PIDS+=($!)
}

stop_caps() {
  sleep 2
  local p
  for p in "${PIDS[@]}"; do kill -TERM "$p" 2>/dev/null; done
  for p in "${PIDS[@]}"; do wait "$p" 2>/dev/null; done
  PIDS=()
}

cleanup() {
  local p
  for p in "${PIDS[@]}"; do kill -TERM "$p" 2>/dev/null; done
  if [[ $RESTART_NEEDED -eq 1 ]]; then
    say "interrupted: starting stopped containers again"
    for c in $NFS gnb ue; do docker start "p1-scenario-b-$c" >/dev/null; done
    sleep 15
  fi
  # Sidecars must rejoin the current namespaces, and the probe must run again
  [[ ${MONITORING_TOUCHED:-0} -eq 1 ]] && sidecar restart $SIDECARS
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# wait_for <description> <timeout s> <command...>
wait_for() {
  local what=$1 limit=$2; shift 2
  local end=$((SECONDS + limit))
  until "$@" >/dev/null 2>&1; do
    if (( SECONDS >= end )); then say "TIMEOUT waiting for $what"; return 1; fi
    sleep 1
  done
  say "ok: $what"
}
# no grep -q: with pipefail an early exit would fail a matching check
logged()  { docker logs --since "$SINCE" "p1-scenario-b-$1" 2>&1 | grep "$2" >/dev/null; }
healthy() { [[ $(docker inspect -f '{{.State.Health.Status}}' "p1-scenario-b-$1") == healthy ]]; }
# sidecar <docker action> <name...> : does nothing if monitoring is not deployed
sidecar() {
  local action=$1 c; shift
  for c in "$@"; do
    docker inspect "p1-scenario-b-$c" >/dev/null 2>&1 && docker "$action" "p1-scenario-b-$c" >/dev/null
  done
  return 0
}

if [[ $MODE == decode ]]; then
  command -v tshark >/dev/null || { echo "tshark is not installed"; exit 1; }
  decode_all; echo "written: $OUT/decoded.txt"; exit 0
fi

for c in $NFS gnb ue nginx iperf3 mongodb; do
  docker inspect "p1-scenario-b-$c" >/dev/null 2>&1 || { echo "Container p1-scenario-b-$c not found. Deploy the stack first."; exit 1; }
done
command -v tcpdump >/dev/null || { echo "tcpdump is not installed"; exit 1; }

mkdir -p "$OUT/startup" "$OUT/traffic" "$OUT/logs"
SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# ---------------------------------------------------------------- startup procedures
if [[ $MODE != traffic ]]; then
  say "stopping UE, gNB and core network functions (MongoDB and data network stay up)"
  RESTART_NEEDED=1
  MONITORING_TOUCHED=1
  sidecar stop $SIDECARS
  docker stop -t 5 p1-scenario-b-ue p1-scenario-b-gnb >/dev/null
  for c in $NFS; do docker stop -t 5 "p1-scenario-b-$c" >/dev/null; done
  SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # Capture before anything starts: HTTP/2 on the SBI can only be decoded from the first packet
  cap "$OUT/startup/p1_ran.pcap" 0 br-ran
  cap "$OUT/startup/p2_n2.pcap"  0 br-n2
  cap "$OUT/startup/p3_n3.pcap"  0 br-n3
  cap "$OUT/startup/p4_n4.pcap"  0 br-n4
  cap "$OUT/startup/sbi.pcap"    0 br-sbi
  sleep 2

  say "starting core network functions"
  for c in $NFS; do docker start "p1-scenario-b-$c" >/dev/null; done
  # Wait for every NF, so that this capture shows a clean registration
  for c in amf smf ausf udm udr pcf nssf bsf; do
    wait_for "$c registered with NRF" 90 logged "$c" "NF registered \[Heartbeat"
  done
  wait_for "PFCP association (N4)" 60 logged upf "PFCP associated"
  sleep 3

  say "starting gNB (NG Setup)"
  docker start p1-scenario-b-gnb >/dev/null
  wait_for "N2 association" 60 healthy gnb
  sleep 3

  say "starting UE (registration, PDU session)"
  docker start p1-scenario-b-ue >/dev/null
  RESTART_NEEDED=0
  wait_for "PDU session" 90 healthy ue || { stop_caps; echo "No PDU session; captures kept in $OUT"; exit 1; }
  sleep 3
  stop_caps
  sidecar restart $SIDECARS
fi

# ---------------------------------------------------------------- user traffic
# traffic_test <name> <snaplen> <extra point: nginx|iperf3> <command run in the UE...>
traffic_test() {
  local name=$1 snap=$2 server=$3 pre="$OUT/traffic/$1"; shift 3
  say "traffic: $name"
  cap "${pre}_ue-tun.pcap" "$snap" uesimtun0 ue       # inner packet before encapsulation
  cap "${pre}_p1_ran.pcap" "$snap" br-ran
  cap "${pre}_p3_n3.pcap"  "$snap" br-n3
  cap "${pre}_p5_n6.pcap"  "$snap" br-n6
  local point=p6; [[ $server == iperf3 ]] && point=p7
  cap "${pre}_${point}_${server}.pcap" "$snap" n6 "$server"
  sleep 2
  { echo "\$ $*"; ue "$@"; echo "exit code: $?"; } >>"${pre}.txt" 2>&1
  stop_caps
}

if [[ $MODE != startup ]]; then
  wait_for "PDU session" 30 healthy ue || exit 1
  MONITORING_TOUCHED=1
  sidecar stop ue-probe       # its ping and HTTP probes would mix into the traffic captures
  traffic_test icmp      0 nginx  ping -c 10 "$APP"
  traffic_test icmp-1000 0 nginx  ping -c 5 -s 1000 "$APP"
  traffic_test http      0 nginx  curl -sS --max-time 5 -o /dev/null -w \
    'HTTP %{http_code} size=%{size_download}B connect=%{time_connect}s ttfb=%{time_starttransfer}s total=%{time_total}s local=%{local_ip}:%{local_port}\n' \
    "http://$APP/?step2-$TS"
  # Rate-limited and headers only (128 B), so the files stay small enough for the repository
  traffic_test tcp     128 iperf3 iperf3 -c "$PERF" -t 3 -b 20M
  traffic_test udp     128 iperf3 iperf3 -c "$PERF" -u -t 3 -b 10M
  sidecar restart ue-probe
fi

# ---------------------------------------------------------------- logs and summary
say "saving logs"
strip_ansi() { sed 's/\x1b\[[0-9;]*m//g'; }
for c in $NFS gnb ue nginx iperf3; do
  docker logs --since "$SINCE" "p1-scenario-b-$c" 2>&1 | strip_ansi >"$OUT/logs/$c.log"
done

say "writing summary"
{
  echo "Scenario B - Step 2 capture $TS (mode: $MODE)"
  echo
  # veth indexes change on every container restart, so record the mapping of this run
  for n in ran n2 n3 sbi n4 n6; do
    echo "== Network p1-scenario-b-$n"
    docker network inspect "p1-scenario-b-$n" --format       'bridge={{index .Options "com.docker.network.bridge.name"}} subnet={{range .IPAM.Config}}{{.Subnet}}{{end}}{{range .Containers}}{{println}}  {{.Name}} {{.IPv4Address}}{{end}}'
    echo "-- host ports of br-$n"
    ip -br link show master "br-$n"
  done
  echo
  echo "== Container interfaces (name@ifN: N is the index of the host-side veth)"
  ip -o link show | awk -F': ' '/veth/{print "  host " $1 ": " $2}'
  for c in ue gnb amf smf upf nginx iperf3; do
    echo "-- $c"; docker exec "p1-scenario-b-$c" ip link show | grep -E '^[0-9]+:'
  done
  echo
  echo "== Packets per file (captured / dropped by kernel)"
  for f in "$OUT"/startup/*.pcap "$OUT"/traffic/*.pcap; do
    [[ -e $f ]] || continue
    printf '%-45s %8s / %s\n' "${f#"$OUT"/}" \
      "$(awk '/packets captured/{print $1}' "$f.log")" \
      "$(awk '/dropped by kernel/{print $1}' "$f.log")"
  done
  echo
  echo "Note: veth offloads are left enabled, so checksums may look wrong and TCP segments"
  echo "may appear larger than the MTU in captures."
} >"$OUT/summary.txt" 2>&1
rm -f "$OUT"/startup/*.pcap.log "$OUT"/traffic/*.pcap.log

if command -v tshark >/dev/null; then decode_all; else say "tshark not installed: skipping decoded.txt"; fi

[[ -n ${SUDO_USER:-} ]] && chown -R "$SUDO_USER": "$OUT"
say "done: $OUT ($(du -sh "$OUT" | cut -f1))"
