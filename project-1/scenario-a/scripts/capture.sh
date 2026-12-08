#!/usr/bin/env bash
# Scenario A - Step 2: ICMP, TCP, UDP and HTTP traffic captured along the path.
#   sudo bash scripts/capture.sh
# Points: P1 ue-eth0 (UE), P2 core-acc (after the access router), P3 host-core (after the core),
#         P4 br-dn (after the host), P5 server eth0 (inside the container)
# Output: $RESULTS_DIR/step2_<time>/ ; then: python3 analysis/step2_hops.py results/step2_<time>
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."

APP=10.0.4.10
PERF=10.0.4.20
NGINX=first-scenario-a-nginx
IPERF=first-scenario-a-iperf3
ue()  { ip netns exec ue "$@"; }
say() { echo "[$(date -u +%H:%M:%S)] $*"; }

for ns in ue access core; do
  ip netns list | grep -w "$ns" >/dev/null || { echo "Namespace $ns is missing: run scripts/setup.sh"; exit 1; }
done
for c in $NGINX $IPERF; do
  [[ $(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null) == true ]] || { echo "Container $c is not running"; exit 1; }
done
ue ping -c 1 -W 2 "$APP" >/dev/null || { echo "UE cannot reach nginx: run scripts/verify.sh"; exit 1; }

