#!/usr/bin/env bash
# Project 2, Scenario A, Phase 1B - build and verify the Django service.
# Run on the VM as root. Does not touch the Project 1 stack.
# Output: $RESULTS_DIR/step1b_<timestamp>.txt (default: results/)
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
RESULTS_DIR=${RESULTS_DIR:-results}
mkdir -p "$RESULTS_DIR"
TS=$(date +%Y%m%d_%H%M%S)
OUT="$RESULTS_DIR/step1b_$TS.txt"
exec > >(tee "$OUT") 2>&1

PASS=0; FAIL=0
C=p2-scenario-a-django
sec()   { printf '\n==================== %s ====================\n' "$*"; }
run()   { echo "\$ $*"; "$@"; echo; }
check() { local name=$1; shift
          if "$@" >/dev/null 2>&1; then echo "  [PASS] $name"; PASS=$((PASS+1))
          else echo "  [FAIL] $name"; FAIL=$((FAIL+1)); fi; }
db() { docker exec $C python -c "import sqlite3; c=sqlite3.connect('/app/data/db.sqlite3'); print(c.execute(\"$1\").fetchall()); c.commit()"; }

if [[ ! -f .env ]]; then
  key=$(head -c 48 /dev/urandom | base64 | tr -d '/+=\n')
  (umask 077; sed "s/^DJANGO_SECRET_KEY=.*/DJANGO_SECRET_KEY=$key/" .env.example > .env)
  echo "Created .env with a random secret key"
fi

sec "Build and start"
run date -u
check "image builds"                     docker compose build django
check "container becomes healthy"        docker compose up -d --wait --wait-timeout 120 django
run docker compose ps
run docker exec $C python --version
run docker exec $C python -c 'import importlib.metadata as m; print(*sorted(f"{d.name}=={d.version}" for d in m.distributions()), sep="\n")'

sec "Application"
run docker exec $C python manage.py check
check "manage.py check"                  docker exec $C python manage.py check
# request from a second container on app-net, as nginx will do in 1C
probe='import urllib.request as u; r=u.urlopen("http://10.20.8.20:8000/health/", timeout=5); print(r.status, r.read().decode())'
resp=$(docker run --rm --network p2-app telecom-lab-django:p2 python -c "$probe" 2>&1)
echo "$resp"
want='200 {"service": "project2-django", "status": "ok", "project": "Telecommunication Security"}'
check "/health/ returns 200 and the expected JSON" test "$resp" = "$want"

sec "Isolation"
nets=$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' $C)
echo "networks: $nets"
run docker network inspect -f '{{.Name}} internal={{.Internal}} {{(index .IPAM.Config 0).Subnet}}' p2-app
check "attached to app-net only"         test "${nets% }" = p2-app
check "no published ports"               test -z "$(docker port $C)"

sec "Database persistence"
run docker volume inspect -f '{{.Name}} {{.Mountpoint}}' p2-scenario-a_django-data
db "CREATE TABLE verify_marker (ts TEXT)"
db "INSERT INTO verify_marker VALUES ('$TS')"
before=$(docker inspect -f '{{.Id}}' $C)
check "container recreated and healthy"  docker compose up -d --wait --wait-timeout 120 --force-recreate django
check "it is a new container"            test "$before" != "$(docker inspect -f '{{.Id}}' $C)"
row=$(db "SELECT ts FROM verify_marker")
echo "marker after recreation: $row"
check "database survived recreation"     test "$row" = "[('$TS',)]"
db "DROP TABLE verify_marker" >/dev/null

sec "Phase 1B checkpoint"
echo "PASS=$PASS FAIL=$FAIL"
echo "Saved to $OUT"
[[ $FAIL -eq 0 ]]
