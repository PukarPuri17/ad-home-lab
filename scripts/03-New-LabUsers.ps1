<#
.SYNOPSIS
    Builds the fictional company in pukarlab.local: OUs, groups, users, password policy,
    and helpdesk delegation. Safe to run again: anything that already exists is skipped.

.DESCRIPTION
    OU layout (under the domain root):
        PukarLab
        ├── Staff
        │   ├── IT, HR, Finance, Sales, Marketing   (one OU per department)
        ├── Groups                                  (security groups)
        ├── Workstations                            (domain-joined client computers)
        └── Disabled Users                          (offboarded accounts are moved here)

    Users come from data\users.csv (FirstName, LastName, Department, Title).
    Username = first initial + last name, lower case (Maya Lindqvist -> mlindqvist).

    Each new user gets a random starting password and must change it at first sign-in.
    Starting passwords are written only to C:\LabSetup\initial-passwords.csv on this
    server (readable by Administrators only), never to git.

.PARAMETER CsvPath
    Path to the users CSV. Defaults to ..\data\users.csv next to this script.
#>
[CmdletBinding()]
param(
    [string]$CsvPath,
    [string]$PasswordFile = 'C:\LabSetup\initial-passwords.csv'
)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is empty inside param() defaults on Windows PowerShell 5.1, so resolve it here.
if (-not $CsvPath) { $CsvPath = Join-Path $PSScriptRoot '..\data\users.csv' }
Import-Module ActiveDirectory

$domain   = Get-ADDomain
$domainDN = $domain.DistinguishedName
$netbios  = $domain.NetBIOSName
$rootDN   = "OU=PukarLab,$domainDN"
$staffDN  = "OU=Staff,$rootDN"
$groupsDN = "OU=Groups,$rootDN"

function New-LabOU([string]$Name, [string]$Path) {
    $dn = "OU=$Name,$Path"
    if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$dn'")) {
        New-ADOrganizationalUnit -Name $Name -Path $Path -ProtectedFromAccidentalDeletion $true
        Write-Output "Created OU  $dn"
    }
}

function New-LabGroup([string]$Name, [string]$Description) {
    if (-not (Get-ADGroup -Filter "SamAccountName -eq '$Name'")) {
        New-ADGroup -Name $Name -SamAccountName $Name -GroupScope Global -GroupCategory Security `
            -Path $groupsDN -Description $Description
        Write-Output "Created group  $Name"
    }
}

# Random password that always meets the complexity rules: upper, lower, digit, symbol.
function New-RandomPassword([int]$Length = 16) {
    $sets = 'ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!@#$%*-_=+?'
    $all  = -join $sets
    $rng  = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $pick = {
        param([string]$From)
        $b = [byte[]]::new(4); $rng.GetBytes($b)
        $From[[BitConverter]::ToUInt32($b, 0) % $From.Length]
    }
    $chars = [System.Collections.Generic.List[char]]::new()
    foreach ($s in $sets) { $chars.Add((& $pick $s)) }
    while ($chars.Count -lt $Length) { $chars.Add((& $pick $all)) }
    -join ($chars | Sort-Object { $b = [byte[]]::new(4); $rng.GetBytes($b); [BitConverter]::ToUInt32($b, 0) })
}

# --- 1. Organizational units -------------------------------------------------------------
New-LabOU 'PukarLab' $domainDN
foreach ($ou in 'Staff', 'Groups', 'Workstations', 'Disabled Users') { New-LabOU $ou $rootDN }

$users = Import-Csv $CsvPath
$departments = $users.Department | Sort-Object -Unique
foreach ($dept in $departments) { New-LabOU $dept $staffDN }

# --- 2. Security groups ------------------------------------------------------------------
foreach ($dept in $departments) { New-LabGroup "GG_$dept" "All staff in the $dept department" }
New-LabGroup 'GG_AllStaff' 'Every employee (contains the department groups)'
New-LabGroup 'GG_Helpdesk' 'Helpdesk technicians: may reset passwords and unlock accounts in Staff'

foreach ($dept in $departments) {
    if (-not (Get-ADGroupMember 'GG_AllStaff' | Where-Object SamAccountName -eq "GG_$dept")) {
        Add-ADGroupMember 'GG_AllStaff' -Members "GG_$dept"
    }
}

# --- 3. Users ----------------------------------------------------------------------------
$newPasswords = @()
foreach ($u in $users) {
    $sam = ($u.FirstName.Substring(0, 1) + $u.LastName).ToLower()
    if (Get-ADUser -Filter "SamAccountName -eq '$sam'") { continue }

    $password = New-RandomPassword
    New-ADUser -Name "$($u.FirstName) $($u.LastName)" `
        -GivenName $u.FirstName -Surname $u.LastName -DisplayName "$($u.FirstName) $($u.LastName)" `
        -SamAccountName $sam -UserPrincipalName "$sam@$($domain.DNSRoot)" `
        -Department $u.Department -Title $u.Title -Company 'PukarLab' `
        -Path "OU=$($u.Department),$staffDN" `
        -AccountPassword (ConvertTo-SecureString $password -AsPlainText -Force) `
        -ChangePasswordAtLogon $true -Enabled $true

    Add-ADGroupMember "GG_$($u.Department)" -Members $sam
    if ($u.Title -eq 'Helpdesk Technician') { Add-ADGroupMember 'GG_Helpdesk' -Members $sam }

    $newPasswords += [pscustomobject]@{ SamAccountName = $sam; InitialPassword = $password }
    Write-Output "Created user  $sam  ($($u.Department), $($u.Title))"
}

# Starting passwords: this server only, Administrators only.
if ($newPasswords) {
    $dir = Split-Path $PasswordFile
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory $dir | Out-Null
        icacls $dir /inheritance:r /grant:r 'Administrators:(OI)(CI)F' 'SYSTEM:(OI)(CI)F' | Out-Null
    }
    $newPasswords | Export-Csv $PasswordFile -NoTypeInformation -Append
    Write-Output "Starting passwords for $($newPasswords.Count) new user(s) saved to $PasswordFile"
}

# --- 4. Password and lockout policy (Default Domain Policy) ------------------------------
Set-ADDefaultDomainPasswordPolicy -Identity $domain.DNSRoot `
    -MinPasswordLength 12 -ComplexityEnabled $true -PasswordHistoryCount 12 `
    -MaxPasswordAge (New-TimeSpan -Days 90) -MinPasswordAge (New-TimeSpan -Days 1) `
    -LockoutThreshold 5 -LockoutDuration (New-TimeSpan -Minutes 15) `
    -LockoutObservationWindow (New-TimeSpan -Minutes 15)
Write-Output 'Password policy: 12+ characters, complex, 90-day expiry, lockout after 5 bad tries for 15 minutes'

# --- 5. Helpdesk delegation: reset passwords and unlock accounts in Staff only -----------
# Least privilege: the helpdesk is NOT made a domain admin.
$helpdesk = "$netbios\GG_Helpdesk"
dsacls $staffDN /I:S /G "${helpdesk}:CA;Reset Password;user" | Out-Null
dsacls $staffDN /I:S /G "${helpdesk}:RPWP;pwdLastSet;user" | Out-Null
dsacls $staffDN /I:S /G "${helpdesk}:RPWP;lockoutTime;user" | Out-Null
Write-Output "Delegated password reset and unlock on $staffDN to $helpdesk"

Write-Output 'Done.'
