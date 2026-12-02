# Runbook: New hire (onboarding)

**Trigger:** an approved HR ticket with name, department, title and start date. No ticket, no account.

## 1. Create the account

```powershell
.\runbooks\New-StaffMember.ps1 -FirstName Nora -LastName Quist -Department Finance -Title Accountant -Ticket HR-207
```

The script:
- checks the department exists (an OU under Staff);
- picks the username: first initial + last name, adding a number if taken (`nquist`, `nquist2`);
- creates the account in the department OU and adds it to `GG_<Department>`, which gives the department
  folder (`S:`), the Public drive (`P:`) through `GG_AllStaff`, and sign-in on domain workstations;
- sets a random temporary password that must be changed at first sign-in, and logs the action.

## 2. Least privilege

Only the department group is added. Extra access (another department's folder, admin rights) needs its
own approved request; don't copy group memberships from a colleague.

## 3. Day one

Give the temporary password in person on the start date, then have the new hire sign in and choose their
own password while you are there. Confirm `P:` and `S:` appear on a Windows workstation.

## 4. Close

Record the username and the date access was handed over.
