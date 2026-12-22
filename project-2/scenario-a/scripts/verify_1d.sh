#!/usr/bin/env bash
# Project 2, Scenario A, Phase 1D - Django security baseline, tested from the UE over the 5G path.
# Run on the VM as root with the Project 1 stack running, after verify_1b.sh and verify_1c.sh.
# Creates/updates the securityadmin account. Cookie values and the password are never written out.
# Output: $RESULTS_DIR/step1d_<timestamp>.txt (default: results/)
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
RESULTS_DIR=${RESULTS_DIR:-results}
mkdir -p "$RESULTS_DIR"
TS=$(date +%Y%m%d_%H%M%S)
OUT="$RESULTS_DIR/step1d_$TS.txt"
exec > >(tee "$OUT") 2>&1

PASS=0; FAIL=0
UE=p1-scenario-b-ue
D=p2-scenario-a-django
B=https://10.20.6.20
CA=/etc/telecom-lab/ca.crt
JAR=/tmp/p2-cookies
USERNAME=securityadmin
sec()   { printf '\n==================== %s ====================\n' "$*"; }
run()   { echo "\$ $*"; "$@"; echo; }
check() { local name=$1; shift
          if "$@" >/dev/null 2>&1; then echo "  [PASS] $name"; PASS=$((PASS+1))
          else echo "  [FAIL] $name"; FAIL=$((FAIL+1)); fi; }
die() { echo "  [FAIL] $*"; exit 1; }
has() { grep -qiE -- "$2" <<<"$1"; }
ue()  { docker exec -i $UE "$@"; }
# curl from the UE with certificate validation and a cookie jar
req() { ue curl -s --max-time 10 --cacert $CA -b $JAR -c $JAR "$@" </dev/null; }
code() { req -o /dev/null -w '%{http_code}' "$@"; }
expect() { local want=$1 name=$2 got; shift 2; got=$(code "$@"); echo "$name -> $got"; check "$name is $want" test "$got" = "$want"; }
token() { req "$B$1" | sed -n 's/.*name="csrfmiddlewaretoken" value="\([^"]*\)".*/\1/p' | head -1; }
mask() { sed -E 's/((sessionid|csrftoken)=)[^;]+/\1<redacted>/'; }

[[ $(docker inspect -f '{{.State.Running}}' $UE 2>/dev/null) == true ]] || die "Project 1 stack is not running"
[[ -f .env && -f secrets/tls/ca.crt ]] || die "run verify_1b.sh and verify_1c.sh first"
if ! grep -q '^DJANGO_ADMIN_PASSWORD=.' .env; then
  sed -i '/^DJANGO_ADMIN_PASSWORD=/d' .env
  echo "DJANGO_ADMIN_PASSWORD=$(head -c 32 /dev/urandom | base64 | tr -d '/+=\n')" >>.env
  echo "Generated a password for $USERNAME in .env"
fi
PW=$(sed -n 's/^DJANGO_ADMIN_PASSWORD=//p' .env | tr -d '\r')

sec "Build and start"
run date -u
docker compose build || die "image build failed"
docker stop p1-scenario-b-nginx >/dev/null 2>&1
check "gateway and Django become healthy" docker compose up -d --wait --wait-timeout 120
run docker compose ps
run docker exec $D python -c 'import importlib.metadata as m; print(*sorted(f"{d.name}=={d.version}" for d in m.distributions()), sep="\n")'
run docker exec $D python manage.py check --deploy

sec "Laboratory account"
# password passed through the environment, not on a command line
P2_PW=$PW docker exec -i -e P2_PW $D python manage.py shell <<PY
import os
from django.contrib.auth.models import User
u, created = User.objects.get_or_create(username="$USERNAME")
u.is_staff = u.is_superuser = True
u.set_password(os.environ["P2_PW"])
u.save()
print("$USERNAME", "created" if created else "updated")
PY
ue mkdir -p /etc/telecom-lab </dev/null && docker cp secrets/tls/ca.crt $UE:$CA || die "could not copy the CA to the UE"
ue rm -f $JAR </dev/null

