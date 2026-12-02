# Runbook: Leaver (offboarding)

**Trigger:** an HR ticket with the leaving date. For a dismissal, HR will ask for it to happen during the
exit meeting, so be ready before it starts.

## 1. Disable, don't delete

```powershell
.\runbooks\Remove-StaffMember.ps1 -SamAccountName rcastellano -Ticket HR-311
```

In this order, the script:
1. **disables** the account and sets a random 24-character password, so access stops immediately;
2. **records** the group memberships in the account's Description, then **removes** them;
3. **moves** the account to `PukarLab\Disabled Users` and logs the action.

Nothing is deleted: the account keeps owning its files and audit history, and access can be restored
exactly (the old groups are in the Description) if HR reverses the decision.

## 2. Things the script cannot do

- Sessions that are already open keep working until they end; ask IT to sign the user out of shared
  computers, and revoke remote access (VPN) if any.
- Collect the laptop, badge and any tokens.
- Hand the user's department files to their manager if HR asks.

## 3. Later

After the retention period agreed with HR (for example 90 days), a domain administrator deletes the account
as a separate, approved change.
