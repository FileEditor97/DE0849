#!/bin/bash
# Start nr-gnb and exit if it has no N2 (SCTP) association with the AMF, so Docker restarts it.
# Needed because start ordering is not applied after a host reboot or an AMF restart.
set -u
ASSOC_TIMEOUT=30

nr-gnb -c /config/gnb.yaml &
GNB_PID=$!
trap 'kill -TERM $GNB_PID 2>/dev/null' TERM INT

SECONDS=0
while kill -0 "$GNB_PID" 2>/dev/null; do
  if grep -qw 38412 /proc/net/sctp/assocs 2>/dev/null; then
    SECONDS=0
  elif (( SECONDS >= ASSOC_TIMEOUT )); then
    echo "no N2 association after ${ASSOC_TIMEOUT}s, restarting"
    kill "$GNB_PID"; exit 1
  fi
  sleep 2 & wait $!
done
wait "$GNB_PID"
