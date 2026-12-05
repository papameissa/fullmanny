# Day-to-day administration without the root token

path "secret/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "database/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}

path "auth/approle/role/fullmanny/*" {
  capabilities = ["create", "read", "update"]
}

path "sys/leases/*" {
  capabilities = ["read", "update", "list", "sudo"]
}

path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
