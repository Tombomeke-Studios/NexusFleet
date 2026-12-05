#!/usr/bin/env bash
# Turns a fresh Ubuntu Server VM into a template for NexusFleet lab VMs (lab/vm-template/README.md).
#
# Usage (on the VM, as root):
#   sudo bash prepare-template.sh ~/nexusfleet_lab.pub       # path to your public key
#   sudo bash prepare-template.sh "ssh-ed25519 AAAA... you"   # or the key itself
#
# What it does:
#   1. installs the updates (so the clones do not each have to update)
#   2. user "fleet": SSH key login only, sudo without a password (what NexusFleet needs)
#   3. SSH: no password login, no root login
#   4. network and first boot: DHCP on every ethernet card, and every clone makes its own SSH host keys and hostname
#   5. shows the IP address on the console's login screen
#   6. cleans up (machine-id, host keys, history) and powers off
#
# Deliberately NOT: Docker (Install-NexusNode installs it) and PowerShell (NexusFleet uses plain ssh).
# Do not start the template again afterwards. If it happens anyway: run this script again.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run this as root: sudo bash $0 <public key>" >&2; exit 1; }
ARG="${1:?Give your public key (a path to a .pub file, or the key itself)}"
if [[ -f "$ARG" ]]; then PUBKEY="$(cat "$ARG")"; else PUBKEY="$ARG"; fi
[[ "$PUBKEY" =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-)[^[:space:]]*\ [A-Za-z0-9+/=]+ ]] \
    || { echo "That does not look like a public key: $PUBKEY" >&2; exit 1; }

TEMPLATE_NAME="nexus-template"

echo "==> 1. Updates"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get -y upgrade
apt-get install -y --no-install-recommends openssh-server sudo ca-certificates curl

echo "==> 2. User fleet"
id fleet &>/dev/null || useradd --create-home --shell /bin/bash fleet
usermod --password '*' fleet          # no password login, but not a locked account either (sshd refuses those)
echo 'fleet ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/fleet
chmod 440 /etc/sudoers.d/fleet
visudo -cf /etc/sudoers.d/fleet
install -d -m 700 -o fleet -g fleet /home/fleet/.ssh
echo "$PUBKEY" > /home/fleet/.ssh/authorized_keys
chown fleet:fleet /home/fleet/.ssh/authorized_keys
chmod 600 /home/fleet/.ssh/authorized_keys

echo "==> 3. SSH with a key only"
# 10- sorts before 50-cloud-init.conf, and in sshd the first value wins.
cat > /etc/ssh/sshd_config.d/10-nexusfleet.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
systemctl enable ssh >/dev/null 2>&1 || true

echo "==> 4a. Network: DHCP on every ethernet card, not tied to the template's MAC address"
# The installer writes a netplan config that matches the template's MAC address. A clone with a new MAC address does
# not match it and gets no IP. So: move the old configs aside, and write one config for every en* card.
mkdir -p /root/netplan-backup
for f in /etc/netplan/*.yaml; do
    [ -e "$f" ] || continue
    [ "$(basename "$f")" = "01-nexusfleet.yaml" ] && continue
    mv "$f" /root/netplan-backup/
done
cat > /etc/netplan/01-nexusfleet.yaml <<'EOF'
network:
  version: 2
  ethernets:
    all-en:
      match:
        name: "en*"
      dhcp4: true
      dhcp-identifier: mac
EOF
chmod 600 /etc/netplan/01-nexusfleet.yaml
netplan generate

echo "==> 4b. First-boot service (host keys and hostname per clone)"
# The name comes from the machine-id: systemd creates a new one at the first boot of every clone, before any service
# starts. (A version that read the MAC address ran before the network card existed.)
cat > /usr/local/sbin/nexus-firstboot.sh <<EOF
#!/bin/bash
# Runs at every boot, and only does something when it is still needed.
[ -e /etc/ssh/ssh_host_ed25519_key ] || ssh-keygen -A
current=\$(cat /etc/hostname 2>/dev/null)
if [ "\$current" = "$TEMPLATE_NAME" ] || [ "\$current" = "node-" ] || [ -z "\$current" ]; then
    suffix=\$(head -c 4 /etc/machine-id)
    if [ -n "\$suffix" ]; then
        name="node-\$suffix"
        echo "\$name" > /etc/hostname
        hostname "\$name"
        sed -i "s/^127.0.1.1.*/127.0.1.1 \$name/" /etc/hosts
    fi
fi
EOF
chmod 755 /usr/local/sbin/nexus-firstboot.sh

cat > /etc/systemd/system/nexus-firstboot.service <<'EOF'
[Unit]
Description=NexusFleet template: own SSH host keys and hostname per clone
DefaultDependencies=no
After=local-fs.target
Before=network-pre.target ssh.service ssh.socket
Wants=network-pre.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/nexus-firstboot.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable nexus-firstboot.service

# Keep cloud-init out of the clones' hostname and network.
touch /etc/cloud/cloud-init.disabled 2>/dev/null || true

echo "==> 5. IP address on the console's login screen"
# \4 without an interface looks up the hostname's address (loopback); \4{enp0s3} shows the real IP. enp0s3 is the
# first card in VirtualBox; change it for another hypervisor.
sed -i '/^IP: /d' /etc/issue
printf 'IP: \\4{enp0s3}\n\n' >> /etc/issue

echo "==> 6. The template's hostname, and clean up"
echo "$TEMPLATE_NAME" > /etc/hostname
hostname "$TEMPLATE_NAME"
if grep -q '^127.0.1.1' /etc/hosts; then
    sed -i "s/^127.0.1.1.*/127.0.1.1 $TEMPLATE_NAME/" /etc/hosts
else
    echo "127.0.1.1 $TEMPLATE_NAME" >> /etc/hosts
fi
apt-get -y autoremove
apt-get clean
rm -f /etc/ssh/ssh_host_*                 # every clone makes its own host keys (first-boot service)
truncate -s 0 /etc/machine-id             # every clone gets its own machine-id, and so its own DHCP address
rm -f /var/lib/dbus/machine-id
ln -s /etc/machine-id /var/lib/dbus/machine-id
rm -f /root/.bash_history /home/*/.bash_history

echo
echo "Done. The VM powers off in 5 seconds. Do not start the template again: take a snapshot and clone it."
sleep 5
poweroff
