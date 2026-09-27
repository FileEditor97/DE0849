#!/usr/bin/env bash
# Scenario A - build the namespace topology:
#   ue (10.0.1.10) -> access (10.0.1.1 | 10.0.2.1) -> core (10.0.2.2 | 10.0.3.1)
#   -> host (10.0.3.2) -> Docker bridge br-dn (10.0.4.1) -> nginx .10 / iperf3 .20
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo $0"; exit 1; }

DN_SUBNET=10.0.4.0/24 # Docker bridge
NS_SUPERNET=10.0.0.0/22 # All subnets

nsx() { ip netns exec "$@"; }

if ip netns list | grep -qwE 'ue|access|core'; then
  echo "Topology already exists. Run scripts/teardown.sh first."; exit 1
fi

echo "[1/6] Namespaces"
for ns in ue access core; do
  ip netns add "$ns"
  nsx "$ns" ip link set lo up
done

echo "[2/6] veth pairs"
ip link add ue-eth0   type veth peer name acc-ue
ip link add acc-core  type veth peer name core-acc
ip link add core-host type veth peer name host-core
ip link set ue-eth0   netns ue
ip link set acc-ue    netns access
ip link set acc-core  netns access
ip link set core-acc  netns core
ip link set core-host netns core
# host-core stays in the root (host) namespace

echo "[3/6] Addresses"
nsx ue     ip addr add 10.0.1.10/24 dev ue-eth0
nsx access ip addr add 10.0.1.1/24  dev acc-ue
nsx access ip addr add 10.0.2.1/24  dev acc-core
nsx core   ip addr add 10.0.2.2/24  dev core-acc
nsx core   ip addr add 10.0.3.1/24  dev core-host
ip addr add 10.0.3.2/24 dev host-core

for pair in "ue ue-eth0" "access acc-ue" "access acc-core" "core core-acc" "core core-host"; do
  set -- $pair
  nsx "$1" ip link set "$2" up
done
ip link set host-core up

echo "[4/6] Routes and IP forwarding"
nsx ue     ip route add default via 10.0.1.1
nsx access ip route add default via 10.0.2.2
nsx core   ip route add 10.0.1.0/24 via 10.0.2.1
nsx core   ip route add default via 10.0.3.2
ip route add 10.0.1.0/24 via 10.0.3.1
ip route add 10.0.2.0/24 via 10.0.3.1
nsx ue     sysctl -qw net.ipv4.ip_forward=0
nsx access sysctl -qw net.ipv4.ip_forward=1
nsx core   sysctl -qw net.ipv4.ip_forward=1
sysctl -qw net.ipv4.ip_forward=1

echo "[5/6] Docker firewall (DOCKER-USER)"
if iptables -nL DOCKER-USER >/dev/null 2>&1; then
  for rule in "-s $NS_SUPERNET -d $DN_SUBNET -j ACCEPT" "-s $DN_SUBNET -d $NS_SUPERNET -j ACCEPT"; do
    iptables -C DOCKER-USER $rule 2>/dev/null || iptables -I DOCKER-USER $rule
  done
else
  echo "  WARNING: DOCKER-USER chain not found. Start Docker + compose stack, then re-run."
fi

echo "[6/6] Disable veth offloads (cleaner packet captures)"
off() { "$@" tso off gso off gro off >/dev/null 2>&1 || true; }
# tso - TCP segmentation offload
# gso - generic segmentation offload
# gro - generic receive offload
off nsx ue     ethtool -K ue-eth0
off nsx access ethtool -K acc-ue
off nsx access ethtool -K acc-core
off nsx core   ethtool -K core-acc
off nsx core   ethtool -K core-host
off ethtool -K host-core
ip link show br-dn >/dev/null 2>&1 && off ethtool -K br-dn

echo "Done. Next: sudo scripts/verify.sh"