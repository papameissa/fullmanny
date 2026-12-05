#!/usr/bin/env bash
# Weekly vulnerability report: running images (Trivy) and exposed hostnames (Nuclei).
# Only scan hosts you own: this script targets the stack's own hostnames.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DOMAIN=$(grep '^DOMAIN=' .env | cut -d= -f2)
MODE=$(grep '^MODE=' .env | cut -d= -f2)
REPORT="reports/scan-$(date +%Y%m%d-%H%M).md"
mkdir -p reports

hosts="auth status traefik www"

{
  echo "# Vulnerability report - $(date '+%Y-%m-%d %H:%M')"
  echo
  echo "## Container images (HIGH and CRITICAL, fixable)"
  echo
  for img in $(docker ps --format '{{.Image}}' | sort -u); do
    echo "### $img"
    echo '```'
    docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:latest \
      image --quiet --severity HIGH,CRITICAL --ignore-unfixed --format table "$img" 2>/dev/null | tail -n +2
    echo '```'
  done
  echo
  echo "## Exposed web services (Nuclei, medium and above)"
  echo
  add_hosts=()
  if [ "$MODE" != "prod" ]; then
    add_hosts+=(--add-host "$DOMAIN:host-gateway")
    for h in $hosts; do add_hosts+=(--add-host "$h.$DOMAIN:host-gateway"); done
  fi
  targets=$(echo "https://$DOMAIN"; for h in $hosts; do echo "https://$h.$DOMAIN"; done)
  echo '```'
  echo "$targets" | docker run --rm -i "${add_hosts[@]}" projectdiscovery/nuclei:latest \
    -silent -severity medium,high,critical -no-color 2>/dev/null || true
  echo '```'
} > "$REPORT"

echo "Report written to $REPORT"
