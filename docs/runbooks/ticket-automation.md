# Runbook: Tickets that run themselves

**Help desk:** `https://helpdesk.pukarlab.local` (staff open requests; agents sign in at `/scp`).

## For the technician

| Request | What you check before approving |
|---|---|
| Password reset | Call the user back on a known number ([password-reset.md](password-reset.md), step 1) |
| Account unlock | Ask what they were doing when it locked; several unlocks in a week is a warning sign |
| New hire | HR sent it, and the start date, department and title are right |

1. Open the ticket and do the check above. Note how you verified the person.
2. Change the status to **Approved**. Within a minute the ticket shows **Running**, then **Resolved**.
3. For a reset or a new hire, the ticket names a file in `\\dc01\Handoff$`. Read the temporary password
   to the user, then delete the file. It is removed after an hour anyway.

If the ticket comes back as **Open** with the note "Automation: failed", the note says why. IT accounts,
disabled accounts and unknown usernames always come back: handle those by hand.

A ticket that stays on **Running** for more than five minutes means the worker stopped halfway. It will
not run again by itself. Check `C:\LabSetup\helpdesk-log.csv` to see whether the change was made, then
finish or repeat it by hand.

## How it works

```
 staff                    ubuntu01                              DC01
 web form  ─────────►  osTicket (Docker)  ◄── every minute ──  Ticket Worker (svc-tickets$)
                       agent approves      ─── approved ────►   checks every field
                       note + Resolved     ◄── result ───────   runs the runbook script in AD
```

- **The domain controller asks for work; nothing can push work to it.** If the help desk server were
  taken over, the attacker could approve tickets, but could only do what the worker allows: reset or
  unlock ordinary staff and create accounts in four departments.
- **No stored password.** `svc-tickets$` is a group managed service account: Windows creates and changes
  its password. It has rights on the Finance, HR, Marketing and Sales OUs only.
- **Each ticket runs at most once.** Claiming a ticket is a single database update, so it cannot be
  picked up twice.
- **Approval covers what was approved.** If the ticket is edited after approval, it goes back to Open.
- **Temporary passwords stay out of the ticket and the log.**
