#!/usr/bin/env bash
# Local mode only: point every stack hostname to 127.0.0.1 in /etc/hosts.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DOMAIN=$(grep '^DOMAIN=' "$ROOT/.env" | cut -d= -f2)
[ -n "$DOMAIN" ] || { echo "DOMAIN missing in .env"; exit 1; }

names="auth status traefik www"
for d in "$ROOT"/apps/*/; do
  # The site itself is served on the apex domain, not on a subdomain
  n=$(basename "$d"); case "$n" in _template|fullmanny) ;; *) names="$names $n" ;; esac
done

block="# BEGIN secure-stack"$'\n'"127.0.0.1 $DOMAIN"$'\n'
for n in $names; do block+="127.0.0.1 $n.$DOMAIN"$'\n'; done
block+="# END secure-stack"

tmp=$(mktemp)
sed '/# BEGIN secure-stack/,/# END secure-stack/d' /etc/hosts > "$tmp"
printf '%s\n' "$block" >> "$tmp"
sudo cp "$tmp" /etc/hosts
rm -f "$tmp"
echo "/etc/hosts updated: $DOMAIN and $(echo "$names" | wc -w) subdomains"
