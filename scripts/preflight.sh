#!/usr/bin/env bash
# Pre-launch checks before the stack is exposed to the Internet. Read-only: it changes nothing.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

FAILS=0; WARNS=0
pass() { printf '\033[1;32m[OK]\033[0m   %s\n' "$*"; }
bad()  { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*"; FAILS=$((FAILS + 1)); }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; WARNS=$((WARNS + 1)); }
envv() { grep -E "^$1=" .env 2>/dev/null | head -1 | cut -d= -f2-; }

echo "== Configuration =="
[ -f .env ] || { bad ".env missing: run make env"; exit 1; }
[ "$(envv MODE)" = prod ] && pass "MODE=prod (Let's Encrypt certificates)" || bad "MODE is not prod"
domain=$(envv DOMAIN)
case "$domain" in *.lab|*.local|"") bad "DOMAIN '$domain' is not a public name" ;; *) pass "DOMAIN=$domain" ;; esac
[ -n "$(envv ACME_EMAIL)" ] && pass "ACME_EMAIL set" || bad "ACME_EMAIL empty"
[ "$(stat -c %a .env)" = 600 ] && pass ".env readable by its owner only" || bad ".env permissions are not 600"

echo "== Secrets stay out of Git =="
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  tracked=$(git ls-files | grep -E '(^|/)\.env$|^secrets/|^generated/|^backups/|\.tfstate|terraform\.tfvars$|secrets\.yml$' || true)
  [ -z "$tracked" ] && pass "No secret file tracked" || bad "Tracked secret files: $tracked"
  leaked=0
  # Dump the history once to a private temp file (grep -q on a live pipe trips pipefail)
  history=$(mktemp); chmod 600 "$history"; trap 'rm -f "$history"' EXIT
  git log --all -p > "$history"
  # Every secret value from .env must be absent from the whole history (values are never printed)
  while IFS='=' read -r key value; do
    case "$key" in *PASSWORD*|*SECRET*|*TOKEN*|*KEY*) ;; *) continue ;; esac
    [ ${#value} -ge 12 ] || continue
    if grep -qF -- "$value" "$history"; then bad "Value of $key found in Git history"; leaked=1; fi
  done < <(grep -E '^[A-Z_]+=' .env)
  [ "$leaked" = 0 ] && pass "No .env secret value in Git history"
else
  warn "Not a Git checkout: history not checked"
fi

echo "== Vault =="
if [ -f secrets/vault-init.json ]; then
  warn "Unseal keys and root token still on this server: run make vault-lockdown once everything works"
elif [ -f secrets/backup-token ]; then
  pass "Vault locked down (keys off the server)"
else
  warn "Vault not initialised yet: make vault-init vault-configure, then make vault-lockdown"
fi

echo "== Backups =="
repo=$(envv RESTIC_REPOSITORY)
case "$repo" in
  s3:*|b2:*|sftp:*|rest:*|azure:*|gs:*) pass "Backups leave the server (${repo%%:*})" ;;
  *) warn "Backups stay on this server: a compromised or deleted VM takes them too (set RESTIC_REPOSITORY)" ;;
esac

echo "== Exposed ports =="
if ! command -v ss >/dev/null; then
  warn "ss not found: exposed ports not checked"
else
  public=$(ss -Hltn | awk '{print $4}' | grep -vE '^(127\.|\[::1\]|::1)' | sed 's/.*://' | sort -un | tr '\n' ' ')
  extra=$(echo "$public" | tr ' ' '\n' | grep -vxE '22|80|443|' || true)
  [ -z "$extra" ] && pass "Only SSH, HTTP and HTTPS listen publicly ($public)" || bad "Unexpected public ports: $extra"
fi

echo "== SSH =="
if [ -r /etc/ssh/sshd_config.d/10-fullmanny-hardening.conf ]; then pass "SSH hardened (keys only, no root)"
else warn "SSH not hardened: sudo bash scripts/harden-host.sh"; fi

echo
echo "Manual checks: Authentik bootstrap password changed and MFA enrolled on the admin account."
echo "Result: $FAILS failure(s), $WARNS warning(s)"
[ "$FAILS" = 0 ]
