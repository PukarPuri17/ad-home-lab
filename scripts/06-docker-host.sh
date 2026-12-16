#!/usr/bin/env bash
# Prepares ubuntu01 to run the helpdesk ticket system: Docker from the Ubuntu archive, plus
# key-only SSH so the lab can be managed from the host. Run with sudo. Safe to run again.
#
# Usage: sudo bash 06-docker-host.sh [public-key-file]
set -euo pipefail

if [[ $EUID -ne 0 || -z "${SUDO_USER:-}" ]]; then echo "Run with sudo from your own account." >&2; exit 1; fi
KEY_FILE="${1:-}"
HOME_DIR="$(getent passwd "${SUDO_USER}" | cut -d: -f6)"
step() { printf '\n=== %s\n' "$*"; }

step "Waiting for DNS (DC01 must be up)"
until getent hosts archive.ubuntu.com >/dev/null; do sleep 5; done

step "Packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq docker.io docker-compose-v2 openssh-server >/dev/null

step "SSH: keys only"
cat > /etc/ssh/sshd_config.d/10-lab.conf <<'CONF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
CONF
if [[ -n "${KEY_FILE}" ]]; then
    install -d -m 700 -o "${SUDO_USER}" -g "$(id -gn "${SUDO_USER}")" "${HOME_DIR}/.ssh"
    touch "${HOME_DIR}/.ssh/authorized_keys"
    grep -qxFf "${KEY_FILE}" "${HOME_DIR}/.ssh/authorized_keys" || cat "${KEY_FILE}" >> "${HOME_DIR}/.ssh/authorized_keys"
    chown "${SUDO_USER}:" "${HOME_DIR}/.ssh/authorized_keys"
    chmod 600 "${HOME_DIR}/.ssh/authorized_keys"
fi
sshd -t
systemctl enable --now ssh
systemctl restart ssh

step "Docker: ${SUDO_USER} may use it (equivalent to root on this VM)"
systemctl enable --now docker
usermod -aG docker "${SUDO_USER}"

step "Check"
docker --version
docker compose version
hostname -I
echo "Done."
