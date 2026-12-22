#!/usr/bin/env bash
# Scenario B - deployment verification. Works however the stack was deployed (Komodo or CLI).
# Output: $RESULTS_DIR/step1_<timestamp>.txt (default: results/)
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
RESULTS_DIR=${RESULTS_DIR:-results}
mkdir -p "$RESULTS_DIR"
TS=$(date +%Y%m%d_%H%M%S)
OUT="$RESULTS_DIR/step1_$TS.txt"
exec > >(tee "$OUT") 2>&1

TMP=$(mktemp -d)
cleanup() { docker unpause p1-scenario-b-upf >/dev/null 2>&1; rm -rf "$TMP"; }
trap cleanup EXIT

PASS=0; FAIL=0
sec()   { printf '\n==================== %s ====================\n' "$*"; }
run()   { echo "\$ $*"; "$@"; echo; }
check() { local name=$1; shift
          if "$@" >/dev/null 2>&1; then echo "  [PASS] $name"; PASS=$((PASS+1))
          else echo "  [FAIL] $name"; FAIL=$((FAIL+1)); fi; }
# no grep -q here: with pipefail, an early exit kills docker logs (SIGPIPE) and fails a matching check
logs_have() { docker logs "p1-scenario-b-$1" 2>&1 | grep -iE "$2" >/dev/null; }
ue() { docker exec p1-scenario-b-ue "$@"; }

sec "Containers and networks"
run docker ps -a --filter name=p1-scenario-b- --format 'table {{.Names}}\t{{.State}}\t{{.Status}}'
run docker logs --tail 3 p1-scenario-b-provision
run ip -br addr show type bridge
for c in ue gnb amf smf upf iperf3; do
  echo "# $c"; run docker exec "p1-scenario-b-$c" ip -br -4 addr
done
echo "# nginx"; run docker exec p1-scenario-b-nginx ip -4 addr
run docker exec p1-scenario-b-ue ip route
run docker exec p1-scenario-b-upf ip route
run docker exec p1-scenario-b-nginx ip route
run sysctl net.bridge.bridge-nf-call-iptables
run iptables -nvL FORWARD

sec "Control-plane evidence (logs)"
check "N2: gNB NG Setup successful"      logs_have gnb 'NG Setup procedure is successful'
check "N4: PFCP associated (UPF)"        logs_have upf 'PFCP associated'
check "UE registration successful"       logs_have ue  'Initial Registration is successful'
check "UE PDU session established"       logs_have ue  'PDU Session establishment is successful'
for p in "ue 25" "gnb 15" "amf 20" "smf 20" "upf 15"; do
  set -- $p; echo; echo "--- $1 (last $2 lines)"; docker logs --tail "$2" "p1-scenario-b-$1" 2>&1
done
echo
check "uesimtun0 has a 10.45.x address"  sh -c "docker exec p1-scenario-b-ue ip -4 addr show uesimtun0 | grep -q 'inet 10\.45\.'"
check "UE route to N6 uses uesimtun0"    sh -c "docker exec p1-scenario-b-ue ip route get 10.20.6.20 | grep -q uesimtun0"

sec "End-to-end tests from the UE"
run ue ping -c 5 10.20.6.20
check "ICMP UE -> nginx"                 ue ping -c 3 -W 2 10.20.6.20
run ue iperf3 -c 10.20.6.21 -t 5
check "iperf3 TCP"                       ue iperf3 -c 10.20.6.21 -t 2
run ue iperf3 -c 10.20.6.21 -u -b 10M -t 5
check "iperf3 UDP"                       ue iperf3 -c 10.20.6.21 -u -b 1M -t 2

sec "Proof that application traffic uses the 5G user plane"
MARK="probe-$TS"
tcpdump -i br-n3 -U -nn -w "$TMP/n3.pcap" udp port 2152 2>/dev/null & P3=$!
tcpdump -i br-n6 -U -nn -w "$TMP/n6.pcap" tcp port 80   2>/dev/null & P6=$!
sleep 2
run ue curl -sS --max-time 5 -o /dev/null -w \
  'HTTP %{http_code} size=%{size_download}B connect=%{time_connect}s total=%{time_total}s remote=%{remote_ip}:%{remote_port}\n' \
  "http://10.20.6.20/?$MARK"
sleep 2; kill $P3 $P6; wait $P3 $P6 2>/dev/null
echo "--- N3 (outer IP / UDP 2152)";  tcpdump -nn -r "$TMP/n3.pcap" 2>/dev/null | head -n 12
echo "--- N6 (plain IP)";             tcpdump -nn -r "$TMP/n6.pcap" 2>/dev/null | head -n 12
echo "--- nginx access log";          docker logs p1-scenario-b-nginx 2>&1 | grep "$MARK"
echo
check "request visible inside GTP-U on N3" sh -c "tcpdump -nn -A -r $TMP/n3.pcap | grep -q $MARK"
check "request visible on N6"              sh -c "tcpdump -nn -A -r $TMP/n6.pcap | grep -q $MARK"
check "nginx sees a 10.45.x client"        sh -c "docker logs p1-scenario-b-nginx 2>&1 | grep $MARK | grep -q '^10\.45\.'"

sec "Negative test: UPF paused"
docker pause p1-scenario-b-upf >/dev/null
if ue curl -sS --max-time 4 -o /dev/null http://10.20.6.20/; then
  echo "  [FAIL] UE still reaches nginx without the UPF (bypass!)"; FAIL=$((FAIL+1))
else
  echo "  [PASS] UE cannot reach nginx without the UPF"; PASS=$((PASS+1))
fi
docker unpause p1-scenario-b-upf >/dev/null
sleep 3
check "reachable again after unpause"      ue curl -sSf --max-time 5 -o /dev/null http://10.20.6.20/

sec "Summary"
echo "PASS=$PASS FAIL=$FAIL"
echo "Saved to $OUT"
[[ $FAIL -eq 0 ]]
