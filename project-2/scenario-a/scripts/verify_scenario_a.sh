#!/usr/bin/env bash
# Project 2, Scenario A, Phase 1E - freeze the baseline. Entry gate for Scenario B.
# Run on the VM as root with the Project 1 stack running.
# Recreates the Project 2 containers (volumes are kept), restarts the UE once, then runs
# verify_1b.sh, verify_1c.sh and verify_1d.sh.
# Output: $RESULTS_DIR/baseline_<timestamp>/ with summary.txt, baseline.json and each step's files.
# Exit status 0 only if everything passed.
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
TS=$(date +%Y%m%d_%H%M%S)
DIR="${RESULTS_DIR:-results}/baseline_$TS"
mkdir -p "$DIR"
exec > >(tee "$DIR/summary.txt") 2>&1

UE=p1-scenario-b-ue
PASS=0; FAIL=0; STEPS=""
sec()   { printf '\n==================== %s ====================\n' "$*"; }
run()   { echo "\$ $*"; "$@"; echo; }
check() { local name=$1; shift
          if "$@" >/dev/null 2>&1; then echo "  [PASS] $name"; PASS=$((PASS+1))
          else echo "  [FAIL] $name"; FAIL=$((FAIL+1)); fi; }
wait_for() { local n=$1; shift; for ((i=0;i<n;i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
healthy() { [[ $(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null) == healthy ]]; }

[[ $(docker inspect -f '{{.State.Running}}' $UE 2>/dev/null) == true ]] || { echo "  [FAIL] Project 1 stack is not running"; exit 1; }

sec "Environment"
run date -u
commit=$(git -c safe.directory='*' rev-parse HEAD 2>/dev/null || echo unknown)
dirty=$(git -c safe.directory='*' status --porcelain -- . ':!results' 2>/dev/null | wc -l)
echo "commit $commit, uncommitted files in scenario-a: $dirty"
run docker version --format 'docker {{.Server.Version}}'

sec "Clean start"
# .env is missing only on a first run; verify_1b.sh creates it
[[ -f .env ]] && run docker compose down
run docker restart $UE

sec "5G path"
check "UE healthy again (<=90 s)"       wait_for 90 healthy $UE
check "gNB healthy (N2 association up)" healthy p1-scenario-b-gnb
run docker exec $UE ip -4 -br addr show uesimtun0
check "route 10.20.6.20 -> uesimtun0"   sh -c "docker exec $UE ip route get 10.20.6.20 | grep -q 'dev uesimtun0'"

# each step prints its own checks and writes its own file into $DIR
for step in 1b 1c 1d; do
  sec "Step $step"
  if RESULTS_DIR="$DIR" bash scripts/verify_$step.sh; then r=PASS; PASS=$((PASS+1)); else r=FAIL; FAIL=$((FAIL+1)); fi
  STEPS+="${STEPS:+, }\"$step\": \"$r\""
done

sec "Frozen images"
for c in p2-scenario-a-nginx p2-scenario-a-django; do
  run docker inspect -f '{{.Name}} image={{.Image}} health={{.State.Health.Status}}' $c
done

sec "Scenario A baseline"
status=FAIL; [[ $FAIL -eq 0 ]] && status=PASS
cat >"$DIR/baseline.json" <<JSON
{
  "status": "$status",
  "timestamp": "$TS",
  "commit": "$commit",
  "uncommitted_files": $dirty,
  "checks_passed": $PASS,
  "checks_failed": $FAIL,
  "steps": { $STEPS }
}
JSON
cat "$DIR/baseline.json"
echo "BASELINE: $status  (saved to $DIR)"
[[ $status == PASS ]]
