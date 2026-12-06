#!/usr/bin/env bash
# Shared helpers for the Vault scripts
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INIT_FILE="$ROOT_DIR/secrets/vault-init.json"
APP_UID=10001   # uid of the site's container user

info() { printf '\033[1;34m[i]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[OK]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

vault_cli() { docker exec -i -e VAULT_TOKEN="${VAULT_TOKEN:-}" vault vault "$@"; }
json_field() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)"; }

CA_CERT="$ROOT_DIR/secrets/tls/ca.crt"
API="https://127.0.0.1:8200/v1"

# Host-side API calls: secrets travel on stdin, never on a command line visible in ps
vault_api() { curl -sf --cacert "$CA_CERT" "$@"; }

# JSON body {"<field>": <stdin>, ...extra}: quotes or backslashes in a password stay safe
json_body() {
  python3 -c 'import json,sys; d=json.loads(sys.argv[2]); d[sys.argv[1]]=sys.stdin.read(); print(json.dumps(d))' "$1" "${2:-{\}}"
}

root_token() {
  [ -f "$INIT_FILE" ] || fail "Vault is not initialised: run make vault-init"
  json_field "['root_token']" < "$INIT_FILE"
}

# Token for day-to-day operations. Before lockdown: the root token from the init file.
# After lockdown: an explicit VAULT_TOKEN, or an interactive login as the 'admin' user.
admin_token() {
  if [ -n "${VAULT_TOKEN:-}" ]; then echo "$VAULT_TOKEN"; return; fi
  if [ -f "$INIT_FILE" ]; then root_token; return; fi
  local pw
  read -rsp "Vault admin password: " pw </dev/tty; echo >&2
  printf '%s' "$pw" | json_body password \
    | curl -s --cacert "$CA_CERT" -X POST --data @- "$API/auth/userpass/login/admin" \
    | python3 -c 'import json,sys
d = json.load(sys.stdin)
if "auth" not in d or not d["auth"]:
    sys.exit("Vault login failed: " + "; ".join(d.get("errors", ["no answer"])))
print(d["auth"]["client_token"])' || exit 1
}

# Unseal with keys from the init file, or typed by key holders once the file is gone
unseal_vault() {
  local i key
  for i in 0 1 2; do
    if [ -f "$INIT_FILE" ]; then
      key=$(json_field "['unseal_keys_b64'][$i]" < "$INIT_FILE")
    else
      read -rsp "Unseal key $((i + 1))/3: " key </dev/tty; echo >&2
    fi
    printf '%s' "$key" | json_body key | vault_api -X PUT --data @- "$API/sys/unseal" >/dev/null \
      || fail "Unseal key rejected"
  done
}

wait_vault() {
  info "Waiting for Vault..."
  for _ in $(seq 1 30); do
    # exit code 0 = unsealed, 2 = sealed: both mean Vault is answering
    set +e; vault_cli status >/dev/null 2>&1; rc=$?; set -e
    if [ "$rc" -eq 0 ] || [ "$rc" -eq 2 ]; then return 0; fi
    sleep 2
  done
  fail "Vault is not answering (docker logs vault)"
}

# Write a secret readable only by the site's container user
write_app_secret() {
  sudo install -D -o "$APP_UID" -g "$APP_UID" -m 400 /dev/stdin "$1"
}
