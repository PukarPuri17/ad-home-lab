# Active Directory Home Lab

A small company network built in VirtualBox to practice Windows Server administration and
helpdesk work: an Active Directory domain, DNS, users and groups, Group Policy, a Linux client
joined to the domain, and a help desk where approved tickets make the change in Active Directory
by themselves. Everything is scripted so the lab can be rebuilt.

## Lab layout

| Machine | OS | Role | Address |
|---|---|---|---|
| DC01 | Windows Server 2022 (Evaluation) | Domain controller, DNS | 10.0.2.10 (static) |
| ubuntu01 | Ubuntu 26.04 LTS | Domain-joined Linux client (realmd + SSSD); runs the help desk (osTicket in Docker) | DHCP (10.0.2.100) |

- **Domain:** `pukarlab.local` (NetBIOS name `PUKARLAB`), forest and domain level Windows Server 2016
- **Network:** VirtualBox NAT Network `LabNet` (`10.0.2.0/24`); DC01 forwards internet DNS lookups
  to 1.1.1.1 and 8.8.8.8.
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
| [`scripts/06-docker-host.sh`](scripts/06-docker-host.sh) | Installs Docker on `ubuntu01`. |
| [`scripts/07-install-helpdesk.sh`](scripts/07-install-helpdesk.sh) | Runs osTicket and MariaDB in Docker over HTTPS and sets up the request forms, ticket statuses and the worker's API key. Passwords are generated on the server. |
| [`scripts/08-Install-TicketWorker.ps1`](scripts/08-Install-TicketWorker.ps1) | Sets up the ticket worker on DC01: a managed service account with limited rights, the hand-off folder and a task that runs every minute. |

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
has every action and no password, then deletes the test account. Result on DC01: all 14 checks pass.

![Runbook test: all 14 checks pass](docs/img/runbook-test.png)

## Help desk: tickets that run themselves

Staff ask for a password reset, an unlock or a new account on a web form. A technician verifies the
person and sets the ticket to **Approved**. Within a minute DC01 picks it up, runs the same runbook script
a technician would, writes the result on the ticket and resolves it.

| The request | The result, two status changes later |
|---|---|
| ![Password reset form](docs/img/ticket-request.png) | ![Resolved ticket with the automation note](docs/img/ticket-resolved.png) |

How it stays safe:
- **The domain controller asks for work.** Nothing on the web server can push a command into it.
- **No stored password.** The worker runs as a group managed service account with rights on four
  departments only. IT and administrator accounts are refused by the script and by Active Directory itself.
- **Approval covers what was approved.** A ticket edited afterwards goes back to a person.
- **Temporary passwords never appear in a ticket or a log.** They go to a folder only the helpdesk can
  open, and are deleted after an hour.

The technician's procedure and the design are in
[ticket-automation.md](docs/runbooks/ticket-automation.md).

[`tests/Test-TicketWorker.ps1`](tests/Test-TicketWorker.ps1) sends real web requests and checks both the
ticket and Active Directory. Result on DC01: all 23 checks pass.

| What is tested | Checks |
|---|---|
| Password reset: nothing happens before approval, the new password works, it is not in the ticket or the log, a finished ticket never runs again | 9 |
| Unlock and new hire | 4 |
| Refused: Administrator, IT staff, disabled and unknown users, a command typed as a username, an unknown request type, a ticket edited after approval | 7 |
| Queue: no access without the key, a ticket can be claimed only once | 2 |
| The service account itself is denied on Administrator and IT accounts | 1 |

## Progress

- [x] DC01: Windows Server 2022 installed, renamed, static IP
- [x] Domain `pukarlab.local` created; DNS working (all health checks pass)
- [x] Organizational units, 20 users and security groups from a CSV
- [x] Password and lockout policy; helpdesk delegation (reset and unlock only)
- [x] File shares with per-department NTFS permissions; Group Policy for drive maps, screen lock, logon banner
- [x] Ubuntu client joined to the domain (realmd + SSSD); staff-only sign-in, sudo for IT
- [x] Helpdesk runbooks: password reset, account unlock, new hire, offboarding (scripted and tested end to end)
- [x] Help desk: web requests that, once approved, run the runbooks and report back on the ticket

## Notes

- **Getting scripts onto DC01:** VirtualBox Guest Additions are installed, and this repo folder is shared
  into the VM read-only (`net use Z: \\VBoxSvr\adlab`). Scripts are copied to `C:\Lab` and run with
  `powershell -ExecutionPolicy Bypass -File ...`.
- **Gotcha found:** in Windows PowerShell 5.1, `$PSScriptRoot` is empty inside `param()` default values,
  so script-relative paths are resolved in the script body instead.

- **DC01 kept freezing, and the cause was its clock.** With Hyper-V features on, VirtualBox runs in a slower
  mode. Windows was using the old real-time clock chip, about 1,900 interrupts a second, and each one was so
  slow that the server did nothing but answer its clock. VirtualBox's VM statistics showed it;
  `VBoxManage modifyvm DC01 --hpet on` fixed it, and startup went from over 15 minutes to about two.

- **Why DNS on the domain controller:** clients find domain controllers through DNS SRV records
  (`_ldap._tcp.dc._msdcs.pukarlab.local`), so the domain cannot work without it.
- **Why `.local`:** the lab never faces the internet, so a private name avoids clashing with a real
  public domain.
- The two warnings shown while creating the forest are expected in a lab: there is no parent DNS
  zone to delegate from, and Windows Server 2022 blocks old NT 4.0-era cryptography by default.

## Author

**Pukar Puri**: [GitHub](https://github.com/PukarPuri17) · [LinkedIn](https://www.linkedin.com/in/pukar-puri-pp2003) · [Portfolio](https://pukarpuri17.github.io)
