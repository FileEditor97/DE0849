#!/usr/bin/env bash
# Scenario A - apply or remove one network condition on the UPLINK (tc acts on egress only).
#   sudo bash scripts/impair.sh apply <access-core|core-host> <delay|loss|rate>
#   sudo bash scripts/impair.sh clear | status
#   access-core = access router egress on acc-core     core-host = core/gateway egress on core-host
# Same settings as Scenario B, so the two can be compared.
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }

DELAY_MS=${DELAY_MS:-50}
LOSS_PCT=${LOSS_PCT:-1}
RATE_MBIT=${RATE_MBIT:-20}

ns_of()  { case $1 in access-core) echo access;; core-host) echo core;; *) return 1;; esac; }
dev_of() { case $1 in access-core) echo acc-core;; core-host) echo core-host;; esac; }
tc_in()  { local loc=$1; shift; ip netns exec "$(ns_of "$loc")" tc "$@"; }
qdisc_args() {
  case $1 in
    delay) echo "netem delay ${DELAY_MS}ms limit 100000";;
    loss)  echo "netem loss ${LOSS_PCT}% limit 100000";;
    rate)  echo "tbf rate ${RATE_MBIT}mbit burst 32kbit latency 50ms";;
    *) return 1;;
  esac
}
clear_all() {
  local loc
  for loc in access-core core-host; do tc_in "$loc" qdisc del dev "$(dev_of "$loc")" root >/dev/null 2>&1; done
  for loc in access-core core-host; do
    if tc_in "$loc" qdisc show dev "$(dev_of "$loc")" | grep -E 'netem|tbf' >/dev/null; then
      echo "ERROR: qdisc still present on $loc" >&2; return 1
    fi
  done
}

case ${1:-} in
  apply)
    loc=${2:-} kind=${3:-}
    ns_of "$loc" >/dev/null && args=$(qdisc_args "$kind") ||
      { echo "Usage: $0 apply <access-core|core-host> <delay|loss|rate>"; exit 1; }
    modprobe -a sch_netem sch_tbf || { echo "ERROR: this kernel has no sch_netem / sch_tbf module" >&2; exit 1; }
    clear_all || exit 1
    # shellcheck disable=SC2086
    tc_in "$loc" qdisc add dev "$(dev_of "$loc")" root $args || exit 1
    echo "uplink on $loc ($(ns_of "$loc") egress, $(dev_of "$loc")): $args"
    ;;
  clear)  clear_all && echo "no impairment";;
  status) for loc in access-core core-host; do echo "== $loc"; tc_in "$loc" -s qdisc show dev "$(dev_of "$loc")"; done;;
  *) echo "Usage: $0 apply <access-core|core-host> <delay|loss|rate> | clear | status"; exit 1;;
esac
