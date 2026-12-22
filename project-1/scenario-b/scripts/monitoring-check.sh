#!/usr/bin/env bash
# Scenario B - check monitoring and record the real metric names.
#   sudo bash scripts/monitoring-check.sh            # writes results/metrics_sample.txt
#   sudo bash scripts/monitoring-check.sh restart    # also restarts the UE and checks that probes recover
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
mkdir -p "${RESULTS_DIR:-results}"
OUT="${RESULTS_DIR:-results}/metrics_sample.txt"
exec > >(tee "$OUT") 2>&1

port=$(sed -n 's/^PROM_PORT=\([0-9]*\).*/\1/p' .env); PROM="http://127.0.0.1:${port:-9090}"
sec()   { printf '\n==================== %s ====================\n' "$*"; }
query() { echo "# $1"; curl -sS -m 5 -G "$PROM/api/v1/query" --data-urlencode "query=$1"; echo; }

sec "Host"
date -u; hostname -I
docker ps -a --filter name=p1-scenario-b- --format 'table {{.Names}}\t{{.Status}}'

sec "Prometheus targets and probes"
query 'up'
query 'probe_success'
query 'probe_icmp_duration_seconds{phase="rtt"}'
query 'probe_http_duration_seconds'

sec "Counters used by the dashboard"
query 'node_netstat_Tcp_RetransSegs'
query 'node_netstat_Udp_RcvbufErrors'
query 'node_network_receive_bytes_total{node="upf"}'

for p in "amf 10.20.4.12" "smf 10.20.4.13" "pcf 10.20.4.17" "upf 10.20.5.14"; do
  read -r nf ip <<<"$p"
  sec "Open5GS metrics: $nf"
  docker exec "p1-scenario-b-$nf" curl -sS -m 5 "http://$ip:9090/metrics" | grep -vE '^(#|process_)'
done

sec "Sidecar logs"
for c in ue-probe ue-node gnb-node upf-node prometheus; do
  echo "--- $c"; docker logs --tail 8 "p1-scenario-b-$c" 2>&1
done

if [[ ${1:-} == restart ]]; then
  sec "Recovery after a UE restart"
  docker restart p1-scenario-b-ue >/dev/null
  echo "UE restarted, waiting 60 s"; sleep 60
  docker ps -a --filter name=p1-scenario-b-ue --format 'table {{.Names}}\t{{.Status}}'
  query 'up{job=~"node|blackbox.*"}'
  query 'probe_success'
fi
echo "Saved to $OUT"
