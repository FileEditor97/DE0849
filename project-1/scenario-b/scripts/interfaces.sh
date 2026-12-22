#!/usr/bin/env bash
# Scenario B - record how container interfaces map to host bridges and veths.
#   sudo bash scripts/interfaces.sh > results/step2_<time>/interfaces.txt
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0" >&2; exit 1; }

for n in ran n2 n3 sbi n4 n6; do
  echo "== Network p1-scenario-b-$n"
  docker network inspect "p1-scenario-b-$n" --format \
    'bridge={{index .Options "com.docker.network.bridge.name"}} subnet={{range .IPAM.Config}}{{.Subnet}}{{end}}{{range .Containers}}{{println}}  {{.Name}} {{.IPv4Address}}{{end}}'
  echo "-- host ports of br-$n"
  ip -br link show master "br-$n"
done

echo
echo "== Container interfaces (name@ifN: N is the host interface index) and start times"
for c in ue gnb amf smf upf nrf scp ausf udm udr pcf nssf bsf mongodb nginx iperf3; do
  echo "-- $c  started $(docker inspect -f '{{.State.StartedAt}}' "p1-scenario-b-$c")"
  docker exec "p1-scenario-b-$c" sh -c 'for i in /sys/class/net/*; do n=${i##*/}; echo "  $(cat $i/ifindex): $n  peer-ifindex=$(cat $i/iflink)  mtu=$(cat $i/mtu)"; done'
done
echo
echo "== Host veth indexes"
ip -o link show | awk -F': ' '/veth/{print "  " $1 ": " $2}'
