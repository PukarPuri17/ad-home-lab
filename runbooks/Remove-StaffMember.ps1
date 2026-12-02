<#
.SYNOPSIS
    Offboards a leaver: disables the account, scrambles the password, removes group
    memberships (recorded first), and moves it to Disabled Users. See docs\runbooks\offboarding.md.

.DESCRIPTION
    Nothing is deleted. The account stays disabled so files and audit history keep their owner,
    and HR or IT can review it later. Deleting is a separate, later decision.

.EXAMPLE
    .\Remove-StaffMember.ps1 -SamAccountName rcastellano -Ticket HR-311
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$SamAccountName,
    [string]$Ticket = ''
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HelpdeskTools.psm1') -Force

$user   = Get-StaffUser $SamAccountName -Properties MemberOf, Description
$domain = Get-ADDomain
$disabledOU = "OU=Disabled Users,OU=PukarLab,$($domain.DistinguishedName)"

if ($PSCmdlet.ShouldProcess($SamAccountName, 'Disable, remove groups, move to Disabled Users')) {
    # 1. Stop access first.
    Disable-ADAccount -Identity $user
    Set-ADAccountPassword -Identity $user -Reset -NewPassword (ConvertTo-SecureString (New-RandomPassword 24) -AsPlainText -Force)

    # 2. Record, then remove, group memberships (Domain Users is the primary group and stays).
    $groups = $user.MemberOf | ForEach-Object { (Get-ADGroup $_).Name }
    foreach ($g in $user.MemberOf) { Remove-ADGroupMember -Identity $g -Members $user -Confirm:$false }

    # 3. Label and park the account.
    $note = "Offboarded $(Get-Date -Format yyyy-MM-dd) by $env:USERNAME; ticket $Ticket; groups: $($groups -join ', ')"
    Set-ADUser -Identity $user -Description $note
    Move-ADObject -Identity $user.DistinguishedName -TargetPath $disabledOU

    Write-HelpdeskLog -Action 'Offboard' -Target $SamAccountName -Ticket $Ticket -Details "Removed from: $($groups -join ', ')"
    Write-Output "Offboarded $SamAccountName. Disabled, removed from $($groups.Count) group(s), moved to Disabled Users."
}
