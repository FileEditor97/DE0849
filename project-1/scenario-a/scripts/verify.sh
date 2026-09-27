#!/usr/bin/env bash
# Scenario A - Step 1 verification. Saves all output to results/step1_<timestamp>.txt
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo $0"; exit 1; }

OUT_DIR="$(cd "$(dirname "$0")/.." && pwd)/results"
mkdir -p "$OUT_DIR"
OUT="$OUT_DIR/step1_$(date +%Y%m%d_%H%M%S).txt"
exec > >(tee "$OUT") 2>&1

sec() { printf '\n==================== %s ====================\n' "$*"; }
run() { echo "\$ $*"; "$@"; echo; }

sec "System"
run uname -r
run docker version --format 'Docker server {{.Server.Version}}'

sec "Namespaces"
run ip netns list

for ns in ue access core; do
  sec "Namespace: $ns"
  run ip netns exec "$ns" ip -br addr
  run ip netns exec "$ns" ip route
  run ip netns exec "$ns" sysctl net.ipv4.ip_forward
done

sec "Host integration boundary"
run ip -br addr show host-core
run ip -br addr show br-dn
run ip route

sec "Docker services"
run docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
run docker network inspect dn-net --format \
  'subnet={{range .IPAM.Config}}{{.Subnet}} gw={{.Gateway}}{{end}} opts={{json .Options}}{{"\n"}}{{range .Containers}}{{.Name}} {{.IPv4Address}}{{"\n"}}{{end}}'

sec "Listening sockets inside containers"
for c in first-scenario-a-nginx first-scenario-a-iperf3; do
  pid=$(docker inspect -f '{{.State.Pid}}' "$c")
  echo "# $c (pid $pid)"
  run nsenter -t "$pid" -n ss -ltn
done
echo "(iperf3 opens its UDP socket per test, so only TCP 5201 listens at rest)"

sec "End-to-end tests from UE namespace"
run ip netns exec ue traceroute -n -w 1 10.0.4.10
run ip netns exec ue ping -c 5 10.0.4.10
run ip netns exec ue curl -sS -o /dev/null -w \
  'HTTP %{http_code} size=%{size_download}B connect=%{time_connect}s ttfb=%{time_starttransfer}s total=%{time_total}s remote=%{remote_ip}:%{remote_port}\n' \
  http://10.0.4.10/
run ip netns exec ue iperf3 -c 10.0.4.20 -t 3
run ip netns exec ue iperf3 -c 10.0.4.20 -u -b 10M -t 3

sec "Docker routing stats"
run iptables -nvL DOCKER-USER

sec "Server-side proof (client IP should be 10.0.1.10, i.e. no NAT)"
run docker logs --tail 3 first-scenario-a-nginx

echo "Saved to $OUT"