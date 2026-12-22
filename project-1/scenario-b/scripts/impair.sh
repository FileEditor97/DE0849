#!/usr/bin/env bash
# Scenario B - apply or remove one network condition on the UPLINK (tc acts on egress only).
#   sudo bash scripts/impair.sh apply <n3|n6> <delay|loss|rate>
#   sudo bash scripts/impair.sh clear
#   sudo bash scripts/impair.sh status
#   n3 = gNB egress on N3 (GTP-U packets)      n6 = UPF egress on N6 (plain IP packets)
# Uses the host's tc inside the container namespace and marks the condition in Prometheus.
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }

DELAY_MS=${DELAY_MS:-50}
LOSS_PCT=${LOSS_PCT:-1}
RATE_MBIT=${RATE_MBIT:-20}
PUSH=${PUSH:-http://10.20.7.31:9091/metrics/job/lab}

pid_of() { docker inspect -f '{{.State.Pid}}' "p1-scenario-b-$1"; }
# location -> container (the interface inside it has the same name as the location)
ctr_of() { case $1 in n3) echo gnb;; n6) echo upf;; *) return 1;; esac; }
tc_in()  { local loc=$1; shift; nsenter -t "$(pid_of "$(ctr_of "$loc")")" -n tc "$@"; }

qdisc_args() {
  case $1 in
    # limit: the default of 1000 packets would make netem itself drop packets at high rates
    delay) echo "netem delay ${DELAY_MS}ms limit 100000";;
    loss)  echo "netem loss ${LOSS_PCT}% limit 100000";;
    rate)  echo "tbf rate ${RATE_MBIT}mbit burst 32kbit latency 50ms";;
    *) return 1;;
  esac
}
value_of() { case $1 in delay) echo "$DELAY_MS";; loss) echo "$LOSS_PCT";; rate) echo "$RATE_MBIT";; esac; }

clear_all() {
  local loc
  for loc in n3 n6; do tc_in "$loc" qdisc del dev "$loc" root >/dev/null 2>&1; done
  curl -s -m 3 -X DELETE "$PUSH" >/dev/null 2>&1 || echo "warning: could not clear the Prometheus marker" >&2
  # fail if anything is left behind
  for loc in n3 n6; do
    if tc_in "$loc" qdisc show dev "$loc" | grep -E 'netem|tbf' >/dev/null; then
      echo "ERROR: qdisc still present on $loc" >&2; return 1
    fi
  done
}

case ${1:-} in
  apply)
    loc=${2:-} kind=${3:-}
    ctr_of "$loc" >/dev/null && args=$(qdisc_args "$kind") || { echo "Usage: $0 apply <n3|n6> <delay|loss|rate>"; exit 1; }
    modprobe -a sch_netem sch_tbf || { echo "ERROR: this kernel has no sch_netem / sch_tbf module" >&2; exit 1; }
    clear_all || exit 1
    # shellcheck disable=SC2086
    tc_in "$loc" qdisc add dev "$loc" root $args || exit 1
    printf 'lab_impairment{location="%s",kind="%s"} %s\n' "$loc" "$kind" "$(value_of "$kind")" |
      curl -s -m 3 --data-binary @- "$PUSH" >/dev/null || echo "warning: could not set the Prometheus marker" >&2
    echo "uplink on $loc ($(ctr_of "$loc") egress): $args"
    ;;
  clear)  clear_all && echo "no impairment";;
  status) for loc in n3 n6; do echo "== $loc ($(ctr_of "$loc") egress)"; tc_in "$loc" -s qdisc show dev "$loc"; done;;
  *) echo "Usage: $0 apply <n3|n6> <delay|loss|rate> | clear | status"; exit 1;;
esac
