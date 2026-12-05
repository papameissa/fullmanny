# Least privilege for the Fullmanny site

path "secret/data/fullmanny" {
  capabilities = ["read"]
}

path "database/creds/fullmanny-app" {
  capabilities = ["read"]
}

path "sys/leases/renew" {
  capabilities = ["update"]
}

path "auth/token/renew-self" {
  capabilities = ["update"]
}
