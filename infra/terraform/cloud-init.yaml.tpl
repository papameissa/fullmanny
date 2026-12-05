#cloud-config
# Minimal bootstrap: a sudo user for Ansible; hardening is done by the playbook.
users:
  - name: deploy
    groups: [sudo]
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    ssh_authorized_keys:
      - ${ssh_public_key}
package_update: true
packages:
  - python3
