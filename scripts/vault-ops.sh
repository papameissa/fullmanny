#!/usr/bin/env bash
# Day-to-day Vault operations.
# Usage: vault-ops.sh unseal | status | db-roles | revoke-db | rotate-secret-id | snapshot
source "$(dirname "$0")/vault-lib.sh"

case "${1:-}" in
  unseal)
    wait_vault
    unseal_vault
    ok "Vault unsealed."
    ;;
  status)
    vault_cli status || true
    ;;
  db-roles)
    docker exec fullmanny-db psql -U postgres -d fullmanny -c \
      "SELECT rolname AS account, rolvaliduntil AS expires FROM pg_roles WHERE rolname LIKE 'v-%' OR rolname = 'vault' ORDER BY rolname;"
    ;;
  revoke-db)
    # Stop here if the login fails: $(...) alone would swallow the error and run with an empty token
    VAULT_TOKEN=$(admin_token) || exit 1
    VAULT_TOKEN=$VAULT_TOKEN vault_cli lease revoke -sync -prefix database/creds/fullmanny-app
    ok "Every database account issued to the site has been dropped; it will get a new one."
    ;;
  rotate-secret-id)
    VAULT_TOKEN=$(admin_token) || exit 1; export VAULT_TOKEN
    old=$(cat "$ROOT_DIR/secrets/approle.accessor")
    resp=$(vault_cli write -f -format=json auth/approle/role/fullmanny/secret-id)
    echo "$resp" | json_field "['data']['secret_id']" | tr -d '\n' \
      | write_app_secret "$ROOT_DIR/secrets/approle/secret_id"
    echo "$resp" | json_field "['data']['secret_id_accessor']" > "$ROOT_DIR/secrets/approle.accessor"
    vault_cli write auth/approle/role/fullmanny/secret-id-accessor/destroy secret_id_accessor="$old" >/dev/null
    docker restart fullmanny >/dev/null
    ok "Old secret_id destroyed, site restarted with the new one."
    ;;
  snapshot)
    stamp=$(date +%Y%m%d-%H%M)
    VAULT_TOKEN=$(admin_token) || exit 1
    VAULT_TOKEN=$VAULT_TOKEN vault_cli operator raft snapshot save "/vault/backup/vault-$stamp.snap"
    ok "Snapshot saved to backups/vault-$stamp.snap"
    ;;
  *)
    echo "Usage: $0 unseal | status | db-roles | revoke-db | rotate-secret-id | snapshot"; exit 1 ;;
esac
