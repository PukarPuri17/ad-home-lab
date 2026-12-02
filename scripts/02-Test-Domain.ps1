<#
.SYNOPSIS
    Health check for the pukarlab.local domain controller. Read-only.

.DESCRIPTION
    Confirms the domain exists, DC01 is a global catalog, the core services run,
    clients can find the DC through DNS (the _ldap SRV record), and DC01 can still
    resolve internet names (DNS forwarding). Exits with code 1 if any check fails.
#>
[CmdletBinding()]
param([string]$DomainName = 'pukarlab.local')

$failed = 0
function Test-Check([string]$Name, [scriptblock]$Check) {
    try { $ok = [bool](& $Check) } catch { $ok = $false }
    $status = if ($ok) { 'PASS' } else { 'FAIL' }
    Write-Output ('{0}  {1}' -f $status, $Name)
    if (-not $ok) { $script:failed++ }
}

Test-Check "Domain $DomainName exists" { (Get-ADDomain).DNSRoot -eq $DomainName }
Test-Check 'This server is a global catalog' { (Get-ADDomainController).IsGlobalCatalog }
foreach ($svc in 'NTDS', 'DNS', 'Netlogon', 'Kdc') {
    Test-Check "Service $svc is running" { (Get-Service $svc).Status -eq 'Running' }
}
Test-Check 'DC SRV record resolves' {
    Resolve-DnsName -Type SRV "_ldap._tcp.dc._msdcs.$DomainName" -ErrorAction Stop
}
Test-Check 'Internet names resolve (DNS forwarding)' {
    Resolve-DnsName microsoft.com -Type A -ErrorAction Stop
}

if ($failed) { Write-Output "$failed check(s) failed."; exit 1 }
Write-Output 'All checks passed.'
