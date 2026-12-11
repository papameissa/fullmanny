#!/usr/bin/env bash
# Production hardening, run once everything works:
#   - an 'admin' user (ops policy, 8 h tokens) replaces the root token for daily work
#   - a snapshot-only periodic token for the nightly backup
#   - the 5 unseal keys are shown once, then the init file and root token are destroyed
# Afterwards, nothing stored on this server can unseal Vault or read every secret.
source "$(dirname "$0")/vault-lib.sh"

[ -f "$INIT_FILE" ] || fail "Already locked down (secrets/vault-init.json is gone)."
VAULT_TOKEN=$(root_token); export VAULT_TOKEN

info "1/4 Admin user (userpass, policy ops)"
vault_cli auth list -format=json | grep -q '"userpass/"' || vault_cli auth enable userpass >/dev/null
read -rsp "Choose the Vault admin password (16+ characters): " pw </dev/tty; echo
read -rsp "Repeat it: " pw2 </dev/tty; echo
[ "$pw" = "$pw2" ] || fail "Passwords differ"
[ "${#pw}" -ge 16 ] || fail "Password too short"
printf '%s' "$pw" | json_body password '{"token_policies":"ops","token_ttl":"1h","token_max_ttl":"8h"}' \
  | vault_api -X POST -H "X-Vault-Token: $VAULT_TOKEN" --data @- "$API/auth/userpass/users/admin" \
  || fail "Could not create the admin user"
unset pw pw2
ok "User admin created"

info "2/4 Backup token (snapshot only, renewed by every backup)"
( umask 077
  vault_cli token create -policy=backup -period=768h -orphan -display-name=backup -format=json \
    | json_field "['auth']['client_token']" | tr -d '\n' > "$ROOT_DIR/secrets/backup-token" )
ok "secrets/backup-token written (mode 600)"

info "3/4 Unseal keys: write them down NOW, then give each to a different person"
echo "    Any 3 of the 5 unseal Vault. They will not be shown again."
for i in 0 1 2 3 4; do
  printf '    Key %d: %s\n' "$((i + 1))" "$(json_field "['unseal_keys_b64'][$i]" < "$INIT_FILE")"
done
read -rp "Type SAVED once the 5 keys are stored outside this server: " answer </dev/tty
[ "$answer" = "SAVED" ] || fail "Aborted: nothing was deleted"
clear

info "4/4 Destroying the root token, the init file and the CA private key"
vault_cli token revoke -self >/dev/null
shred -u "$INIT_FILE"
[ -f "$ROOT_DIR/secrets/ca/ca.key" ] && shred -u "$ROOT_DIR/secrets/ca/ca.key"
ok "Locked down. Daily work: make vault-unseal (3 keys), other commands ask for the admin password."
