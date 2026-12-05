#!/usr/bin/env bash
# OWASP ZAP baseline (passive) scan of the public site. Report in reports/zap/.
set -uo pipefail
cd "$(dirname "$0")/.."
DOMAIN=$(grep '^DOMAIN=' .env | cut -d= -f2)
mkdir -p reports/zap && chmod 777 reports/zap

docker run --rm --network host --add-host "$DOMAIN:127.0.0.1" \
  -v "$PWD/reports/zap:/zap/wrk:rw" ghcr.io/zaproxy/zaproxy:stable \
  zap-baseline.py -t "https://$DOMAIN" -r zap-report.html -J zap-report.json -I
echo "Report: reports/zap/zap-report.html"
