#!/usr/bin/env bash
# Joins an Ubuntu desktop to the pukarlab.local Active Directory domain with realmd + SSSD,
# so staff sign in with their domain accounts. Run with sudo. Safe to run again.
#
# The only secret is the domain Administrator password, which `realm join` prompts for.
set -euo pipefail

DOMAIN="pukarlab.local"
DC_IP="10.0.2.10"
NEW_HOSTNAME="ubuntu01"                     # 15 characters max (NetBIOS limit for computer accounts)
COMPUTER_OU="OU=Workstations,OU=PukarLab,DC=pukarlab,DC=local"
LOGIN_GROUP="GG_AllStaff"                   # only staff may sign in
SUDO_GROUP="gg_it"                          # IT staff get sudo (SSSD reports AD group names in lower case)

if [[ $EUID -ne 0 ]]; then echo "Run with sudo." >&2; exit 1; fi
step() { printf '\n=== %s\n' "$*"; }

step "Hostname -> ${NEW_HOSTNAME}"
hostnamectl set-hostname "${NEW_HOSTNAME}"
sed -i "s/^127\.0\.1\.1.*/127.0.1.1\t${NEW_HOSTNAME}.${DOMAIN} ${NEW_HOSTNAME}/" /etc/hosts

step "DNS -> domain controller ${DC_IP}"
# Point the wired connection at the DC for DNS, with pukarlab.local as the search domain.
CON="$(nmcli -t -f NAME,TYPE connection show --active | awk -F: '$2 ~ /ethernet/ {print $1; exit}')"
nmcli connection modify "${CON}" ipv4.dns "${DC_IP}" ipv4.dns-search "${DOMAIN}" ipv4.ignore-auto-dns yes
nmcli connection up "${CON}" >/dev/null
# Ubuntu sends *.local names to multicast DNS (home-network discovery) and stops there.
# Remove that shortcut so pukarlab.local is resolved by the domain controller.
sed -i 's/ mdns4_minimal \[NOTFOUND=return\]//' /etc/nsswitch.conf
host -t SRV "_ldap._tcp.dc._msdcs.${DOMAIN}"

step "Packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq realmd sssd sssd-tools libnss-sss libpam-sss adcli samba-common-bin \
    oddjob oddjob-mkhomedir packagekit krb5-user >/dev/null

step "Discover and join"
realm discover "${DOMAIN}"
if realm list | grep -q "domain-name: ${DOMAIN}"; then
    echo "Already joined to ${DOMAIN}."
else
    realm join --user=Administrator --computer-ou="${COMPUTER_OU}" "${DOMAIN}"
fi

step "SSSD: short user names, home folders created at first sign-in"
sed -i 's/^use_fully_qualified_names = .*/use_fully_qualified_names = False/' /etc/sssd/sssd.conf
sed -i 's|^fallback_homedir = .*|fallback_homedir = /home/%u|' /etc/sssd/sssd.conf
pam-auth-update --enable mkhomedir
systemctl restart sssd

step "Access: ${LOGIN_GROUP} may sign in; ${SUDO_GROUP} gets sudo"
realm deny --all
realm permit --groups "${LOGIN_GROUP}"
echo "%${SUDO_GROUP} ALL=(ALL:ALL) ALL" > /etc/sudoers.d/pukarlab-it
chmod 440 /etc/sudoers.d/pukarlab-it
visudo -cf /etc/sudoers.d/pukarlab-it

step "Check"
realm list
id mlindqvist
grep -E '^simple_allow_groups' /etc/sssd/sssd.conf
sudo -l -U mlindqvist | tail -n 2     # IT: allowed
sudo -l -U lpetrov | tail -n 1        # Sales: not allowed
echo "Done."
