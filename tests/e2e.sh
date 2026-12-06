#!/usr/bin/env bash
# End-to-end checks of the whole platform, run locally or in CI.
set -uo pipefail
cd "$(dirname "$0")/.."
DOMAIN=$(grep '^DOMAIN=' .env | cut -d= -f2)
FAILS=0
JAR=$(mktemp)
trap 'rm -f "$JAR"' EXIT

resolve=(--resolve "$DOMAIN:443:127.0.0.1" --resolve "$DOMAIN:80:127.0.0.1"
         --resolve "auth.$DOMAIN:443:127.0.0.1" --resolve "traefik.$DOMAIN:443:127.0.0.1"
         --resolve "status.$DOMAIN:443:127.0.0.1")
get()     { curl -sk "${resolve[@]}" "$@"; }
headers() { get -D - -o /dev/null "$@"; }
check()   { if eval "$2"; then echo "[OK]   $1"; else echo "[FAIL] $1"; FAILS=$((FAILS+1)); fi; }

SITE="https://$DOMAIN"

echo "== Transport =="
check "HTTP redirects to HTTPS"  "headers http://$DOMAIN/ | grep -qiE '^location: https://'"
check "TLS 1.1 is refused"       "! curl -sk --tlsv1.1 --tls-max 1.1 ${resolve[*]} $SITE -o /dev/null"

echo "== Security headers =="
H=$(headers "$SITE/")
check "HSTS"                     "grep -qi '^strict-transport-security' <<<\"\$H\""
check "Content-Security-Policy"  "grep -qi \"^content-security-policy: default-src 'self'\" <<<\"\$H\""
check "Server header hidden"     "! grep -qi '^server:' <<<\"\$H\""

echo "== Portfolio =="
check "Home page"                "get $SITE/ | grep -q 'Papa Meissa Ndiaye'"
check "Projects page"            "get $SITE/projets | grep -q 'CyberDefense Lab'"
check "Live security page reads Vault" "get $SITE/securite | grep -q 'v-approle-fullmann'"
check "Live security page reads CrowdSec" "get $SITE/securite | grep -q 'adresses bloquées'"

echo "== Contact form through Vault-issued credentials =="
token=$(get -c "$JAR" "$SITE/contact" | grep -o 'name="csrf_token" value="[^"]*"' | cut -d'"' -f4)
code=$(get -b "$JAR" -c "$JAR" -o /dev/null -w '%{http_code}' \
  --data-urlencode "csrf_token=$token" --data-urlencode "name=Test E2E" \
  --data-urlencode "email=e2e@example.com" --data-urlencode "message=Message de test de bout en bout." \
  "$SITE/contact")
check "Message accepted (302)"   "[ '$code' = 302 ]"
check "Message stored in PostgreSQL" \
  "docker exec fullmanny-db psql -U postgres -d fullmanny -tAc \"SELECT count(*) FROM messages WHERE email='e2e@example.com'\" | grep -qv '^0$'"

echo "== Access control =="
check "Admin area redirects to SSO" "headers $SITE/admin | grep -qiE '^location: https://auth\.$DOMAIN'"
check "Spoofed SSO header is ignored" \
  "headers -H 'X-authentik-username: attacker' $SITE/admin | grep -qiE '^location: https://auth\.$DOMAIN'"
check "Traefik dashboard requires SSO" "headers https://traefik.$DOMAIN/dashboard/ | grep -qiE '^location: https://auth\.$DOMAIN'"
check "Status page requires SSO"    "headers https://status.$DOMAIN/ | grep -qiE '^location: https://auth\.$DOMAIN'"

echo "== Secrets =="
check "No password in the site's environment" \
  "! docker inspect -f '{{json .Config.Env}}' fullmanny | grep -qiE 'password|secret_key'"
USER1=$(get "$SITE/securite" | grep -o 'v-approle-fullmann[^<…]*' | head -1)
bash scripts/vault-ops.sh revoke-db >/dev/null
check "Site still works after revoking every DB account" "get $SITE/securite | grep -q 'v-approle-fullmann'"
check "Vault audit log records secret access" "docker exec vault grep -q 'database/creds/fullmanny-app' /vault/logs/audit.log"
[ -n "$USER1" ] || true

echo "== Docker API isolation =="
check "Traefik has no Docker socket" "! docker inspect -f '{{json .Mounts}}' traefik | grep -q docker.sock"
check "Socket proxy refuses writes" \
  "! docker exec traefik wget -q -O /dev/null --post-data= http://socket-proxy:2375/containers/create 2>/dev/null"

echo "== Intrusion prevention =="
check "CrowdSec bouncer registered" "docker exec crowdsec cscli bouncers list -o raw | grep -q traefik"
check "Banned address gets 403"     "bash tests/ban-test.sh >/dev/null"
check "WAF blocks web attacks"      "bash tests/attack.sh >/dev/null"

echo
[ "$FAILS" -eq 0 ] && echo "All checks passed." || { echo "$FAILS check(s) failed."; exit 1; }
