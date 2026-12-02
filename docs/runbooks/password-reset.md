# Runbook: Password reset

**Ticket examples:** "I forgot my password", "my password expired while I was on leave".
**Who can do it:** `GG_Helpdesk` (delegated on the Staff OU). Admin accounts: escalate.

## 1. Verify identity first

A password reset hands over an account, so this step is the security control. Before resetting:

- Call the user back on the phone number already in the directory or HR system, not one they give you.
- Or confirm in person with a photo ID.
- Never reset because of an email or chat message alone, and never reset for a manager "on behalf of"
  someone else without the user present.

If identity cannot be verified, stop and note it in the ticket.

## 2. Reset

```powershell
.\runbooks\Reset-StaffPassword.ps1 -SamAccountName candersen -Ticket HD-1043
```

The script:
- refuses anyone outside the Staff OU and any disabled (offboarded) account;
- sets a random 16-character temporary password, unlocks the account, and requires a change at next sign-in;
- writes who/what/when/ticket to `C:\LabSetup\helpdesk-log.csv` (never the password).

GUI equivalent: Active Directory Users and Computers → find the user → right-click **Reset Password** →
tick **User must change password at next logon** and **Unlock the user's account**.

## 3. Hand over

Read the temporary password to the user once, on the verified call. Do not email it, paste it in chat,
or write it in the ticket.

## 4. Confirm and close

- The user signs in and is prompted to choose a new password (12+ characters, complex).
- Close the ticket with: verification method used, time of reset.

## Escalate when

- The account is outside Staff, is an admin account, or is disabled.
- The same user has had several resets recently (possible account takeover attempt).
