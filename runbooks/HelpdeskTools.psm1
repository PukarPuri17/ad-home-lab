# Shared helpers for the helpdesk runbook scripts.

Import-Module ActiveDirectory

$script:LogPath = 'C:\LabSetup\helpdesk-log.csv'

function Get-StaffOU {
    "OU=Staff,OU=PukarLab,$((Get-ADDomain).DistinguishedName)"
}

function Get-StaffUser {
    <#
    .SYNOPSIS
        Looks up a user and refuses anyone outside the Staff OU. The helpdesk is only
        delegated rights inside Staff, so admin and service accounts are out of scope.
    #>
    param([Parameter(Mandatory)][string]$SamAccountName,
          [string[]]$Properties = 'SamAccountName')
    $user = Get-ADUser -Filter "SamAccountName -eq '$SamAccountName'" -Properties $Properties
    if (-not $user) { throw "No user named '$SamAccountName'." }
    if ($user.DistinguishedName -notlike "*,$(Get-StaffOU)") {
        throw "'$SamAccountName' is not in the Staff OU. Escalate to a domain administrator."
    }
    $user
}

function New-RandomPassword {
    <# Random password that always meets complexity: upper, lower, digit, symbol. #>
    param([int]$Length = 16)
    $sets = 'ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!@#$%*-_=+?'
    $all  = -join $sets
    $rng  = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $next = { param([int]$Max) $b = [byte[]]::new(4); $rng.GetBytes($b); [BitConverter]::ToUInt32($b, 0) % $Max }
    $chars = [System.Collections.Generic.List[char]]::new()
    foreach ($s in $sets) { $chars.Add($s[(& $next $s.Length)]) }
    while ($chars.Count -lt $Length) { $chars.Add($all[(& $next $all.Length)]) }
    # Shuffle (Fisher-Yates) so the guaranteed characters are not always first.
    for ($i = $chars.Count - 1; $i -gt 0; $i--) {
        $j = & $next ($i + 1); $tmp = $chars[$i]; $chars[$i] = $chars[$j]; $chars[$j] = $tmp
    }
    -join $chars
}

function Write-HelpdeskLog {
    <# Audit trail of who did what to which account. Never contains passwords. #>
    param([Parameter(Mandatory)][string]$Action,
          [Parameter(Mandatory)][string]$Target,
          [string]$Ticket = '',
          [string]$Details = '')
    $dir = Split-Path $script:LogPath
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory $dir | Out-Null }
    [pscustomobject]@{
        Time    = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        By      = "$env:USERDOMAIN\$env:USERNAME"
        Action  = $Action
        Target  = $Target
        Ticket  = $Ticket
        Details = $Details
    } | Export-Csv $script:LogPath -NoTypeInformation -Append
}

Export-ModuleMember -Function Get-StaffOU, Get-StaffUser, New-RandomPassword, Write-HelpdeskLog
