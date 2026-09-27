#!/usr/bin/env bash
# Scenario A - remove namespace topology (Docker stack is left running)
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo $0"; exit 1; }

DN_SUBNET=10.0.4.0/24
NS_SUPERNET=10.0.0.0/22

# Deleting a namespace destroys its veth ends, their peers, and any tc qdiscs on them.
for ns in ue access core; do
  ip netns del "$ns" 2>/dev/null && echo "deleted netns $ns"
done
ip link del host-core 2>/dev/null || true

iptables -D DOCKER-USER -s $NS_SUPERNET -d $DN_SUBNET -j ACCEPT 2>/dev/null || true
iptables -D DOCKER-USER -s $DN_SUBNET -d $NS_SUPERNET -j ACCEPT 2>/dev/null || true
tc qdisc del dev br-dn root 2>/dev/null || true

echo "Teardown complete."