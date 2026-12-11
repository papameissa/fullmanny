#!/usr/bin/env bash
# Break-glass: reset the Vault admin password when it is lost.
# 3 unseal-key holders rebuild a temporary root token, the password is reset,
# then the root token is revoked at once. Nothing is written to disk.
source "$(dirname "$0")/vault-lib.sh"

[ -f "$INIT_FILE" ] && fail "Not locked down yet: the root token in secrets/vault-init.json still works."
wait_vault

info "1/4 Starting a root token generation (needs 3 unseal keys)"
vault_cli operator generate-root -cancel >/dev/null 2>&1 || true
init=$(vault_cli operator generate-root -init -format=json)
nonce=$(echo "$init" | json_field "['nonce']")
otp=$(echo "$init" | json_field "['otp']")

encoded=""
for i in 1 2 3; do
  read -rsp "Unseal key $i/3: " key </dev/tty; echo >&2
  resp=$(printf '%s' "$key" | json_body key "{\"nonce\":\"$nonce\"}" \
    | vault_api -X PUT --data @- "$API/sys/generate-root/update") || fail "Key rejected"
  encoded=$(echo "$resp" | json_field "['encoded_token']")
done
unset key
[ -n "$encoded" ] || fail "Root token generation did not complete"

info "2/4 Decoding the temporary root token"
root=$(echo "$encoded" | vault_cli operator generate-root -decode=- -otp="$otp" | tr -d '\r\n')

info "3/4 New admin password"
read -rsp "New Vault admin password (16+ characters): " pw </dev/tty; echo
read -rsp "Repeat it: " pw2 </dev/tty; echo
[ "$pw" = "$pw2" ] || { VAULT_TOKEN=$root vault_cli token revoke -self >/dev/null; fail "Passwords differ (root token revoked)"; }
[ "${#pw}" -ge 16 ] || { VAULT_TOKEN=$root vault_cli token revoke -self >/dev/null; fail "Too short (root token revoked)"; }
printf '%s' "$pw" | json_body password \
  | vault_api -X POST -H "X-Vault-Token: $root" --data @- "$API/auth/userpass/users/admin/password" \
  || { VAULT_TOKEN=$root vault_cli token revoke -self >/dev/null; fail "Could not set the password"; }
unset pw pw2
# Failed attempts may have triggered Vault's user lockout (5 failures = 15 min): lift it too
accessor=$(VAULT_TOKEN=$root vault_cli auth list -format=json | json_field "['userpass/']['accessor']")
VAULT_TOKEN=$root vault_cli write -f "sys/locked-users/$accessor/unlock/admin" >/dev/null 2>&1 || true

info "4/4 Revoking the temporary root token"
VAULT_TOKEN=$root vault_cli token revoke -self >/dev/null
unset root
ok "Admin password reset; the temporary root token no longer exists (see the audit log)."
