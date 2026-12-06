#!/usr/bin/env bash
# Attack simulation: common web attacks must be stopped by the WAF (403) or at least never succeed.
set -uo pipefail
cd "$(dirname "$0")/.."
DOMAIN=$(grep '^DOMAIN=' .env | cut -d= -f2)
SITE="https://$DOMAIN"
IP=172.31.0.1   # source address of local requests, see ban-test.sh
FAILS=0

code() { curl -sk -o /dev/null -w '%{http_code}' --resolve "$DOMAIN:443:127.0.0.1" "$@"; }
expect() {  # expect <label> <allowed codes regex> <curl args...>
  local label=$1 allowed=$2; shift 2
  local got; got=$(code "$@")
  if [[ "$got" =~ ^($allowed)$ ]]; then echo "[OK]   $label -> $got"; else echo "[FAIL] $label -> $got"; FAILS=$((FAILS+1)); fi
}

# A ban lifted just before (ban-test) stays in the bouncer's cache for up to 15 s: wait for a clean 200
for _ in $(seq 1 15); do [ "$(code "$SITE/projets")" = 200 ] && break; sleep 2; done

echo "== Blocked by the WAF =="
expect "SQL injection in query"        403 -G "$SITE/projets" --data-urlencode "id=1' OR '1'='1' --"
expect "SQL injection UNION"           403 -G "$SITE/projets" --data-urlencode "q=1 UNION SELECT username,password FROM users"
expect "Cross-site scripting"          403 -G "$SITE/projets" --data-urlencode "q=<script>alert(document.cookie)</script>"
expect "XSS in the contact form body"  "403" --data-urlencode "message=<img src=x onerror=alert(1)>" "$SITE/contact"

echo "== Never served =="
expect "Path traversal"                "400|403|404" --path-as-is "$SITE/static/../../../../etc/passwd"
expect "Exposed .env"                  "403|404" "$SITE/.env"
expect "Exposed .git"                  "403|404" "$SITE/.git/config"
expect "Admin without SSO"             "302"     "$SITE/admin"

echo "== Legitimate traffic still passes =="
expect "Normal page"                   200 "$SITE/projets"

# The attacks may have led to a ban of the local address: lift it so other tests can run
docker exec crowdsec cscli decisions delete --ip "$IP" >/dev/null 2>&1 || true
echo
docker exec crowdsec cscli alerts list -l 5 2>/dev/null | head -12
echo
[ "$FAILS" -eq 0 ] && echo "All attacks stopped." || { echo "$FAILS attack(s) not stopped."; exit 1; }
