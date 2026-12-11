#!/usr/bin/env bash
# Encrypted, deduplicated backups with restic. Repository: local folder or S3-compatible storage.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
set -a; . ./.env; set +a
: "${RESTIC_PASSWORD:?Run make env}"

STAGING="$ROOT/backups/staging"
REPO_DIR="$ROOT/backups/repo"
mkdir -p "$STAGING" "$REPO_DIR"
rm -f "$STAGING"/*

echo "1/3 Exporting data"
docker exec authentik-db pg_dump -U authentik authentik | gzip > "$STAGING/authentik.sql.gz"
docker exec fullmanny-db pg_dump -U postgres fullmanny | gzip > "$STAGING/fullmanny.sql.gz"
for vol in uptime-kuma crowdsec-config traefik-acme; do
  docker run --rm -v "fullmanny_${vol}:/data:ro" -v "$STAGING:/out" alpine \
    tar czf "/out/${vol}.tar.gz" -C /data .
done
# Vault: Raft snapshot (useless without the unseal keys, which are stored elsewhere)
# Least privilege: the snapshot-only token created by make vault-lockdown, else the root token
if [ -f "$ROOT/secrets/backup-token" ]; then
  token=$(cat "$ROOT/secrets/backup-token")
  docker exec -e VAULT_TOKEN="$token" vault vault token renew >/dev/null
else
  token=$(python3 -c "import json; print(json.load(open('$ROOT/secrets/vault-init.json'))['root_token'])")
fi
docker exec -e VAULT_TOKEN="$token" vault vault operator raft snapshot save /tmp/vault.snap >/dev/null
docker exec vault cat /tmp/vault.snap > "$STAGING/vault.snap"
docker exec vault rm -f /tmp/vault.snap

restic() {
  docker run --rm -e RESTIC_PASSWORD -e RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-/repo}" \
    -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY \
    -v "$REPO_DIR:/repo" -v "$STAGING:/data:ro" restic/restic "$@"
}

echo "2/3 Sending to restic repository (${RESTIC_REPOSITORY:-backups/repo})"
restic cat config >/dev/null 2>&1 || restic init
restic backup /data --tag secure-stack

echo "3/3 Applying retention (7 daily, 4 weekly, 6 monthly)"
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
restic snapshots --latest 3
