<#
.SYNOPSIS
    Shows why a staff account is locked and unlocks it. See docs\runbooks\account-unlock.md.

.EXAMPLE
    .\Unlock-StaffAccount.ps1 -SamAccountName lpetrov -Ticket HD-1042
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$SamAccountName,
    [string]$Ticket = ''
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HelpdeskTools.psm1') -Force

$user = Get-StaffUser $SamAccountName -Properties LockedOut, BadLogonCount, LastBadPasswordAttempt, AccountLockoutTime, Enabled

[pscustomobject]@{
    User                   = $user.SamAccountName
    Enabled                = $user.Enabled
    LockedOut              = $user.LockedOut
    BadLogonCount          = $user.BadLogonCount
    LastBadPasswordAttempt = $user.LastBadPasswordAttempt
    LockedSince            = $user.AccountLockoutTime
} | Format-List | Out-Host

if (-not $user.Enabled) {
    Write-Warning "$SamAccountName is disabled, not just locked. Disabled accounts are offboarded staff: do not re-enable without HR approval."
    return
}
if (-not $user.LockedOut) {
    Write-Output "$SamAccountName is not locked out. If sign-in still fails, the password is probably wrong: see the password reset runbook."
    return
}

if ($PSCmdlet.ShouldProcess($SamAccountName, 'Unlock account')) {
    Unlock-ADAccount -Identity $user
    Write-HelpdeskLog -Action 'Unlock' -Target $SamAccountName -Ticket $Ticket `
        -Details "Bad attempts: $($user.BadLogonCount); last: $($user.LastBadPasswordAttempt)"
    Write-Output "Unlocked $SamAccountName."
}
