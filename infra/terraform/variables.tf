variable "hcloud_token" {
  description = "Hetzner Cloud API token (export TF_VAR_hcloud_token, never commit it)"
  type        = string
  sensitive   = true
}

variable "name" {
  description = "Server name, usually the client's short name"
  type        = string
  default     = "secure-stack"
}

variable "server_type" {
  description = "Server size; 2 vCPU / 4 GB RAM is enough for the stack (check current offers)"
  type        = string
  default     = "cx22"
}

variable "location" {
  description = "Data centre (fsn1, nbg1, hel1...)"
  type        = string
  default     = "fsn1"
}

variable "ssh_public_key_path" {
  description = "Public key used for the deploy user"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "admin_cidrs" {
  description = "Addresses allowed to reach SSH, e.g. [\"41.82.10.20/32\"]"
  type        = list(string)
}
