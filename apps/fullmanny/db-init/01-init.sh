#!/bin/bash
# Runs once, on the first start of the database
set -euo pipefail

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
  CREATE TABLE messages (
    id         serial PRIMARY KEY,
    name       text NOT NULL,
    email      text NOT NULL,
    body       text NOT NULL,
    source_ip  inet,
    created_at timestamptz NOT NULL DEFAULT now()
  );

  -- Vault's technical account: may create short-lived roles, nothing else.
  -- Its bootstrap password is rotated by Vault during configuration.
  CREATE ROLE vault WITH LOGIN CREATEROLE PASSWORD '${VAULT_DB_PASSWORD}';
  GRANT CONNECT ON DATABASE ${POSTGRES_DB} TO vault;
  GRANT SELECT, INSERT ON messages TO vault WITH GRANT OPTION;
  GRANT USAGE ON SEQUENCE messages_id_seq TO vault WITH GRANT OPTION;
EOSQL
