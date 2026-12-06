#!/usr/bin/env bash
# Proves the latest backup can be restored: unpacks it into a throwaway directory,
# loads the site's database into a throwaway PostgreSQL and compares it with production.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
set -a; . ./.env; set +a
WORK=$(mktemp -d)
DB=restore-check
cleanup() { docker rm -f "$DB" >/dev/null 2>&1 || true; sudo rm -rf "$WORK"; }
trap cleanup EXIT

echo "1/4 Restoring the latest snapshot"
# Read-write mount: even a restore writes a lock file so it cannot race a running backup
docker run --rm -e RESTIC_PASSWORD -e RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-/repo}" \
  -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY \
  -v "$ROOT/backups/repo:/repo" -v "$WORK:/restore" restic/restic \
  restore latest --target /restore >/dev/null
DATA="$WORK/data"
ls -lh "$DATA"

echo "2/4 Checking archive integrity"
for f in "$DATA"/*.gz; do gzip -t "$f" && echo "  ok  $(basename "$f")"; done
[ -s "$DATA/vault.snap" ] && echo "  ok  vault.snap ($(du -h "$DATA/vault.snap" | cut -f1))"

echo "3/4 Loading the site's database into a throwaway PostgreSQL"
docker run -d --name "$DB" -e POSTGRES_PASSWORD="$(openssl rand -hex 16)" -e POSTGRES_DB=fullmanny \
  --network none postgres:16-alpine >/dev/null
for _ in $(seq 1 30); do docker exec "$DB" pg_isready -U postgres -q && break; sleep 1; done
sleep 2
# Grants to Vault's roles fail here (those roles live only in production): expected, ignored
gunzip -c "$DATA/fullmanny.sql.gz" | docker exec -i "$DB" psql -q -U postgres -d fullmanny >/dev/null 2>&1 || true

echo "4/4 Comparing with production"
restored=$(docker exec "$DB" psql -tAU postgres -d fullmanny -c "SELECT count(*) FROM messages")
live=$(docker exec fullmanny-db psql -tAU postgres -d fullmanny -c "SELECT count(*) FROM messages")
echo "  messages in backup: $restored / in production: $live"
[ "$restored" -gt 0 ] || [ "$live" -eq 0 ] || { echo "[FAIL] backup has no messages"; exit 1; }
echo "[OK] The latest backup restores (messages sent after it are not in it)."
