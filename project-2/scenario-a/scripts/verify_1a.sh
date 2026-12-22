#!/usr/bin/env bash
# Project 2, Scenario A, Phase 1A - verify the Project 1 5G baseline is the starting point.
# Run on the VM against the running Project 1 stack (containers p1-scenario-b-*), as root.
# Checks: UE registration, PDU session, uesimtun0 10.45.x, route 10.20.6.0/24 -> uesimtun0,
# route lookup for 10.20.6.20, UE -> nginx reachability, and route persistence after UE recreation.
# Output: $RESULTS_DIR/step1a_<timestamp>.txt (default: results/)
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
RESULTS_DIR=${RESULTS_DIR:-results}
mkdir -p "$RESULTS_DIR"
TS=$(date +%Y%m%d_%H%M%S)
OUT="$RESULTS_DIR/step1a_$TS.txt"
exec > >(tee "$OUT") 2>&1

PASS=0; FAIL=0
sec()   { printf '\n==================== %s ====================\n' "$*"; }
run()   { echo "\$ $*"; "$@"; echo; }
check() { local name=$1; shift
          if "$@" >/dev/null 2>&1; then echo "  [PASS] $name"; PASS=$((PASS+1))
          else echo "  [FAIL] $name"; FAIL=$((FAIL+1)); fi; }
ue() { docker exec p1-scenario-b-ue "$@"; }
# no grep -q on a pipe from docker logs (SIGPIPE under pipefail)
logs_have() { docker logs "p1-scenario-b-$1" 2>&1 | grep -iE "$2" >/dev/null; }
wait_for() { local n=$1 t=$2; shift 2; for ((i=0;i<t;i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }

sec "Environment"
run date -u
run docker version --format 'docker {{.Server.Version}}'
run docker ps --filter name=p1-scenario-b- --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'

sec "5G control plane"
check "gNB NG Setup successful (N2)"   logs_have gnb 'NG Setup procedure is successful'
check "UPF PFCP associated (N4)"       logs_have upf 'PFCP associated'
check "UE registration successful"     logs_have ue  'Initial Registration is successful'
check "UE PDU session established"     logs_have ue  'PDU Session establishment is successful'

sec "PDU session interface and routes (UE)"
run ue ip -4 -br addr show uesimtun0
run ue ip route
run ue ip route show 10.20.6.0/24
run ue ip route get 10.20.6.20
check "uesimtun0 has a 10.45.x address"        sh -c "docker exec p1-scenario-b-ue ip -4 addr show uesimtun0 | grep -q 'inet 10\.45\.'"
check "route 10.20.6.0/24 dev uesimtun0"       sh -c "docker exec p1-scenario-b-ue ip route show 10.20.6.0/24 | grep -q 'dev uesimtun0'"
check "route lookup 10.20.6.20 -> uesimtun0"   sh -c "docker exec p1-scenario-b-ue ip route get 10.20.6.20 | grep -q 'dev uesimtun0'"

sec "Reachability UE -> nginx through the PDU interface"
run ue ping -c 4 -I uesimtun0 10.20.6.20
check "ICMP via uesimtun0 to 10.20.6.20"       ue ping -c 3 -W 2 -I uesimtun0 10.20.6.20
check "HTTP from UE to nginx (200)"            sh -c "[ \"\$(docker exec p1-scenario-b-ue curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://10.20.6.20/)\" = 200 ]"

sec "Route persistence after UE container recreation"
# restart re-runs ue-start.sh; the route must return on its own (no manual ip route)
run docker restart p1-scenario-b-ue
check "UE container healthy again (<=90 s)"    wait_for ue 90 sh -c "[ \"\$(docker inspect -f '{{.State.Health.Status}}' p1-scenario-b-ue)\" = healthy ]"
run ue ip route show 10.20.6.0/24
check "route restored without manual action"   sh -c "docker exec p1-scenario-b-ue ip route show 10.20.6.0/24 | grep -q 'dev uesimtun0'"
check "UE reaches nginx again"                 wait_for ue 20 sh -c "docker exec p1-scenario-b-ue curl -sf --max-time 3 -o /dev/null http://10.20.6.20/"
run ue ip -4 -br addr show uesimtun0

sec "Phase 1A checkpoint"
echo "PASS=$PASS FAIL=$FAIL"
echo "Saved to $OUT"
[[ $FAIL -eq 0 ]] && echo "Checkpoint: UE reaches 10.20.6.20 through uesimtun0 - READY for 1B"
[[ $FAIL -eq 0 ]]
