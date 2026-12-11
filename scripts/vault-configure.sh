#!/usr/bin/env bash
# Configure Vault for the Fullmanny site. Safe to re-run.
source "$(dirname "$0")/vault-lib.sh"
: "${FULLMANNY_VAULT_DB_PASSWORD:?Run via make (variables from .env)}"
: "${CROWDSEC_BOUNCER_KEY:?Run via make (variables from .env)}"

wait_vault
VAULT_TOKEN=$(root_token); export VAULT_TOKEN

info "Waiting for the site database..."
for _ in $(seq 1 30); do
  docker exec fullmanny-db pg_isready -U postgres -d fullmanny >/dev/null 2>&1 && break
  sleep 2
done

has() { vault_cli "$1" list -format=json 2>/dev/null | grep -q "\"$2/\""; }

info "1/6 Audit log"
has audit file || vault_cli audit enable file file_path=/vault/logs/audit.log >/dev/null

info "2/6 Static secrets (KV v2)"
has secrets secret || vault_cli secrets enable -path=secret kv-v2 >/dev/null
# Rewritten on every run so a rotated bouncer key in .env is picked up
vault_cli kv patch secret/fullmanny crowdsec_bouncer_key="$CROWDSEC_BOUNCER_KEY" >/dev/null 2>&1 || \
  vault_cli kv put secret/fullmanny \
    flask_secret_key="$(openssl rand -hex 32)" \
    crowdsec_bouncer_key="$CROWDSEC_BOUNCER_KEY" >/dev/null

info "3/6 Dynamic PostgreSQL credentials"
has secrets database || vault_cli secrets enable database >/dev/null
if ! vault_cli read database/config/fullmanny >/dev/null 2>&1; then
  vault_cli write database/config/fullmanny \
    plugin_name=postgresql-database-plugin \
    connection_url="postgresql://{{username}}:{{password}}@fullmanny-db:5432/fullmanny?sslmode=disable" \
    allowed_roles="fullmanny-app" \
    username="vault" password="$FULLMANNY_VAULT_DB_PASSWORD" >/dev/null
  # From now on nobody knows the vault account's password
  vault_cli write -f database/rotate-root/fullmanny >/dev/null
fi
# Revoke exactly what was granted: vault is not the owner, so REVOKE ALL is refused by PostgreSQL
vault_cli write database/roles/fullmanny-app \
  db_name=fullmanny \
  creation_statements="CREATE ROLE \"{{name}}\" WITH LOGIN PASSWORD '{{password}}' VALID UNTIL '{{expiration}}'; GRANT SELECT, INSERT ON messages TO \"{{name}}\"; GRANT USAGE ON SEQUENCE messages_id_seq TO \"{{name}}\";" \
  revocation_statements="REVOKE SELECT, INSERT ON messages FROM \"{{name}}\"; REVOKE USAGE ON SEQUENCE messages_id_seq FROM \"{{name}}\"; DROP ROLE IF EXISTS \"{{name}}\";" \
  default_ttl=1h max_ttl=24h >/dev/null

info "4/6 Policies"
vault_cli policy write fullmanny - < "$ROOT_DIR/vault/policies/fullmanny.hcl" >/dev/null
vault_cli policy write ops - < "$ROOT_DIR/vault/policies/ops.hcl" >/dev/null
vault_cli policy write backup - < "$ROOT_DIR/vault/policies/backup.hcl" >/dev/null

info "5/6 AppRole bound to the site's IP address"
has auth approle || vault_cli auth enable approle >/dev/null
vault_cli write auth/approle/role/fullmanny \
  token_policies=fullmanny token_ttl=1h token_max_ttl=4h \
  secret_id_bound_cidrs=172.32.0.20/32 token_bound_cidrs=172.32.0.20/32 >/dev/null

info "6/6 Delivering the AppRole credentials to the site"
if [ ! -f "$ROOT_DIR/secrets/approle.accessor" ]; then
  vault_cli read -field=role_id auth/approle/role/fullmanny/role-id \
    | write_app_secret "$ROOT_DIR/secrets/approle/role_id"
  resp=$(vault_cli write -f -format=json auth/approle/role/fullmanny/secret-id)
  echo "$resp" | json_field "['data']['secret_id']" | tr -d '\n' \
    | write_app_secret "$ROOT_DIR/secrets/approle/secret_id"
  echo "$resp" | json_field "['data']['secret_id_accessor']" > "$ROOT_DIR/secrets/approle.accessor"
fi

docker restart fullmanny >/dev/null 2>&1 || true
ok "Vault configured, site restarted."