sec "HTTP to HTTPS"
h=$(ue curl -si --max-time 10 http://10.20.6.20/ </dev/null); grep -iE '^(HTTP|Location)' <<<"$h"
check "HTTP returns 301 to HTTPS" has "$h" '^Location: https://10\.20\.6\.20/'
check "path uses uesimtun0" sh -c "docker exec $UE ip route get 10.20.6.20 | grep -q 'dev uesimtun0'"

sec "Public pages"
for p in / /health/ /api/status/ /search/; do expect 200 "GET $p" "$B$p"; done
st=$(req $B/api/status/); echo "$st"
check "Django sees the request as HTTPS" has "$st" '"https": true'
x=$(req "$B/search/?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E")
check "search input is HTML-escaped" sh -c 'case $1 in *"<script>"*) exit 1;; *"&lt;script&gt;"*) exit 0;; *) exit 1;; esac' _ "$x"

sec "Without authentication"
for p in /profile/ /feedback/; do
  r=$(req -o /dev/null -w '%{http_code} %{redirect_url}' $B$p); echo "GET $p -> $r"
  check "GET $p is 302 to the login page" has "$r" '^302 .*/accounts/login/'
done
expect 302 "GET /admin/" $B/admin/

sec "Security headers"
hdr=$(req -D - -o /dev/null $B/); echo "$hdr"
check "Strict-Transport-Security: max-age=3600" has "$hdr" '^strict-transport-security: max-age=3600.?$'
check "X-Frame-Options: DENY"                   has "$hdr" '^x-frame-options: DENY'
check "X-Content-Type-Options: nosniff"         has "$hdr" '^x-content-type-options: nosniff'
check "Referrer-Policy: same-origin"            has "$hdr" '^referrer-policy: same-origin'

sec "Login"
pre=$(req -D - -o /dev/null $B/accounts/login/)
grep -i '^set-cookie' <<<"$pre" | mask
check "CSRF cookie is Secure" has "$pre" '^set-cookie: csrftoken=.*; Secure'
T=$(token /accounts/login/)
[[ -n $T ]] || die "no CSRF token on the login page"
# body on stdin, so the password never appears in a process list
login=$(printf 'username=%s&password=%s&csrfmiddlewaretoken=%s' "$USERNAME" "$PW" "$T" |
  ue curl -s --max-time 10 --cacert $CA -b $JAR -c $JAR -D - -o /dev/null -e $B/accounts/login/ --data-binary @- $B/accounts/login/)
grep -iE '^(HTTP|location|set-cookie)' <<<"$login" | mask
sess=$(grep -i '^set-cookie: sessionid=' <<<"$login")
check "login redirects (302)"        has "$login" '^HTTP/[0-9.]+ 302'
check "session cookie is Secure"     has "$sess" '; Secure'
check "session cookie is HttpOnly"   has "$sess" '; HttpOnly'
check "session cookie SameSite=Lax"  has "$sess" '; SameSite=Lax'

sec "Authenticated"
pr=$(req $B/profile/); grep -E 'Username|Authenticated' <<<"$pr"
check "profile shows the account" has "$pr" "Username: $USERNAME"
expect 200 "GET /profile/"  $B/profile/
expect 200 "GET /feedback/" $B/feedback/
expect 200 "GET /admin/"    $B/admin/
expect 200 "GET admin stylesheet" $B/static/admin/css/base.css

sec "CSRF"
T=$(token /feedback/)
# same Referer in all three, so only the token differs
expect 200 "POST /feedback/ with valid token"   -e $B/feedback/ --data-urlencode message=hello --data-urlencode "csrfmiddlewaretoken=$T" $B/feedback/
expect 403 "POST /feedback/ without token"      -e $B/feedback/ --data-urlencode message=hello $B/feedback/
expect 403 "POST /feedback/ with invalid token" -e $B/feedback/ --data-urlencode message=hello --data-urlencode csrfmiddlewaretoken=invalid $B/feedback/

sec "Logout"
T=$(token /feedback/)
expect 302 "POST /accounts/logout/" -e $B/ --data-urlencode "csrfmiddlewaretoken=$T" $B/accounts/logout/
expect 302 "GET /profile/ after logout" $B/profile/
ue rm -f $JAR </dev/null

sec "Phase 1D checkpoint"
echo "PASS=$PASS FAIL=$FAIL"
echo "Saved to $OUT"
[[ $FAIL -eq 0 ]]
