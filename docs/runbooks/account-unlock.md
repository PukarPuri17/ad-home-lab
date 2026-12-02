# Runbook: Account locked out

**Ticket examples:** "It says my account is locked", "I can't sign in after changing my password".
**Policy:** 5 wrong passwords within 15 minutes locks the account for 15 minutes (it unlocks itself after that).

## 1. Look before unlocking

```powershell
.\runbooks\Unlock-StaffAccount.ps1 -SamAccountName lpetrov -Ticket HD-1042
```

The script first prints `LockedOut`, `BadLogonCount`, `LastBadPasswordAttempt` and the lock time, then:
- does nothing if the account is not locked (the user probably has the wrong password: use the reset runbook);
- refuses disabled accounts (those are offboarded staff, not lockouts);
- otherwise unlocks and logs the action.

## 2. Find the cause, or it will lock again

Most repeat lockouts come from an **old password saved somewhere** after a password change:
- phone or tablet mail app, Wi-Fi profile, mapped drive with stored credentials, a disconnected remote session;
- on DC01, Event Viewer → Security log → **event 4740** (account locked out) names the computer the bad
  attempts came from.

Ask the user to update or remove the saved password on that device.

## 3. Be suspicious when

- Bad attempts arrive while the user says they were not signing in, or from a computer they don't use.
- Many accounts lock at the same time (password-guessing attack): escalate to security, don't just unlock.

## 4. Close

Note the cause (for example "old password on phone mail app") so repeat tickets can be spotted.
