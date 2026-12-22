#!/usr/bin/env bash
# Project 2, Scenario A, Phase 1C - nginx TLS gateway, verified from the UE over the 5G path.
# Run on the VM as root with the Project 1 stack (p1-scenario-b) running.
# STOPS p1-scenario-b-nginx (same address). To get Project 1 back:
#   docker stop p2-scenario-a-nginx && docker start p1-scenario-b-nginx
# Output: $RESULTS_DIR/step1c_<timestamp>.txt and .pcap (default: results/)
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
RESULTS_DIR=${RESULTS_DIR:-results}
mkdir -p "$RESULTS_DIR"
TS=$(date +%Y%m%d_%H%M%S)
OUT="$RESULTS_DIR/step1c_$TS.txt"
PCAP="$RESULTS_DIR/step1c_$TS.pcap"
exec > >(tee "$OUT") 2>&1

PASS=0; FAIL=0
N=p2-scenario-a-nginx
UE=p1-scenario-b-ue
URL=https://10.20.6.20/health/
CA=/etc/telecom-lab/ca.crt
sec()   { printf '\n==================== %s ====================\n' "$*"; }
run()   { echo "\$ $*"; "$@"; echo; }
check() { local name=$1; shift
          if "$@" >/dev/null 2>&1; then echo "  [PASS] $name"; PASS=$((PASS+1))
          else echo "  [FAIL] $name"; FAIL=$((FAIL+1)); fi; }
ue() { docker exec $UE "$@"; }
has() { grep -qE -- "$2" <<<"$1"; }
die() { echo "  [FAIL] $*"; exit 1; }

[[ $(docker inspect -f '{{.State.Running}}' $UE 2>/dev/null) == true ]] || die "Project 1 stack is not running"
[[ -f .env ]] || die ".env missing - run scripts/verify_1b.sh first"

sec "Certificates"
run date -u
bash scripts/make_certs.sh || die "certificate creation failed"
run openssl x509 -in secrets/tls/server.crt -noout -subject -issuer -dates -ext subjectAltName
check "server certificate chains to the lab CA" openssl verify -CAfile secrets/tls/ca.crt secrets/tls/server.crt
check "SAN contains IP 10.20.6.20"              openssl x509 -in secrets/tls/server.crt -noout -checkip 10.20.6.20

sec "Build and start"
docker compose build || die "image build failed"
run docker stop p1-scenario-b-nginx
check "gateway and Django become healthy" docker compose up -d --wait --wait-timeout 120
run docker compose ps
run docker exec $N nginx -v
run docker exec $N nginx -t
run docker exec $N ip -br -4 addr
run docker exec $N ip route
check "gateway is 10.20.6.20 (N6) and 10.20.8.10 (app)" sh -c "docker exec $N ip -4 addr | grep -q 10.20.6.20/ && docker exec $N ip -4 addr | grep -q 10.20.8.10/"

# The CA certificate (never the key) is copied in, so Project 1's compose file stays unchanged.
# It is lost when the UE container is recreated; re-running this script restores it.
ue mkdir -p /etc/telecom-lab && docker cp secrets/tls/ca.crt $UE:$CA || die "could not copy the CA to the UE"

sec "From the UE, over the 5G path"
run ue ip route get 10.20.6.20
check "route to the gateway uses uesimtun0" sh -c "docker exec $UE ip route get 10.20.6.20 | grep -q 'dev uesimtun0'"

# capture on the N3 bridge, so the request is seen inside GTP-U
tcpdump -i br-n3 -U -w "$PCAP" udp port 2152 >/dev/null 2>&1 & TD=$!
sleep 2

echo "\$ curl -i http://10.20.6.20/health/"
redir=$(ue curl -si --max-time 10 http://10.20.6.20/health/); echo "$redir"; echo
check "HTTP returns 301"                 has "$redir" '^HTTP/1\.1 301'
check "redirect points to HTTPS"         has "$redir" "^Location: $URL"

echo "\$ curl -v --cacert $CA $URL"
resp=$(ue curl -sv --max-time 10 --cacert $CA -w '\nstatus=%{http_code} verify=%{ssl_verify_result}\n' $URL 2>&1); echo "$resp"; echo
check "HTTPS 200 with certificate validation" has "$resp" 'status=200 verify=0'
check "response is the Django health JSON"    has "$resp" '"service": "project2-django"'
sleep 2; kill -INT $TD 2>/dev/null; wait $TD 2>/dev/null

# Negative test: trust only an unrelated, throwaway CA. (The UE image may have no system CA bundle,
# so calling curl without --cacert fails for the wrong reason, exit 77.)
tmp=$(mktemp -d)
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=Unrelated CA" \
  -keyout "$tmp/other.key" -out "$tmp/other.crt" 2>/dev/null
docker cp "$tmp/other.crt" $UE:/tmp/other-ca.crt >/dev/null
rm -rf "$tmp"
ue curl -s --max-time 10 -o /dev/null --cacert /tmp/other-ca.crt $URL; rc=$?
check "HTTPS is rejected with an unrelated CA (curl exit 60, got $rc)" test $rc -eq 60
ue rm -f /tmp/other-ca.crt

sec "TLS versions"
for v in 1.2 1.3; do
  echo "\$ curl -v --tlsv$v --tls-max $v --cacert $CA $URL"
  hs=$(ue curl -sv --max-time 10 --tlsv$v --tls-max $v --cacert $CA -o /dev/null $URL 2>&1); rc=$?
  grep -E 'SSL connection|TLS.*handshake|subject:|issuer:|HTTP/' <<<"$hs"; echo
  check "TLS $v handshake and request" sh -c "[ $rc -eq 0 ]"
done
run openssl version
# the host offers TLS 1.1 at its lowest security level, so the refusal comes from the server
old=$(openssl s_client -connect 10.20.6.20:443 -tls1_1 -cipher 'DEFAULT@SECLEVEL=0' </dev/null 2>&1)
grep -iE 'alert|Protocol|Cipher is' <<<"$old"
check "TLS 1.1 is refused by the server" has "$old" 'alert protocol version'

sec "Evidence on N3 (GTP-U)"
if [[ -s $PCAP ]]; then
  run tcpdump -nr "$PCAP" -c 20
  check "capture holds GTP-U packets" sh -c "[ \$(tcpdump -nr '$PCAP' 2>/dev/null | wc -l) -gt 0 ]"
else
  check "N3 capture written (is tcpdump installed?)" false
fi

sec "Separation"
run docker inspect -f '{{range .Mounts}}{{.Source}} -> {{.Destination}} rw={{.RW}}{{println}}{{end}}' $N
check "CA private key is not mounted"        sh -c "! docker inspect -f '{{json .Mounts}}' $N p2-scenario-a-django | grep -q ca.key"
check "Django is still on app-net only"      test "$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' p2-scenario-a-django)" = "p2-app "
run docker logs --tail 5 $N

sec "Phase 1C checkpoint"
echo "PASS=$PASS FAIL=$FAIL"
echo "Saved to $OUT"
[[ $FAIL -eq 0 ]]
