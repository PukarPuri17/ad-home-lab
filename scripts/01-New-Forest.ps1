<#
.SYNOPSIS
    Promotes DC01 to the first domain controller of a new forest, pukarlab.local.

.DESCRIPTION
    Run on DC01 as the local Administrator, after:
      - the computer is renamed to DC01,
      - it has a static IPv4 address (10.0.2.10/24 on the VirtualBox NAT network),
      - the AD-Domain-Services role is installed:
            Install-WindowsFeature AD-Domain-Services -IncludeManagementTools

    Installs DNS on the same server, because Active Directory depends on DNS to
    let clients find domain controllers (SRV records). The server restarts itself.

    The Directory Services Restore Mode (DSRM) password is prompted for, never
    stored in this script or in git.
#>
[CmdletBinding()]
param(
    [string]$DomainName = 'pukarlab.local',
    [string]$NetbiosName = 'PUKARLAB'
)

$ErrorActionPreference = 'Stop'

if ((Get-WindowsFeature AD-Domain-Services).InstallState -ne 'Installed') {
    Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null
}

# Prompts for the DSRM password (a secure string; it is never echoed).
Install-ADDSForest `
    -DomainName $DomainName `
    -DomainNetbiosName $NetbiosName `
    -InstallDns `
    -Force
