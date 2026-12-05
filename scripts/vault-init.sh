#!/usr/bin/env bash
# Initialise Vault (5 unseal keys, 3 required) and unseal it.
source "$(dirname "$0")/vault-lib.sh"

wait_vault
initialized=$(vault_cli status -format=json 2>/dev/null | json_field "['initialized']" || true)

if [ "$initialized" = "True" ]; then
  info "Vault is already initialised."
else
  info "Initialising: 5 key shares, threshold 3"
  mkdir -p "$(dirname "$INIT_FILE")"
  ( umask 077; vault_cli operator init -key-shares=5 -key-threshold=3 -format=json > "$INIT_FILE" )
  ok "Unseal keys and root token saved to secrets/vault-init.json (mode 600)"
  printf '\033[1;33m[!]\033[0m Once everything works, run make vault-lockdown to move the keys off this server.\n'
fi

info "Unsealing"
sealed=$(vault_cli status -format=json 2>/dev/null | json_field "['sealed']" || true)
if [ "$sealed" = "True" ]; then
  unseal_vault
fi
ok "Vault is unsealed."
