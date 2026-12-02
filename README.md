# Active Directory Home Lab

A small company network built in VirtualBox to practice Windows Server administration and
helpdesk work: an Active Directory domain, DNS, users and groups, Group Policy, and a Linux
client joined to the domain. Everything is scripted in PowerShell so the lab can be rebuilt.

## Lab layout

| Machine | OS | Role | Address |
|---|---|---|---|
| DC01 | Windows Server 2022 (Evaluation) | Domain controller, DNS | 10.0.2.10 (static) |
| ubuntu01 | Ubuntu 26.04 LTS | Domain-joined Linux client (realmd + SSSD) | DHCP (10.0.2.100) |

- **Domain:** `pukarlab.local` (NetBIOS name `PUKARLAB`), forest and domain level Windows Server 2016
- **Network:** VirtualBox NAT Network `LabNet` (`10.0.2.0/24`); DC01 forwards internet DNS lookups.
  The network's DHCP hands out `10.0.2.100`–`10.0.2.200` (clear of DC01's static address) with DC01 as the
  DNS server and `pukarlab.local` as the domain name.

## Scripts

| Script | What it does |
|---|---|
| [`scripts/01-New-Forest.ps1`](scripts/01-New-Forest.ps1) | Installs the AD DS role if needed and creates the `pukarlab.local` forest with DNS. Prompts for the restore-mode password; nothing secret is stored. |
| [`scripts/02-Test-Domain.ps1`](scripts/02-Test-Domain.ps1) | Read-only health check: domain, global catalog, core services, DC SRV record, DNS forwarding. |
| [`scripts/03-New-LabUsers.ps1`](scripts/03-New-LabUsers.ps1) | Builds the company from [`data/users.csv`](data/users.csv): OUs, security groups, 20 users, password and lockout policy, and helpdesk delegation. Safe to re-run (existing objects are skipped). |
| [`scripts/04-New-LabSharesAndGPOs.ps1`](scripts/04-New-LabSharesAndGPOs.ps1) | Department and public file shares with NTFS permissions, and three Group Policy objects: drive maps, screen lock, logon banner. |
| [`scripts/05-join-ubuntu.sh`](scripts/05-join-ubuntu.sh) | Joins an Ubuntu desktop to the domain with realmd + SSSD: DNS to the DC, computer account in `Workstations`, only `GG_AllStaff` may sign in, `GG_IT` gets sudo, home folders created at first sign-in. Prompts for the domain Administrator password. |

## Helpdesk runbooks

Each runbook is a short procedure in [`docs/runbooks`](docs/runbooks) plus a PowerShell script in
[`runbooks`](runbooks) that does the steps the same way every time.

| Ticket | Procedure | Script |
|---|---|---|
| Forgot or expired password | [password-reset.md](docs/runbooks/password-reset.md) | `Reset-StaffPassword.ps1` |
| Account locked out | [account-unlock.md](docs/runbooks/account-unlock.md) | `Unlock-StaffAccount.ps1` |
| New hire | [new-hire.md](docs/runbooks/new-hire.md) | `New-StaffMember.ps1` |
| Leaver | [offboarding.md](docs/runbooks/offboarding.md) | `Remove-StaffMember.ps1` |

Shared rules (in [`HelpdeskTools.psm1`](runbooks/HelpdeskTools.psm1)):
- **Scope:** the scripts refuse any account outside the Staff OU (admins, service accounts) and any disabled
  account, matching what the helpdesk is delegated to do.
- **Audit:** every action is appended to `C:\LabSetup\helpdesk-log.csv` with who, what, when and the ticket
  number. Passwords are never logged; temporary passwords are shown once to read to the user.
- **Identity first:** the reset procedure starts with verifying the caller (call back on a known number),
  since a password reset hands over an account.
- **Offboarding disables, never deletes,** and records the removed groups so access can be restored exactly.

[`tests/Test-Runbooks.ps1`](tests/Test-Runbooks.ps1) runs a throwaway employee through the whole lifecycle
against the live domain: hired, locked out by six wrong passwords, unlocked, reset, offboarded. It checks
Active Directory after every step, confirms the Administrator account is refused, checks the audit log
has every action and no password, then deletes the test account. Result on DC01: all 15 checks pass.

![Runbook test: all 15 checks pass](docs/img/runbook-test.png)

## Linux client

`ubuntu01` is a member of `pukarlab.local` (`realm list` shows `configured: kerberos-member`), and its
computer account sits in `OU=Workstations`, with a DNS record registered on DC01.

- `id mlindqvist` on Ubuntu returns the AD user and her AD groups (`gg_allstaff`, `gg_it`), so users and
  groups come straight from the directory with no local accounts.
- Sign-in is limited to `GG_AllStaff` (`realm permit --groups`).
- `sudo -l -U mlindqvist` (IT) shows full sudo; `sudo -l -U lpetrov` (Sales) is refused.

