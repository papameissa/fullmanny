#!/usr/bin/env bash
# Internal CA and Vault server certificate. In a company, use the corporate PKI instead.
source "$(dirname "$0")/vault-lib.sh"

CA_DIR="$ROOT_DIR/secrets/ca"
TLS_DIR="$ROOT_DIR/secrets/tls"
mkdir -p "$CA_DIR" "$TLS_DIR"

if [ -f "$TLS_DIR/vault.crt" ]; then
  info "Certificates already exist (delete secrets/tls to regenerate)."
  exit 0
fi

info "1/2 Internal certificate authority (10 years)"
openssl req -x509 -newkey rsa:4096 -sha256 -days 3650 -nodes \
  -keyout "$CA_DIR/ca.key" -out "$TLS_DIR/ca.crt" \
  -subj "/O=Fullmanny/CN=Fullmanny internal CA" 2>/dev/null
chmod 600 "$CA_DIR/ca.key"

info "2/2 Vault server certificate (1 year)"
openssl req -newkey rsa:2048 -sha256 -nodes \
  -keyout "$TLS_DIR/vault.key" -out "$CA_DIR/vault.csr" \
  -subj "/O=Fullmanny/CN=vault" 2>/dev/null
cat > "$CA_DIR/vault.ext" <<EOF
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:vault,DNS:localhost,IP:127.0.0.1
EOF
openssl x509 -req -in "$CA_DIR/vault.csr" -CA "$TLS_DIR/ca.crt" -CAkey "$CA_DIR/ca.key" \
  -CAcreateserial -out "$TLS_DIR/vault.crt" -days 365 -sha256 -extfile "$CA_DIR/vault.ext" 2>/dev/null
chmod 644 "$TLS_DIR/ca.crt" "$TLS_DIR/vault.crt"
chmod 600 "$TLS_DIR/vault.key"

# The key must be readable by the vault user inside the container, and nobody else
uid=$(docker run --rm --entrypoint id "hashicorp/vault:${VAULT_TAG:-1.18}" -u vault)
sudo chown "$uid" "$TLS_DIR/vault.key"
ok "Certificates created (the CA key never leaves secrets/ca)"
