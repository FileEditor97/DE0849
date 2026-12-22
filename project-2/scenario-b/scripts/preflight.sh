#!/usr/bin/env bash
# Run Preflight by hand from the host and copy its evidence to results/<RUN_ID>/.
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
J=p2-scenario-b-jenkins
docker exec $J python3 /opt/scenario-b/scripts/preflight.py
rc=$?
id=$(docker exec $J cat /var/jenkins_home/evidence/latest-run-id) || exit 1
mkdir -p results
docker cp "$J:/var/jenkins_home/evidence/$id" "results/$id" && echo "Evidence copied to results/$id"
exit $rc
