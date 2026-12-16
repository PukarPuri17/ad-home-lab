<#
.SYNOPSIS
    End-to-end test of the help desk: real web requests in, real Active Directory changes out.
    Run on DC01 as a domain administrator after 08-Install-TicketWorker.ps1.

.DESCRIPTION
    Tickets are sent through the public web form and approved through the agent panel, exactly as
    people do it. The worker runs as its scheduled task under svc-tickets$. The test then checks
    both the ticket and Active Directory, including everything that must be refused.
    The throwaway staff accounts are deleted at the end. Exits 1 if any check fails.

.PARAMETER AgentPasswordPath
    Text file with the osTicket agent's password (ADMIN_PASSWORD in ~/helpdesk/.env on ubuntu01).
#>
param([Parameter(Mandatory)][string]$AgentPasswordPath, [string]$Agent = 'pukarpuri',
      [string]$Url = 'https://helpdesk.pukarlab.local')
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
Import-Module ActiveDirectory
Add-Type -AssemblyName System.DirectoryServices.AccountManagement
$domain = Get-ADDomain
$sales  = "OU=Sales,OU=Staff,OU=PukarLab,$($domain.DistinguishedName)"
$ctx    = [DirectoryServices.AccountManagement.PrincipalContext]::new('Domain', $domain.DNSRoot)
$bind   = [DirectoryServices.AccountManagement.ContextOptions]'Negotiate'   # the default also tries LDAPS, which DC01 has no certificate for
$stamp  = Get-Date -Format 'HHmmss'
$script:failed = 0; $script:passed = 0

function Check([string]$Name, [bool]$Ok) {
    Write-Output ('{0}  {1}' -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name)
    if ($Ok) { $script:passed++ } else { $script:failed++ }
}
function Get-Token($Html) { [regex]::Match($Html, 'name="__CSRFToken__" value="([^"]+)"').Groups[1].Value }

