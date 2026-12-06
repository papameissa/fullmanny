#!/usr/bin/env bash
# Bans the address Traefik sees for this host, checks the 403, then lifts the ban.
set -uo pipefail
cd "$(dirname "$0")/.."
DOMAIN=$(grep '^DOMAIN=' .env | cut -d= -f2)
URL="https://$DOMAIN/"
IP=172.31.0.1   # gateway of the edge network: the source address of local requests

code() { curl -sk -o /dev/null -w '%{http_code}' --resolve "$DOMAIN:443:127.0.0.1" "$URL"; }

# The site must answer first: Traefik only routes to containers that passed their health check
for _ in $(seq 1 30); do [ "$(code)" = 200 ] && break; sleep 3; done
before=$(code)
echo "Before ban: HTTP $before"
[ "$before" = 200 ] || { echo "[FAIL] the site is not reachable (docker ps, docker logs fullmanny)"; exit 1; }
docker exec crowdsec cscli decisions add --ip "$IP" --duration 2m --reason "ban-test" >/dev/null
echo "Ban added for $IP, waiting for the bouncer to sync (up to 20 s)..."
for _ in $(seq 1 10); do [ "$(code)" = 403 ] && break; sleep 2; done
after=$(code)
echo "During ban: HTTP $after"
docker exec crowdsec cscli decisions delete --ip "$IP" >/dev/null
echo "Ban removed."

[ "$after" = 403 ] && echo "[OK] CrowdSec blocks banned addresses" || { echo "[FAIL] expected 403"; exit 1; }
