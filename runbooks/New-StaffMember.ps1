<#
.SYNOPSIS
    Onboards a new hire: account in the department OU, department group, temporary password
    that must be changed at first sign-in. See docs\runbooks\new-hire.md.

.EXAMPLE
    .\New-StaffMember.ps1 -FirstName Nora -LastName Quist -Department Finance -Title Accountant -Ticket HR-207
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$FirstName,
    [Parameter(Mandatory)][string]$LastName,
    [Parameter(Mandatory)][string]$Department,
    [Parameter(Mandatory)][string]$Title,
    [string]$Ticket = '',
    [switch]$PassThru
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'HelpdeskTools.psm1') -Force

$domain = Get-ADDomain
$ouDN   = "OU=$Department,$(Get-StaffOU)"
if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ouDN'")) {
    throw "No department OU '$Department'. Valid: $((Get-ADOrganizationalUnit -SearchBase (Get-StaffOU) -SearchScope OneLevel -Filter *).Name -join ', ')"
}

# Username = first initial + last name; add a number if it is taken (jsmith, jsmith2, ...).
$base = ($FirstName.Substring(0, 1) + $LastName).ToLower() -replace '[^a-z0-9]', ''
$sam = $base; $n = 1
while (Get-ADUser -Filter "SamAccountName -eq '$sam'") { $n++; $sam = "$base$n" }

if ($PSCmdlet.ShouldProcess("$FirstName $LastName ($sam)", "Create account in $Department")) {
    $temp = New-RandomPassword
    New-ADUser -Name "$FirstName $LastName" -GivenName $FirstName -Surname $LastName `
        -DisplayName "$FirstName $LastName" -SamAccountName $sam -UserPrincipalName "$sam@$($domain.DNSRoot)" `
        -Department $Department -Title $Title -Company 'PukarLab' -Path $ouDN `
        -AccountPassword (ConvertTo-SecureString $temp -AsPlainText -Force) `
        -ChangePasswordAtLogon $true -Enabled $true
    Add-ADGroupMember "GG_$Department" -Members $sam
    Write-HelpdeskLog -Action 'NewHire' -Target $sam -Ticket $Ticket -Details "$Department, $Title"

    if ($PassThru) { return [pscustomobject]@{ SamAccountName = $sam; TemporaryPassword = $temp } }
    Write-Output "Created $sam ($Department, $Title). Give the new hire this temporary password in person:"
    Write-Output "    $temp"
}
