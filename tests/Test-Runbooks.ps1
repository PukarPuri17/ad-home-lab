<#
.SYNOPSIS
    End-to-end test of the helpdesk runbooks against the live lab domain. Run on DC01.

.DESCRIPTION
    Creates a throwaway user, then walks it through a whole employee lifecycle:
      new hire -> locked out by bad passwords -> unlock -> password reset -> offboarding
    checking Active Directory after each step. Also checks the scope guard refuses an admin
    account. The throwaway user is deleted at the end. Exits 1 if any check fails.
#>
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory
Add-Type -AssemblyName System.DirectoryServices.AccountManagement
$rb = Join-Path $PSScriptRoot '..\runbooks'
$failed = 0

function Check([string]$Name, [bool]$Ok) {
    Write-Output ('{0}  {1}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name)
    if (-not $Ok) { $script:failed++ }
}
function Get-U($sam) {
    Get-ADUser $sam -Properties LockedOut, Enabled, MemberOf, pwdLastSet, Description, DistinguishedName
}

$sam = $null
try {
    # 1. New hire
    $new = & "$rb\New-StaffMember.ps1" -FirstName Test -LastName Runbook -Department Sales `
        -Title 'Test Account' -Ticket TEST -PassThru
    $sam = $new.SamAccountName
    $u = Get-U $sam
    Check 'New hire: account created in Sales OU' ($u.DistinguishedName -like '*,OU=Sales,OU=Staff,*')
    Check 'New hire: member of GG_Sales' ([bool]($u.MemberOf -match 'CN=GG_Sales,'))
    Check 'New hire: must change password at first sign-in' ($u.pwdLastSet -eq 0)

    # 2. Lock it out the way a user does: too many wrong passwords (policy: 5).
    $ctx = [System.DirectoryServices.AccountManagement.PrincipalContext]::new('Domain', (Get-ADDomain).DNSRoot)
    1..6 | ForEach-Object { [void]$ctx.ValidateCredentials($sam, "Wrong-Password-$_!") }
    Check 'Lockout: 6 wrong passwords lock the account' ((Get-U $sam).LockedOut)

    # 3. Unlock
    & "$rb\Unlock-StaffAccount.ps1" -SamAccountName $sam -Ticket TEST | Out-Null
    Check 'Unlock: account no longer locked' (-not (Get-U $sam).LockedOut)

    # 4. Password reset
    $reset = & "$rb\Reset-StaffPassword.ps1" -SamAccountName $sam -Ticket TEST -PassThru
    Check 'Reset: change required at next sign-in' ((Get-U $sam).pwdLastSet -eq 0)
    Check 'Reset: temporary password is 16 characters' ($reset.TemporaryPassword.Length -eq 16)

    # 5. Scope guard: the helpdesk tools refuse accounts outside Staff.
    $refused = $false
    try { & "$rb\Reset-StaffPassword.ps1" -SamAccountName Administrator -WhatIf | Out-Null } catch { $refused = $true }
    Check 'Scope guard: refuses the domain Administrator' $refused

    # 6. Offboarding
    & "$rb\Remove-StaffMember.ps1" -SamAccountName $sam -Ticket TEST | Out-Null
    $u = Get-U $sam
    Check 'Offboard: account disabled' (-not $u.Enabled)
    Check 'Offboard: moved to Disabled Users' ($u.DistinguishedName -like '*,OU=Disabled Users,OU=PukarLab,*')
    Check 'Offboard: no group memberships left' (@($u.MemberOf).Count -eq 0)
    Check 'Offboard: old groups recorded in Description' ($u.Description -like '*GG_Sales*')

    # 7. Audit log has every step, and no passwords.
    $log = Import-Csv 'C:\LabSetup\helpdesk-log.csv' | Where-Object Target -eq $sam
    Check 'Audit log: NewHire, Unlock, PasswordReset, Offboard recorded' (
        (@('NewHire', 'Unlock', 'PasswordReset', 'Offboard') | Where-Object { $_ -notin $log.Action }).Count -eq 0)
    Check 'Audit log: temporary password never written' (
        -not (Select-String -Path 'C:\LabSetup\helpdesk-log.csv' -SimpleMatch $reset.TemporaryPassword -Quiet))
}
finally {
    if ($sam) { Get-ADUser -Filter "SamAccountName -eq '$sam'" | Remove-ADUser -Confirm:$false }
}

if ($failed) { Write-Output "$failed check(s) failed."; exit 1 }
Write-Output 'All runbook checks passed.'
