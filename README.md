# Active Directory Home Lab

A small company network built in VirtualBox to practice Windows Server administration and
helpdesk work: an Active Directory domain, DNS, users and groups, Group Policy, and a Linux
client joined to the domain. Everything is scripted in PowerShell so the lab can be rebuilt.

## Lab layout

| Machine | OS | Role | Address |
|---|---|---|---|
| DC01 | Windows Server 2022 (Evaluation) | Domain controller, DNS | 10.0.2.10 (static) |
| project01 | Ubuntu 25.04 | Domain-joined Linux client (planned) | DHCP |

- **Domain:** `pukarlab.local` (NetBIOS name `PUKARLAB`), forest and domain level Windows Server 2016
- **Network:** VirtualBox NAT Network `10.0.2.0/24`; DC01 forwards internet DNS lookups

## Scripts

| Script | What it does |
|---|---|
| [`scripts/01-New-Forest.ps1`](scripts/01-New-Forest.ps1) | Installs the AD DS role if needed and creates the `pukarlab.local` forest with DNS. Prompts for the restore-mode password; nothing secret is stored. |
| [`scripts/02-Test-Domain.ps1`](scripts/02-Test-Domain.ps1) | Read-only health check: domain, global catalog, core services, DC SRV record, DNS forwarding. |
| [`scripts/03-New-LabUsers.ps1`](scripts/03-New-LabUsers.ps1) | Builds the company from [`data/users.csv`](data/users.csv): OUs, security groups, 20 users, password and lockout policy, and helpdesk delegation. Safe to re-run (existing objects are skipped). |
| [`scripts/04-New-LabSharesAndGPOs.ps1`](scripts/04-New-LabSharesAndGPOs.ps1) | Department and public file shares with NTFS permissions, and three Group Policy objects: drive maps, screen lock, logon banner. |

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
- [ ] Ubuntu client joined to the domain (realmd + SSSD); sign in with domain accounts
- [ ] Helpdesk runbooks: password reset, account unlock, new hire, offboarding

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
