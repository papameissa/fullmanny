# Nightly backup job: may only take Raft snapshots, nothing else
path "sys/storage/raft/snapshot" {
  capabilities = ["read"]
}
