#!/usr/bin/env bash
# Write .env from release-manifest.json, pull the pinned images, build ours and start the services.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root: sudo bash $0"; exit 1; }
cd "$(dirname "$0")/.."
python3 - "$(stat -c %g /var/run/docker.sock)" >.env <<'PY'
import json, sys
m = json.load(open("release-manifest.json"))
env = {"DOCKER_GID": sys.argv[1],
       "JENKINS_IMAGE": m["built_images"]["jenkins"], "CAPTURE_IMAGE": m["built_images"]["capture"],
       "JENKINS_BASE": m["base_images"]["jenkins"], "DOCKER_CLI": m["base_images"]["docker_cli"],
       "CAPTURE_BASE": m["base_images"]["capture"],
       "JUICE_SHOP_IMAGE": m["images"]["juice_shop"], "SELENIUM_IMAGE": m["images"]["selenium"]}
print("\n".join(f"{k}={v}" for k, v in env.items()))
PY
mkdir -p ../scenario-a/results
python3 -c 'import json; print("\n".join(json.load(open("release-manifest.json"))["images"].values()))' |
  while read -r image; do docker pull -q "$image" </dev/null; done
docker compose --profile jobs build
docker compose up -d --wait --wait-timeout 300
docker compose ps
