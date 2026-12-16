<#
.SYNOPSIS
    Runs approved help desk tickets: password resets, unlocks and new hires.

.DESCRIPTION
    A scheduled task on DC01 runs this every minute as the service account svc-tickets$.
    It asks osTicket for approved tickets, claims each one, runs the matching runbook script
    and writes the result back to the ticket.

    - Nothing runs unless an agent set the ticket to "Approved".
    - Ticket text is untrusted: every field must match a strict pattern before it is used.
    - Temporary passwords never go into the ticket. They are saved to \\dc01\Handoff$, which only
      GG_Helpdesk can open, and are deleted after an hour.
    - IT accounts are refused here, and svc-tickets$ has no rights on them in Active Directory either.
#>
$ErrorActionPreference = 'Stop'
$config = Get-Content 'C:\ProgramData\TicketWorker\config.json' -Raw | ConvertFrom-Json
$handoff = 'C:\Handoff'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
Import-Module (Join-Path $PSScriptRoot 'HelpdeskTools.psm1') -Force

function Invoke-Queue($Body) {
    $call = @{ Uri = $config.Url; Headers = @{ 'X-API-Key' = $config.ApiKey }; UseBasicParsing = $true; TimeoutSec = 20 }
    if ($Body) {
        $call.Method = 'Post'; $call.ContentType = 'application/json'
        $call.Body = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json))
    }
    Invoke-RestMethod @call
}

function Assert-Field([string]$Value, [string]$Pattern, [string]$Name) {
    if ($Value -cnotmatch $Pattern) { throw "The $Name on this ticket is not valid." }
    $Value
}

function Get-RequestedUser($Fields) {
    $sam  = Assert-Field $Fields.ad_username.ToLower() '\A[a-z][a-z0-9]{1,19}\z' 'username'
    $user = Get-StaffUser $sam
    if ($user.DistinguishedName -like "*,OU=IT,$(Get-StaffOU)") {
        throw "'$sam' is an IT account. IT accounts have admin rights, so a senior administrator must handle this by hand."
    }
    if (-not $user.Enabled) { throw "'$sam' is disabled. Disabled accounts need HR approval before anything is changed." }
    $sam
}

function Save-Handoff([string]$Number, [string]$Sam, [string]$Password) {
    Set-Content (Join-Path $handoff "$Number.txt") "$Sam`r`n$Password" -Encoding ASCII
    "The temporary password is in \\dc01\Handoff$\$Number.txt for one hour. Read it to the user, then delete the file. They must change it at first sign-in."
}

function Invoke-Ticket($Ticket) {
    $f   = $Ticket.fields
    $ref = "$($Ticket.number) approved by $($Ticket.approved_by)"
    switch ($Ticket.action) {
        'reset' {
            $sam = Get-RequestedUser $f
            $r = & "$PSScriptRoot\Reset-StaffPassword.ps1" -SamAccountName $sam -Ticket $ref -PassThru
            "Password reset for $sam.`n" + (Save-Handoff $Ticket.number $sam $r.TemporaryPassword)
        }
        'unlock' {
            $sam = Get-RequestedUser $f
            $result = (& "$PSScriptRoot\Unlock-StaffAccount.ps1" -SamAccountName $sam -Ticket $ref | Out-String).Trim()
            if ($result -notlike 'Unlocked *') { throw $result }   # not locked: the user still has a problem
            $result
        }
        'newhire' {
            $name = "\A\p{L}[\p{L}' -]{0,30}\z"
            $new = @{
                FirstName  = Assert-Field $f.first_name $name 'first name'
                LastName   = Assert-Field $f.last_name  $name 'last name'
                Department = Assert-Field $f.department '\A(Finance|HR|Marketing|Sales)\z' 'department'
                Title      = Assert-Field $f.job_title  "\A\p{L}[\p{L}0-9&,' -]{1,39}\z" 'job title'
            }
            $r = & "$PSScriptRoot\New-StaffMember.ps1" @new -Ticket $ref -PassThru
            "Created $($r.SamAccountName) in $($new.Department).`n" + (Save-Handoff $Ticket.number $r.SamAccountName $r.TemporaryPassword)
        }
        default { throw "Unknown action '$($Ticket.action)'." }
    }
}

Get-ChildItem $handoff -Filter *.txt | Where-Object LastWriteTime -lt (Get-Date).AddHours(-1) | Remove-Item

foreach ($ticket in @((Invoke-Queue).tickets)) {
    if ($ticket.number -notmatch '\A[0-9A-Za-z-]{1,20}\z') { continue }
    try { [void](Invoke-Queue @{ number = $ticket.number; step = 'claim' }) } catch { continue }   # someone else has it
    try   { $step = 'done';   $message = Invoke-Ticket $ticket }
    catch { $step = 'failed'; $message = "$($_.Exception.Message)`nNothing more was done. A technician needs to look at this ticket." }
    [void](Invoke-Queue @{ number = $ticket.number; step = $step; message = "$message" })
    Write-Output "$($ticket.number) $($ticket.action): $step"
}
