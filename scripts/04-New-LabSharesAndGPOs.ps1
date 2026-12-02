<#
.SYNOPSIS
    File shares and Group Policy for pukarlab.local. Safe to run again.

.DESCRIPTION
    Shares (on DC01; a lab shortcut, a real company would use a separate file server):
      \\dc01.pukarlab.local\Departments   one folder per department; each group sees and edits
                                          only its own folder (access-based enumeration hides the rest)
      \\dc01.pukarlab.local\Public        every employee can read and write

    Permissions follow the usual pattern: the share allows Authenticated Users to change,
    and NTFS permissions on the folders do the real access control.

    Group Policy objects:
      Staff - Drive Maps          (linked to Staff)         P: = Public for everyone,
                                                            S: = the user's own department folder
      Staff - Screen Lock         (linked to Staff)         password-protected screen saver after 10 minutes
      Workstations - Logon Banner (linked to Workstations)  acceptable-use notice before sign-in

    The drive maps are Group Policy Preferences. There is no PowerShell cmdlet for those, so
    the script writes Drives.xml into SYSVOL and registers the Drive Maps extension on the GPO,
    which is exactly what the Group Policy Management Editor does.
#>
[CmdletBinding()]
param(
    [string]$ShareRoot = 'C:\Shares'
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory, GroupPolicy, SmbShare

$domain   = Get-ADDomain
$dnsRoot  = $domain.DNSRoot
$netbios  = $domain.NetBIOSName
$server   = "dc01.$dnsRoot"
$staffDN  = "OU=Staff,OU=PukarLab,$($domain.DistinguishedName)"
$wsDN     = "OU=Workstations,OU=PukarLab,$($domain.DistinguishedName)"
$departments = (Get-ADOrganizationalUnit -SearchBase $staffDN -SearchScope OneLevel -Filter *).Name | Sort-Object

# --- 1. Folders and NTFS permissions -----------------------------------------------------
function Set-FolderAcl([string]$Path, [string[]]$Grants) {
    if (-not (Test-Path $Path)) { New-Item -ItemType Directory $Path | Out-Null }
    # Remove inherited entries, then grant exactly what is listed.
    icacls $Path /inheritance:r /grant:r @Grants | Out-Null
}

$deptRoot   = Join-Path $ShareRoot 'Departments'
$publicPath = Join-Path $ShareRoot 'Public'
if (-not (Test-Path $ShareRoot)) { New-Item -ItemType Directory $ShareRoot | Out-Null }

$admins = 'Administrators:(OI)(CI)F', 'SYSTEM:(OI)(CI)F'
# Staff may open the Departments folder itself (no inheritance) to reach their own subfolder.
Set-FolderAcl $deptRoot ($admins + "$netbios\GG_AllStaff:(RX)")
foreach ($dept in $departments) {
    Set-FolderAcl (Join-Path $deptRoot $dept) ($admins + "$netbios\GG_$($dept):(OI)(CI)M")
}
Set-FolderAcl $publicPath ($admins + "$netbios\GG_AllStaff:(OI)(CI)M")
Write-Output "Folders ready under $ShareRoot (Departments: $($departments -join ', '); Public)"

# --- 2. SMB shares -----------------------------------------------------------------------
foreach ($s in @(
        @{ Name = 'Departments'; Path = $deptRoot;   Description = 'Department folders (each group sees only its own)' },
        @{ Name = 'Public';      Path = $publicPath; Description = 'Shared folder for all staff' })) {
    if (-not (Get-SmbShare -Name $s.Name -ErrorAction SilentlyContinue)) {
        New-SmbShare -Name $s.Name -Path $s.Path -Description $s.Description `
            -FullAccess 'BUILTIN\Administrators' -ChangeAccess 'NT AUTHORITY\Authenticated Users' `
            -FolderEnumerationMode AccessBased | Out-Null
        Write-Output "Created share  \\$server\$($s.Name)"
    }
}

# --- 3. Helper: create a GPO once and link it --------------------------------------------
function Get-LabGpo([string]$Name, [string]$Comment, [string]$LinkTo) {
    $gpo = Get-GPO -Name $Name -ErrorAction SilentlyContinue
    if (-not $gpo) {
        $gpo = New-GPO -Name $Name -Comment $Comment
        Write-Output "Created GPO  $Name" | Out-Host
    }
    $linked = (Get-GPInheritance -Target $LinkTo).GpoLinks | Where-Object DisplayName -eq $Name
    if (-not $linked) {
        New-GPLink -Guid $gpo.Id -Target $LinkTo -LinkEnabled Yes | Out-Null
        Write-Output "Linked  $Name  ->  $LinkTo" | Out-Host
    }
    $gpo
}

# --- 4. Staff - Screen Lock (registry-based user policy) ---------------------------------
$lock = Get-LabGpo 'Staff - Screen Lock' 'Password-protected screen saver after 10 minutes' $staffDN
$desktopKey = 'HKCU\Software\Policies\Microsoft\Windows\Control Panel\Desktop'
Set-GPRegistryValue -Guid $lock.Id -Key $desktopKey -ValueName 'ScreenSaveActive'    -Type String -Value '1'   | Out-Null
Set-GPRegistryValue -Guid $lock.Id -Key $desktopKey -ValueName 'ScreenSaverIsSecure' -Type String -Value '1'   | Out-Null
Set-GPRegistryValue -Guid $lock.Id -Key $desktopKey -ValueName 'ScreenSaveTimeOut'   -Type String -Value '600' | Out-Null
Write-Output 'Staff - Screen Lock: screen saver on, password on resume, 600 seconds'

# --- 5. Workstations - Logon Banner (registry-based computer policy) ---------------------
$banner = Get-LabGpo 'Workstations - Logon Banner' 'Acceptable-use notice shown before sign-in' $wsDN
$systemKey = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System'
Set-GPRegistryValue -Guid $banner.Id -Key $systemKey -ValueName 'legalnoticecaption' -Type String `
    -Value 'PukarLab - Authorized Use Only' | Out-Null
Set-GPRegistryValue -Guid $banner.Id -Key $systemKey -ValueName 'legalnoticetext' -Type String `
    -Value 'This computer belongs to PukarLab. Use is limited to authorized staff and may be monitored.' | Out-Null
Write-Output 'Workstations - Logon Banner: caption and notice set'

# --- 6. Staff - Drive Maps (Group Policy Preferences) ------------------------------------
$maps = Get-LabGpo 'Staff - Drive Maps' 'P: Public for all staff; S: own department folder' $staffDN

function New-DriveXml([string]$Letter, [string]$UncPath, [string]$Label, [string]$GroupName) {
    $sid = (Get-ADGroup $GroupName).SID.Value
    $uid = '{' + ([guid]::NewGuid().ToString().ToUpper()) + '}'
    $now = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
@"
  <Drive clsid="{935D1B74-9CB8-4e3c-9914-7DD559B7A417}" name="$($Letter):" status="$($Letter):" image="2" changed="$now" uid="$uid" bypassErrors="1">
    <Properties action="U" thisDrive="NOCHANGE" allDrives="NOCHANGE" userName="" path="$UncPath" label="$Label" persistent="1" useLetter="1" letter="$Letter"/>
    <Filters>
      <FilterGroup bool="AND" not="0" name="$netbios\$GroupName" sid="$sid" userContext="1" primaryGroup="0" localGroup="0"/>
    </Filters>
  </Drive>
"@
}

$drives = @(New-DriveXml 'P' "\\$server\Public" 'Public' 'GG_AllStaff')
foreach ($dept in $departments) {
    # Only members of the department group get S: pointing at their folder (item-level targeting).
    $drives += New-DriveXml 'S' "\\$server\Departments\$dept" "$dept Share" "GG_$dept"
}
$xml = "<?xml version=""1.0"" encoding=""utf-8""?>`r`n" +
       "<Drives clsid=""{8FDDCC1A-0C3C-43cd-A6B4-71A6DF20DA8C}"">`r`n" + ($drives -join "`r`n") + "`r`n</Drives>`r`n"

$gpoPath    = "\\$dnsRoot\SYSVOL\$dnsRoot\Policies\{$($maps.Id)}"
$drivesDir  = "$gpoPath\User\Preferences\Drives"
if (-not (Test-Path $drivesDir)) { New-Item -ItemType Directory $drivesDir -Force | Out-Null }
[IO.File]::WriteAllText("$drivesDir\Drives.xml", $xml, [Text.UTF8Encoding]::new($false))

# Tell clients this GPO has Drive Maps preferences, and bump the user version so they re-apply it.
$gpoDN = "CN={$($maps.Id)},CN=Policies,CN=System,$($domain.DistinguishedName)"
$driveMapsCse = '[{00000000-0000-0000-0000-000000000000}{2EA1A81B-48E5-45E9-8BB7-A6E3AC170006}]' +
                '[{5794DAFD-BE60-433F-88A2-1A31939AC01F}{2EA1A81B-48E5-45E9-8BB7-A6E3AC170006}]'
$adObj = Get-ADObject $gpoDN -Properties versionNumber
$userVersion = [math]::Floor($adObj.versionNumber / 65536) + 1
$newVersion  = [int]($userVersion * 65536 + ($adObj.versionNumber % 65536))
Set-ADObject $gpoDN -Replace @{ gPCUserExtensionNames = $driveMapsCse; versionNumber = $newVersion }
Set-Content "$gpoPath\GPT.ini" "[General]`r`nVersion=$newVersion" -Encoding ASCII
Write-Output "Staff - Drive Maps: P: -> \\$server\Public; S: -> own department folder ($($departments.Count) targeted entries)"

Write-Output 'Done.'
