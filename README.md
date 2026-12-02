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

## Progress

- [x] DC01: Windows Server 2022 installed, renamed, static IP
- [x] Domain `pukarlab.local` created; DNS working (all health checks pass)
- [ ] Organizational units, users and security groups from a CSV
- [ ] Password and lockout policy; Group Policy (mapped shared drive, desktop settings)
- [ ] Ubuntu client joined to the domain (realmd + SSSD); sign in with domain accounts
- [ ] Helpdesk runbooks: password reset, account unlock, new hire, offboarding

## Notes

- **Why DNS on the domain controller:** clients find domain controllers through DNS SRV records
  (`_ldap._tcp.dc._msdcs.pukarlab.local`), so the domain cannot work without it.
- **Why `.local`:** the lab never faces the internet, so a private name avoids clashing with a real
  public domain.
- The two warnings shown while creating the forest are expected in a lab: there is no parent DNS
  zone to delegate from, and Windows Server 2022 blocks old NT 4.0-era cryptography by default.

## Author

**Pukar Puri**: [GitHub](https://github.com/PukarPuri17) · [LinkedIn](https://www.linkedin.com/in/pukar-puri-pp2003) · [Portfolio](https://pukarpuri17.github.io)
