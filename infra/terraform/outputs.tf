output "ipv4" {
  description = "Create DNS records *.domain and domain pointing to this address"
  value       = hcloud_server.stack.ipv4_address
}

output "ansible_inventory_line" {
  value = "${hcloud_server.stack.ipv4_address} ansible_user=deploy"
}