# The public form, as a user with no account
function Send-Request([string]$Topic, [hashtable]$Fields) {
    $page = Invoke-WebRequest "$Url/open.php" -UseBasicParsing -SessionVariable s
    $id   = [regex]::Match($page.Content, "value=`"(\d+)`"[^>]*>\s*$Topic\s*<").Groups[1].Value
    $body = @{ __CSRFToken__ = Get-Token $page.Content; a = 'open'; topicId = $id; name = 'Ticket Test'
               email = "test$stamp@pukarlab.local"; subject = "TEST $Topic"; message = "Automated test $stamp" } + $Fields
    $r = Invoke-WebRequest "$Url/open.php" -Method Post -Body $body -WebSession $s -UseBasicParsing
    if ($r.Content -match 'Unable to create a ticket') { return $null }
    # Newest ticket in the agent panel
    $api = Invoke-Agent "$Url/scp/tickets.php?queue=1&sort=1&dir=0"
    [int]([regex]::Matches($api, 'tickets\.php\?id=(\d+)') | ForEach-Object { [int]$_.Groups[1].Value } | Measure-Object -Maximum).Maximum
}

# The agent panel
$login = Invoke-WebRequest "$Url/scp/login.php" -UseBasicParsing -SessionVariable agentSession
[void](Invoke-WebRequest "$Url/scp/login.php" -Method Post -WebSession $agentSession -UseBasicParsing -Body @{
    __CSRFToken__ = Get-Token $login.Content; do = 'scplogin'; userid = $Agent; passwd = (Get-Content $AgentPasswordPath -Raw).Trim() })
function Invoke-Agent([string]$Uri, [hashtable]$Post) {
    $call = @{ Uri = $Uri; WebSession = $agentSession; UseBasicParsing = $true }
    if ($Post) { $call.Method = 'Post'; $call.Body = $Post; $call.Headers = @{ 'X-CSRFToken' = $script:token; 'X-Requested-With' = 'XMLHttpRequest' } }
    (Invoke-WebRequest @call).Content
}
$panel = Invoke-Agent "$Url/scp/tickets.php"
$script:token = [regex]::Match($panel, 'name="csrf_token" content="([^"]+)"').Groups[1].Value
if (-not $script:token) { throw 'Agent sign-in failed.' }
function Set-Status([int]$Id, [string]$Name) {
    $form = (Invoke-Agent "$Url/scp/ajax.php/tickets/$Id/status/open")
    $sid  = [regex]::Match($form, "value=`"(\d+)`"[^>]*>\s*$Name").Groups[1].Value
    [void](Invoke-Agent "$Url/scp/ajax.php/tickets/$Id/status" @{ status_id = $sid; comments = '' })
}
function Get-TicketPage([int]$Id) { Invoke-Agent "$Url/scp/tickets.php?id=$Id" }
function Get-Status([int]$Id) { [regex]::Match((Get-TicketPage $Id), '(?s)<th[^>]*>\s*Status:?\s*</th>\s*<td>.*?>\s*(Open|Approved|Running|Resolved)').Groups[1].Value }
function Get-Number([int]$Id) { [regex]::Match((Get-TicketPage $Id), 'Ticket #([0-9A-Za-z-]+)').Groups[1].Value }

function Start-Worker {
    Start-ScheduledTask 'Ticket Worker'
    do { Start-Sleep 1 } while ((Get-ScheduledTask 'Ticket Worker').State -ne 'Ready')
    $code = (Get-ScheduledTaskInfo 'Ticket Worker').LastTaskResult
    if ($code -ne 0) { throw "The worker task failed with code $code" }
}
function New-TestUser([string]$Sam, [bool]$Enabled = $true) {
    New-ADUser $Sam -SamAccountName $Sam -Path $sales -Enabled $Enabled `
        -AccountPassword (ConvertTo-SecureString "Start-$stamp-Pass!" -AsPlainText -Force)
}

# The scheduled task also runs by itself every minute, so pause that and run it on demand.
$task = Get-ScheduledTask 'Ticket Worker'
$task.Triggers[0].Enabled = $false; [void]($task | Set-ScheduledTask)
$user = "tt$stamp"; $off = "td$stamp"; $hire = $null
try {
    New-TestUser $user
    New-TestUser $off $false

    # 1. Password reset
    $t = Send-Request 'Password reset' @{ ad_username = $user }
    Check 'Reset: the web form creates a ticket' ([bool]$t)
    Start-Worker
    Check 'Reset: nothing happens before approval' ((Get-Status $t) -eq 'Open' -and $ctx.ValidateCredentials($user, "Start-$stamp-Pass!", $bind))
    Set-Status $t 'Approved'; Start-Worker
    $number = Get-Number $t
    $file = "C:\Handoff\$number.txt"
    Check 'Reset: the approved ticket is resolved' ((Get-Status $t) -eq 'Resolved')
    Check 'Reset: change required at next sign-in' ((Get-ADUser $user -Properties pwdLastSet).pwdLastSet -eq 0)
    $temp = (Get-Content $file)[1]
    Set-ADUser $user -ChangePasswordAtLogon $false
    Check 'Reset: the password in the hand-off file works' ($ctx.ValidateCredentials($user, $temp, $bind))
    Check 'Reset: the password is not in the ticket' (-not (Get-TicketPage $t).Contains([Net.WebUtility]::HtmlEncode($temp)))
    Check 'Reset: the password is not in the log' (-not (Select-String 'C:\LabSetup\helpdesk-log.csv' -Pattern $temp -SimpleMatch -Quiet))
    Check 'Reset: the log names the ticket and who approved it' ([bool](Select-String 'C:\LabSetup\helpdesk-log.csv' -Pattern "$number approved by $Agent" -SimpleMatch -Quiet))
    $changed = (Get-ADUser $user -Properties PasswordLastSet).PasswordLastSet
    Start-Worker
    Check 'Reset: a finished ticket does not run again' ((Get-ADUser $user -Properties PasswordLastSet).PasswordLastSet -eq $changed)

    # 2. Unlock
    1..6 | ForEach-Object { [void]$ctx.ValidateCredentials($user, "Wrong-$_", $bind) }
    Check 'Unlock: the account is locked' ((Get-ADUser $user -Properties LockedOut).LockedOut)
    $t = Send-Request 'Account unlock' @{ ad_username = $user }
    Set-Status $t 'Approved'; Start-Worker
    Check 'Unlock: account unlocked and ticket resolved' (-not (Get-ADUser $user -Properties LockedOut).LockedOut -and (Get-Status $t) -eq 'Resolved')

    # 3. New hire
    $t = Send-Request 'New hire' @{ first_name = 'T'; last_name = 'Ticket'; department = 'Sales'; job_title = 'Test Account' }
    Set-Status $t 'Approved'; Start-Worker
    $hire = [regex]::Match((Get-TicketPage $t), 'Created (\w+) in Sales').Groups[1].Value
    $new  = if ($hire) { Get-ADUser $hire -Properties MemberOf, Enabled, pwdLastSet }
    Check 'New hire: account created in Sales and enabled' ($new.DistinguishedName -like "*,$sales" -and $new.Enabled)
    Check 'New hire: in GG_Sales, must change password' ([bool]($new.MemberOf -match 'CN=GG_Sales,') -and $new.pwdLastSet -eq 0)

    # 4. Refusals: the ticket goes back to a person and nothing changes
    foreach ($case in @(@('the domain Administrator', 'Administrator'), @('an IT account', 'phalvorsen'),
                        @('a disabled account', $off), @('a user who does not exist', 'nobody99'))) {
        $before = Get-ADUser -Filter "SamAccountName -eq '$($case[1])'" -Properties PasswordLastSet
        $t = Send-Request 'Password reset' @{ ad_username = $case[1] }
        Set-Status $t 'Approved'; Start-Worker
        $after = Get-ADUser -Filter "SamAccountName -eq '$($case[1])'" -Properties PasswordLastSet
        Check "Refused: $($case[0])" ((Get-Status $t) -eq 'Open' -and (Get-TicketPage $t) -match 'Automation: failed' -and
            $before.PasswordLastSet -eq $after.PasswordLastSet -and $before.Enabled -eq $after.Enabled)
    }
    Check 'Refused: the web form rejects a username with a command in it' ($null -eq (Send-Request 'Password reset' @{ ad_username = 'lpetrov; whoami' }))
    $t = Send-Request 'General Inquiry' @{}
    Set-Status $t 'Approved'; Start-Worker
    Check 'Refused: a request type that is not automated' ((Get-Status $t) -eq 'Open' -and (Get-TicketPage $t) -match 'not automated')

    $t = Send-Request 'Account unlock' @{ ad_username = $user }
    Set-Status $t 'Approved'
    $field = [regex]::Match((Get-TicketPage $t), '(?s)Windows username:.*?/field/(\d+)/').Groups[1].Value
    [void](Invoke-Agent "$Url/scp/ajax.php/tickets/$t/field/$field/edit" @{ ad_username = 'lpetrov' })
    Start-Worker
    Check 'Refused: a ticket that was changed after approval' ((Get-Status $t) -eq 'Open' -and (Get-TicketPage $t) -match 'changed after it was approved')

    # 5. The queue itself
    $cfg = Get-Content 'C:\ProgramData\TicketWorker\config.json' -Raw | ConvertFrom-Json
    $code = try { (Invoke-WebRequest $cfg.Url -UseBasicParsing).StatusCode } catch { [int]$_.Exception.Response.StatusCode }
    Check 'Queue: refuses a request without the key' ($code -eq 401)
    $t = Send-Request 'Account unlock' @{ ad_username = $user }
    Set-Status $t 'Approved'
    $claim = @{ Uri = $cfg.Url; Method = 'Post'; UseBasicParsing = $true; Headers = @{ 'X-API-Key' = $cfg.ApiKey }
                Body = (@{ number = Get-Number $t; step = 'claim' } | ConvertTo-Json) }
    $codes = 1..2 | ForEach-Object { try { (Invoke-WebRequest @claim).StatusCode } catch { [int]$_.Exception.Response.StatusCode } }
    Check 'Queue: a ticket can be claimed only once' ("$codes" -eq '200 409')

    # 6. Even if the worker's own checks were bypassed, the service account cannot touch admins
    $probe = 'C:\Handoff\probe.ps1'
    Set-Content $probe @'
$out = foreach ($u in 'Administrator', 'phalvorsen') {
    try { Set-ADAccountPassword $u -Reset -NewPassword (ConvertTo-SecureString 'Probe-Only-12345!' -AsPlainText -Force) -WhatIf:$false -ErrorAction Stop; "$u CHANGED" }
    catch { "$u $($_.CategoryInfo.Category)" }
}
Set-Content C:\Handoff\probe.log $out
'@
    $p = $task.Principal
    [void](Register-ScheduledTask 'Ticket Worker Probe' -Principal $p -Force -Action (New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -File $probe"))
    Start-ScheduledTask 'Ticket Worker Probe'
    do { Start-Sleep 1 } while ((Get-ScheduledTask 'Ticket Worker Probe').State -ne 'Ready')
    $result = (Get-Content C:\Handoff\probe.log) -join '; '
    Check "Rights: svc-tickets`$ is denied on Administrator and IT ($result)" ($result -match 'Administrator PermissionDenied' -and $result -match 'phalvorsen PermissionDenied')
}
finally {
    $task.Triggers[0].Enabled = $true; [void]($task | Set-ScheduledTask)
    Unregister-ScheduledTask 'Ticket Worker Probe' -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item C:\Handoff\probe.* -ErrorAction SilentlyContinue
    foreach ($sam in @($user, $off, $hire) | Where-Object { $_ }) {
        Get-ADUser -Filter "SamAccountName -eq '$sam'" -SearchBase $sales | Remove-ADUser -Confirm:$false
    }
}
Write-Output "$script:passed passed, $script:failed failed"
if ($script:failed) { exit 1 }
