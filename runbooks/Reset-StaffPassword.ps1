<#
.SYNOPSIS
    Resets a staff member's password to a random temporary one, unlocks the account, and
    forces a change at next sign-in. See docs\runbooks\password-reset.md.

.DESCRIPTION
    Verify the caller's identity BEFORE running this (see the runbook). The temporary
    password is shown once on screen to read to the user; it is never logged or saved.

.EXAMPLE
    .\Reset-StaffPassword.ps1 -SamAccountName candersen -Ticket HD-1043
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$SamAccountName,
    [string]$Ticket = '',
    [switch]$PassThru   # return the temporary password as an object (used by the test script)
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HelpdeskTools.psm1') -Force

$user = Get-StaffUser $SamAccountName -Properties Enabled
if (-not $user.Enabled) {
    throw "$SamAccountName is disabled (offboarded). Do not reset without HR approval."
}

if ($PSCmdlet.ShouldProcess($SamAccountName, 'Reset password and require change at next sign-in')) {
    $temp = New-RandomPassword
    Set-ADAccountPassword -Identity $user -Reset -NewPassword (ConvertTo-SecureString $temp -AsPlainText -Force)
    Set-ADUser -Identity $user -ChangePasswordAtLogon $true
    Unlock-ADAccount -Identity $user
    Write-HelpdeskLog -Action 'PasswordReset' -Target $SamAccountName -Ticket $Ticket `
        -Details 'Temporary password issued; change required at next sign-in'

    if ($PassThru) { return [pscustomobject]@{ SamAccountName = $SamAccountName; TemporaryPassword = $temp } }
    Write-Output "Password reset for $SamAccountName. Read this to the user once; they must change it at sign-in:"
    Write-Output "    $temp"
}
