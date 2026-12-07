#!/bin/bash
# Start nr-ue and keep the route to the data network pinned to the PDU-session interface,
# so UE traffic can only reach N6 through gNB -> UPF.
set -eu
DN_SUBNET=10.20.6.0/24 # data network subnet (where nginx, iperf3 lives)

envsubst < /config/ue.yaml > /tmp/ue.yaml
nr-ue -c /tmp/ue.yaml &
UE_PID=$!
trap 'kill -TERM $UE_PID 2>/dev/null' TERM INT

# watchdog loop check that PDU session is up and DN subnet is not pointed to uesimtun0
# else ip route is replaced to fix route from gNB to UPF
# If there is no PDU session for SESSION_TIMEOUT seconds, exit so Docker restarts the UE
SESSION_TIMEOUT=60
SECONDS=0
while kill -0 "$UE_PID" 2>/dev/null; do
  if ip -4 addr show uesimtun0 2>/dev/null | grep -q inet; then
    SECONDS=0
  elif (( SECONDS >= SESSION_TIMEOUT )); then
    echo "no PDU session after ${SESSION_TIMEOUT}s, restarting"
    kill "$UE_PID"; exit 1
  fi
  if ip -4 addr show uesimtun0 2>/dev/null | grep -q inet &&
     ! ip route show "$DN_SUBNET" | grep -q uesimtun0; then
    ip route replace "$DN_SUBNET" dev uesimtun0 && echo "route $DN_SUBNET -> uesimtun0"
  fi
  sleep 1 & wait $!
done
wait "$UE_PID"