OUT="${RESULTS_DIR:-results}/step2_$(date -u +%Y%m%d_%H%M%S)"
mkdir -p "$OUT/pcap"
CAPS=()
LOSS_ON=0
stop_caps() {
  local p
  sleep 1
  for p in "${CAPS[@]}"; do kill -TERM "$p" 2>/dev/null; done
  for p in "${CAPS[@]}"; do wait "$p" 2>/dev/null; done
  CAPS=()
}
cleanup() {
  local p
  for p in "${CAPS[@]}"; do kill -TERM "$p" 2>/dev/null; done
  [[ $LOSS_ON -eq 1 ]] && ip netns exec core tc qdisc del dev core-acc root 2>/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# test_run <name> <snaplen> <server container> <command run in the UE...>
test_run() {
  local name=$1 snap=$2 server=$3 pre pid; shift 3
  pre="$OUT/pcap/$name"
  pid=$(docker inspect -f '{{.State.Pid}}' "$server")
  say "traffic: $name"
  local opts=(-nn -U -B 8192 -s "$snap" -Z root)
  ip netns exec ue   tcpdump -i ue-eth0  "${opts[@]}" -w "${pre}_p1.pcap" 2>/dev/null & CAPS+=($!)
  ip netns exec core tcpdump -i core-acc "${opts[@]}" -w "${pre}_p2.pcap" 2>/dev/null & CAPS+=($!)
  tcpdump -i host-core "${opts[@]}" -w "${pre}_p3.pcap" 2>/dev/null & CAPS+=($!)
  tcpdump -i br-dn     "${opts[@]}" -w "${pre}_p4.pcap" 2>/dev/null & CAPS+=($!)
  nsenter -t "$pid" -n tcpdump -i eth0 "${opts[@]}" -w "${pre}_p5.pcap" 2>/dev/null & CAPS+=($!)
  sleep 2
  { echo "\$ $*"; ue "$@"; echo "exit code: $?"; } >"$OUT/$name.txt" 2>&1
  stop_caps
}

test_run icmp      0 $NGINX ping -c 10 "$APP"
test_run icmp-1000 0 $NGINX ping -c 5 -s 1000 "$APP"
test_run icmp-2000 0 $NGINX ping -c 3 -s 2000 "$APP"      # larger than the MTU: fragments
test_run http      0 $NGINX curl -sS --max-time 5 -o /dev/null -w \
  'HTTP %{http_code} size=%{size_download}B connect=%{time_connect}s ttfb=%{time_starttransfer}s total=%{time_total}s local=%{local_ip}:%{local_port}\n' \
  "http://$APP/?step2"
docker logs --since 1m $NGINX 2>&1 | grep 'step2' >"$OUT/http_server-log.txt"      # application-side evidence
test_run tcp     128 $IPERF iperf3 -c "$PERF" -t 3 -b 20M
test_run udp     128 $IPERF iperf3 -c "$PERF" -u -t 3 -b 10M

# Unsuccessful communication, two kinds
test_run fail-closed-port 0 $NGINX curl -sS --max-time 3 -o /dev/null "http://$APP:81/"
LOSS_ON=1      # replies lost on the way back: core -> access direction only
ip netns exec core tc qdisc add dev core-acc root netem loss 100% || exit 1
test_run fail-no-reply 0 $NGINX ping -c 3 -W 1 "$APP"
ip netns exec core tc qdisc del dev core-acc root && LOSS_ON=0
ue ping -c 2 -W 2 "$APP" >"$OUT/fail-no-reply_recovery.txt" 2>&1 || say "WARNING: no reply after removing the loss"

{
  echo "Scenario A - Step 2 capture $(date -u +%FT%TZ)"
  for ns in ue access core; do
    echo "== $ns"; ip netns exec "$ns" ip -br link; ip netns exec "$ns" ip -br -4 addr; ip netns exec "$ns" ip neigh
  done
  echo "== host"; ip -br link show host-core; ip -br link show br-dn; ip -br link show master br-dn
  ip neigh show dev host-core; ip neigh show dev br-dn
} >"$OUT/interfaces.txt" 2>&1

if command -v tshark >/dev/null; then
  say "decoding"
  show() { local title=$1 f=$2; shift 2
           printf '\n== %s (%s)\n' "$title" "${f#"$OUT"/}"; tshark -n -r "$f" "$@" 2>/dev/null | head -n 30; }
  icmp=(-T fields -E header=y -e frame.time_relative -e ip.src -e ip.dst -e ip.ttl -e ip.len -e icmp.type -e icmp.ident -e icmp.seq -e ip.frag_offset)
  tcp=(-T fields -E header=y -e frame.time_relative -e ip.src -e tcp.srcport -e ip.dst -e tcp.dstport -e tcp.flags.str -e tcp.seq -e tcp.ack -e tcp.len -e http.request.uri -e http.response.code)
  udp=(-T fields -E header=y -e frame.time_relative -e ip.src -e udp.srcport -e ip.dst -e udp.dstport -e udp.length)
  {
    for t in icmp icmp-2000 http tcp udp fail-closed-port fail-no-reply; do
      show "$t: protocol hierarchy at P1" "$OUT/pcap/${t}_p1.pcap" -q -z io,phs
    done
    show "ICMP at UE"             "$OUT/pcap/icmp_p1.pcap"      "${icmp[@]}"
    show "ICMP at server"         "$OUT/pcap/icmp_p5.pcap"      "${icmp[@]}"
    show "ICMP 2000 B at UE"      "$OUT/pcap/icmp-2000_p1.pcap" "${icmp[@]}"
    show "HTTP at UE"             "$OUT/pcap/http_p1.pcap"      "${tcp[@]}"
    show "HTTP at server"         "$OUT/pcap/http_p5.pcap"      "${tcp[@]}"
    show "iperf3 TCP at UE"       "$OUT/pcap/tcp_p1.pcap"       "${tcp[@]}"
    show "iperf3 UDP at UE"       "$OUT/pcap/udp_p1.pcap"       -Y udp "${udp[@]}"
    show "closed port at UE"      "$OUT/pcap/fail-closed-port_p1.pcap" "${tcp[@]}"
    show "no reply, at UE"        "$OUT/pcap/fail-no-reply_p1.pcap"    "${icmp[@]}"
    show "no reply, at server"    "$OUT/pcap/fail-no-reply_p5.pcap"    "${icmp[@]}"
  } >"$OUT/decoded.txt"
else say "tshark not installed: skipping decoded.txt"; fi

[[ -n ${SUDO_USER:-} ]] && chown -R "$SUDO_USER": "$OUT"
say "done: $OUT ($(du -sh "$OUT" | cut -f1))"
