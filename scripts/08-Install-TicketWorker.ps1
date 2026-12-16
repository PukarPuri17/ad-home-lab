<#
.SYNOPSIS
    Connects DC01 to the help desk: service account, delegated rights, hand-off share and scheduled task.
    Run as a domain administrator on DC01 after 07-install-helpdesk.sh. Safe to run again.

.DESCRIPTION
    svc-tickets$ is a group managed service account: Windows creates and rotates its password, so
    there is none to store. It can only reset, unlock, enable and create users in the Finance, HR,
    Marketing and Sales OUs, and add people to those four department groups. It has no rights on IT
    accounts or administrators.

.PARAMETER CertPath
    helpdesk.crt copied from ubuntu01. DC01 trusts this one certificate.
.PARAMETER KeyPath
    The worker-key file from ubuntu01.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$CertPath, [Parameter(Mandatory)][string]$KeyPath)
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory, GroupPolicy
$domain  = Get-ADDomain
$netbios = $domain.NetBIOSName
$svc     = "$netbios\svc-tickets$"
$staff   = "OU=Staff,OU=PukarLab,$($domain.DistinguishedName)"
$app     = 'C:\Program Files\TicketWorker'
$data    = 'C:\ProgramData\TicketWorker'
$depts   = 'Finance', 'HR', 'Marketing', 'Sales'

function Invoke-Native([string]$Exe) {
    $out = & $Exe @args 2>&1
    if ($LASTEXITCODE) { throw "$Exe $args failed: $($out | Select-Object -Last 3)" }
}

# 1. Service account
if (-not (Get-KdsRootKey)) { [void](Add-KdsRootKey -EffectiveTime (Get-Date).AddHours(-10)) }   # lab only: production waits 10 hours
if (-not (Get-ADServiceAccount -Filter "Name -eq 'svc-tickets'")) {
    New-ADServiceAccount svc-tickets -DNSHostName "svc-tickets.$($domain.DNSRoot)" -Description 'Runs approved help desk tickets' `
        -PrincipalsAllowedToRetrieveManagedPassword 'Domain Controllers' -KerberosEncryptionType AES128, AES256
}
Install-ADServiceAccount svc-tickets
if (-not (Test-ADServiceAccount svc-tickets)) { throw 'svc-tickets$ cannot be used on this computer.' }

# 2. Only the rights it needs, only where it needs them
foreach ($d in $depts) {
    Invoke-Native dsacls "OU=$d,$staff" /I:S /G "${svc}:CA;Reset Password;user" "${svc}:RPWP;pwdLastSet;user" `
        "${svc}:RPWP;lockoutTime;user" "${svc}:RPWP;userAccountControl;user"
    Invoke-Native dsacls "OU=$d,$staff" /G "${svc}:CC;user"
    Invoke-Native dsacls (Get-ADGroup "GG_$d").DistinguishedName /G "${svc}:RPWP;member"
}

# 3. Files: code that only administrators can change, and a key that only the service can read
[void](New-Item -ItemType Directory -Force $app, $data, 'C:\Handoff', 'C:\LabSetup')
Copy-Item (Join-Path $PSScriptRoot '..\runbooks\*') $app -Force
Invoke-Native icacls $data /inheritance:r /grant:r 'Administrators:(OI)(CI)F' 'SYSTEM:(OI)(CI)F' "${svc}:(OI)(CI)RX"
@{ Url = 'https://helpdesk.pukarlab.local/api/automation.php'; ApiKey = (Get-Content $KeyPath -Raw).Trim() } |
    ConvertTo-Json | Set-Content "$data\config.json" -Encoding ASCII
$log = 'C:\LabSetup\helpdesk-log.csv'
if (-not (Test-Path $log)) { Set-Content $log '"Time","By","Action","Target","Ticket","Details"' }
Invoke-Native icacls $log /grant "${svc}:M"

# 4. Hand-off share for temporary passwords: helpdesk can read and delete, nobody else
Invoke-Native icacls 'C:\Handoff' /inheritance:r /grant:r 'Administrators:(OI)(CI)F' 'SYSTEM:(OI)(CI)F' `
    "${svc}:(OI)(CI)M" "$netbios\GG_Helpdesk:(OI)(CI)(RX,D)"
if (-not (Get-SmbShare 'Handoff$' -ErrorAction SilentlyContinue)) {
    [void](New-SmbShare 'Handoff$' -Path 'C:\Handoff' -ChangeAccess "$netbios\GG_Helpdesk" -EncryptData $true)
}

# 5. Name and certificate for the help desk
if (-not (Get-DnsServerResourceRecord -ZoneName $domain.DNSRoot -Name helpdesk -ErrorAction SilentlyContinue)) {
    Add-DnsServerResourceRecordA -ZoneName $domain.DNSRoot -Name helpdesk -IPv4Address 10.0.2.100
}
[void](Import-Certificate $CertPath -CertStoreLocation Cert:\LocalMachine\Root)

# 6. "Log on as a batch job" for the service account. On a domain controller this comes from Group
#    Policy, and the setting replaces the local list, so the existing accounts are kept.
$gpo = 'Domain Controllers - Ticket Worker'
if (-not (Get-GPO $gpo -ErrorAction SilentlyContinue)) {
    $cfg = Join-Path $env:TEMP 'rights.inf'
    Invoke-Native secedit /export /cfg $cfg /areas USER_RIGHTS
    $now = ((Get-Content $cfg) -match '^SeBatchLogonRight') -replace '^.*=\s*', ''
    Remove-Item $cfg
    $sid  = (Get-ADServiceAccount svc-tickets).SID.Value
    $g    = New-GPO $gpo -Comment 'Lets svc-tickets$ run the ticket worker scheduled task'
    $path = "\\$($domain.DNSRoot)\SYSVOL\$($domain.DNSRoot)\Policies\{$($g.Id)}"
    [void](New-Item -ItemType Directory -Force "$path\Machine\Microsoft\Windows NT\SecEdit")
    Set-Content "$path\Machine\Microsoft\Windows NT\SecEdit\GptTmpl.inf" -Encoding Unicode @"
[Unicode]
Unicode=yes
[Version]
signature="`$CHICAGO`$"
Revision=1
[Privilege Rights]
SeBatchLogonRight = $(@($now -split ',' | Where-Object { $_ }) + "*$sid" -join ',')
"@
    Set-Content "$path\GPT.INI" "[General]`r`nVersion=1"
    Set-ADObject "CN={$($g.Id)},CN=Policies,CN=System,$($domain.DistinguishedName)" -Replace @{
        versionNumber = 1
        gPCMachineExtensionNames = '[{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]'
    }
    [void](New-GPLink -Name $gpo -Target $domain.DomainControllersContainer -Order 1)
}
Invoke-Native gpupdate /target:computer /force

# 7. Every minute
$action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$app\Invoke-TicketQueue.ps1`""
$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)
$who     = New-ScheduledTaskPrincipal -UserId $svc -LogonType Password
$set     = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -StartWhenAvailable
[void](Register-ScheduledTask 'Ticket Worker' -Action $action -Trigger $trigger -Principal $who -Settings $set -Force)
Write-Output 'Ticket worker installed. It checks for approved tickets every minute.'
