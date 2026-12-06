#!/usr/bin/env bash
# OWASP ZAP baseline (passive) scan of the public site. Report in reports/zap/.
set -uo pipefail
cd "$(dirname "$0")/.."
DOMAIN=$(grep '^DOMAIN=' .env | cut -d= -f2)
mkdir -p reports/zap && chmod 777 reports/zap

# Warm up: the first request after a restart builds the live status (Vault, CrowdSec, Authentik).
# Start ZAP only once the home page answers quickly, or its spider times out on the first URL.
echo "Waiting for https://$DOMAIN to answer..."
for _ in $(seq 1 40); do
  t=$(curl -sk -o /dev/null -w '%{http_code} %{time_total}' --resolve "$DOMAIN:443:127.0.0.1" "https://$DOMAIN/")
  [ "${t%% *}" = 200 ] && awk -v s="${t#* }" 'BEGIN{exit !(s < 3)}' && break
  sleep 3
done
echo "Site ready ($t s)"

docker run --rm --network host --add-host "$DOMAIN:127.0.0.1" \
  -v "$PWD/reports/zap:/zap/wrk:rw" ghcr.io/zaproxy/zaproxy:stable \
  zap-baseline.py -t "https://$DOMAIN" -r zap-report.html -J zap-report.json -I \
  -z "-config connection.timeoutInSecs=120"   # small lab machines answer slowly while ZAP's JVM warms up
echo "Report: reports/zap/zap-report.html"
