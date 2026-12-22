#!/usr/bin/env bash
# Scenario B - host checks. Loads the SCTP module and makes it persistent.
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
FAIL=0
ok()   { echo "  [ OK ] $*"; }
bad()  { echo "  [FAIL] $*"; FAIL=1; }
warn() { echo "  [WARN] $*"; }
ver_ge() { [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]; }

echo "Kernel $(uname -r), $(nproc) CPU, $(awk '/MemTotal/{printf "%.1f", $2/1048576}' /proc/meminfo) GiB RAM"

if modprobe sctp 2>/dev/null; then
  echo sctp > /etc/modules-load.d/sctp.conf; ok "SCTP module loaded (N2)"
else bad "SCTP module unavailable; N2 cannot work on this kernel"; fi

if modprobe -a sch_netem sch_tbf 2>/dev/null; then ok "netem and tbf modules (impairments)"
else bad "sch_netem / sch_tbf unavailable: measure.sh needs them"; fi

[[ -c /dev/net/tun ]] || modprobe tun 2>/dev/null
[[ -c /dev/net/tun ]] && ok "/dev/net/tun" || bad "/dev/net/tun missing"

if grep -qw avx /proc/cpuinfo; then ok "CPU has AVX"
else
  grep -q '^MONGO_IMAGE=mongo:4' .env && ok "no AVX, MongoDB 4.x selected" \
    || bad "no AVX: set MONGO_IMAGE=mongo:4.4 in .env (or use CPU type 'host' on the hypervisor)"
fi

dv=$(docker version --format '{{.Server.Version}}' 2>/dev/null)
ver_ge "${dv:-0}" 28.1 && ok "Docker $dv" || bad "Docker ${dv:-not found}; need >= 28.1 (interface_name)"
cv=$(docker compose version --short 2>/dev/null)
ver_ge "${cv#v}" 2.36 && ok "Compose $cv" || bad "Compose ${cv:-not found}; need >= 2.36"

command -v tcpdump >/dev/null && ok "tcpdump" || bad "tcpdump missing: apt install tcpdump"

if ip -4 route show | grep -E '^10\.(20\.[1-7]|45)\.' | grep -vqE 'br-(ran|n2|n3|sbi|n4|n6|obs)'; then
  bad "10.20.1-7.0/24 or 10.45.0.0/16 already routed on this host"
else ok "no subnet overlap"; fi

port=$(sed -n 's/^PROM_PORT=\([0-9]*\).*/\1/p' .env); port=${port:-9090}
if docker ps --format '{{.Names}}' 2>/dev/null | grep -x p1-scenario-b-prometheus >/dev/null; then ok "Prometheus already running on port $port"
elif ss -ltn | awk '{print $4}' | grep -E ":$port\$" >/dev/null; then bad "host port $port is in use: change PROM_PORT in .env"
else ok "host port $port free (Prometheus)"; fi

free_gb=$(df -BG --output=avail /var/lib/docker 2>/dev/null | tail -1 | tr -dc 0-9)
[[ ${free_gb:-0} -ge 5 ]] && ok "${free_gb} GB free for Docker" || warn "only ${free_gb:-?} GB free for Docker"

[[ $FAIL -eq 0 ]] && echo "Preflight passed." || { echo "Preflight FAILED."; exit 1; }
