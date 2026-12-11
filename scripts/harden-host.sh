#!/usr/bin/env bash
# Harden a fresh Ubuntu cloud server before exposing Fullmanny (run once, as root, on the server).
# - SSH: keys only, no root login, fewer auth attempts
# - automatic security updates
# - host firewall: only SSH, HTTP and HTTPS accepted (Oracle Cloud images reject them by default)
set -euo pipefail

ok()   { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || fail "Run with sudo."
grep -qi ubuntu /etc/os-release || fail "Written for Ubuntu (Oracle Cloud / Hetzner images)."

# Lockout guard: refuse to disable passwords unless the admin can already log in with a key
admin="${SUDO_USER:-}"
[ -n "$admin" ] && [ "$admin" != root ] || fail "Run as your admin user with sudo, not as root directly."
keys="$(getent passwd "$admin" | cut -d: -f6)/.ssh/authorized_keys"
[ -s "$keys" ] || fail "No SSH key in $keys: add one before disabling password logins."

echo "1/3 SSH"
cat > /etc/ssh/sshd_config.d/10-fullmanny-hardening.conf <<'EOF'
# Managed by scripts/harden-host.sh
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
LoginGraceTime 30
X11Forwarding no
AllowAgentForwarding no
EOF
sshd -t || fail "Invalid sshd configuration, nothing reloaded."
systemctl reload ssh 2>/dev/null || systemctl reload sshd
ok "Keys only, root login disabled. Keep this session open and test a new SSH login before closing it."

echo "2/3 Automatic security updates"
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq unattended-upgrades >/dev/null
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF
ok "Security updates install daily."

echo "3/3 Host firewall"
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iptables-persistent >/dev/null
for port in 80 443; do
  iptables -C INPUT -p tcp --dport "$port" -m state --state NEW -j ACCEPT 2>/dev/null && continue
  # Accept rules must come before the image's catch-all REJECT, or they never match
  reject=$(iptables -L INPUT --line-numbers -n | awk '$2 == "REJECT" {print $1; exit}')
  if [ -n "$reject" ]; then
    iptables -I INPUT "$reject" -p tcp --dport "$port" -m state --state NEW -j ACCEPT
  else
    iptables -A INPUT -p tcp --dport "$port" -m state --state NEW -j ACCEPT
  fi
done
netfilter-persistent save >/dev/null
ok "Ports 80 and 443 accepted and saved. Open them in the cloud firewall too (Oracle: VCN Security List)."

echo
echo "Next: make preflight, then start the stack."