Problems solved on the way (good interview material):
- **`.local` and multicast DNS:** Ubuntu sends `*.local` names to mDNS and stops there, so the domain could
  not be found. The script removes `mdns4_minimal [NOTFOUND=return]` from `/etc/nsswitch.conf` and points
  the connection's DNS at the DC.
- **Hostname length:** computer account names are limited to 15 characters (NetBIOS), so the VM is renamed
  from its 20-character default to `ubuntu01` before joining.
- **Group name case:** SSSD reports AD groups in lower case, so the sudo rule uses `%gg_it`, not `%GG_IT`.
- **"Preauthentication failed"** during the join is Kerberos for a wrong password; the built-in
  Administrator is exempt from lockout, so a mistyped password is harmless.

## File shares and Group Policy

| Share | Who can use it |
|---|---|
| `\\dc01.pukarlab.local\Departments` | One folder per department. Each department group can modify only its own folder; access-based enumeration hides the others. |
| `\\dc01.pukarlab.local\Public` | Every employee (`GG_AllStaff`) can read and write. |

Share permissions allow Authenticated Users to change; the NTFS permissions on each folder do the real
access control (folder inheritance is removed so nothing leaks down from the parent).

| GPO | Linked to | What it does |
|---|---|---|
| Staff - Drive Maps | Staff | `P:` = Public for everyone; `S:` = the user's own department folder, chosen by group membership (item-level targeting) |
| Staff - Screen Lock | Staff | Password-protected screen saver after 10 minutes |
| Workstations - Logon Banner | Workstations | "Authorized use only" notice before sign-in |

Drive maps are Group Policy Preferences, which have no PowerShell cmdlet, so the script writes
`Drives.xml` into SYSVOL and registers the Drive Maps client-side extension on the GPO, the same thing the
Group Policy Management Editor does. Verified with `Get-GPOReport` (it lists the Drive Maps extension) and
matching AD and SYSVOL version numbers for every GPO. The shares sit on the domain controller to keep the lab
to two VMs; a real company would use a separate file server.

## Directory layout

```
pukarlab.local
└── PukarLab
    ├── Staff
    │   ├── IT (4)   ├── HR (3)   ├── Finance (4)   ├── Sales (5)   └── Marketing (4)
    ├── Groups          GG_IT, GG_HR, GG_Finance, GG_Sales, GG_Marketing,
    │                   GG_AllStaff (nests the five department groups), GG_Helpdesk
    ├── Workstations    domain-joined clients go here
    └── Disabled Users  offboarded accounts are moved here
```

- **Usernames:** first initial + last name (`mlindqvist`); sign-in as `PUKARLAB\mlindqvist` or `mlindqvist@pukarlab.local`.
- **Starting passwords:** random, 16 characters, must be changed at first sign-in. Saved only on DC01 in
  `C:\LabSetup\initial-passwords.csv` (Administrators only), never in this repo.
- **Password policy:** 12+ characters, complexity on, 12 remembered, 90-day maximum age, lockout after
  5 failed attempts for 15 minutes.
- **Least privilege:** `GG_Helpdesk` (the two helpdesk technicians) can reset passwords and unlock accounts
  inside `Staff` only, through delegated permissions; it is not a Domain Admins member.
- The people in `users.csv` are fictional.

## Progress

- [x] DC01: Windows Server 2022 installed, renamed, static IP
- [x] Domain `pukarlab.local` created; DNS working (all health checks pass)
- [x] Organizational units, 20 users and security groups from a CSV
- [x] Password and lockout policy; helpdesk delegation (reset and unlock only)
- [x] File shares with per-department NTFS permissions; Group Policy for drive maps, screen lock, logon banner
- [x] Ubuntu client joined to the domain (realmd + SSSD); staff-only sign-in, sudo for IT
- [x] Helpdesk runbooks: password reset, account unlock, new hire, offboarding (scripted and tested end to end)

## Notes

- **Getting scripts onto DC01:** VirtualBox Guest Additions are installed, and this repo folder is shared
  into the VM read-only (`net use Z: \\VBoxSvr\adlab`). Scripts are copied to `C:\Lab` and run with
  `powershell -ExecutionPolicy Bypass -File ...`.
- **Gotcha found:** in Windows PowerShell 5.1, `$PSScriptRoot` is empty inside `param()` default values,
  so script-relative paths are resolved in the script body instead.

- **Why DNS on the domain controller:** clients find domain controllers through DNS SRV records
  (`_ldap._tcp.dc._msdcs.pukarlab.local`), so the domain cannot work without it.
- **Why `.local`:** the lab never faces the internet, so a private name avoids clashing with a real
  public domain.
- The two warnings shown while creating the forest are expected in a lab: there is no parent DNS
  zone to delegate from, and Windows Server 2022 blocks old NT 4.0-era cryptography by default.

## Author

**Pukar Puri**: [GitHub](https://github.com/PukarPuri17) · [LinkedIn](https://www.linkedin.com/in/pukar-puri-pp2003) · [Portfolio](https://pukarpuri17.github.io)
