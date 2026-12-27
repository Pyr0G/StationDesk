#Requires -Version 5.1
<#
.SYNOPSIS
  Stage 11. Apply, verify or restore the local standard User profile on a prepared Windows 11 station.
.DESCRIPTION
  Preview is the default. Use Windows PowerShell 5.1 x64. Run Apply or Restore elevated.
  The script never writes machine policy or the administrator's personal settings.
  Install next to the trusted 10-Accounts.ps1 on a prepared station.
#>
[CmdletBinding()]
param(
    [ValidateSet('Preview','Apply','Verify','Restore')][string]$Mode='Preview',
    [ValidateSet('Limited','Strict','Standard')][string]$Tools='Standard'
)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use 64-bit Windows PowerShell 5.1.'}
$station=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Station Maintenance'
$baseline=Join-Path $station 'UserPolicy-Before.json'
$wall='C:\ProgramData\Branding\Active\Desktop.bmp'
$cv='Software\Microsoft\Windows\CurrentVersion\Policies'
$ex="$cv\Explorer"
$sys="$cv\System"
$pol='Software\Policies\Microsoft\Windows'
$disks="$pol\RemovableStorageDevices\{53f5630d-b6bf-11d0-94f2-00a0c91efb8b}"
$pages='showonly:display;display-advanced;sound;sound-devices;sound-defaultinputproperties;sound-defaultoutputproperties;sound-properties;apps-volume;mousetouchpad;typing;easeofaccess-keyboard;easeofaccess-mouse'
$items=[Collections.Generic.List[object]]::new()
function Add-Setting([string]$Key,[string]$Name,$Data) {
    $kind=if($Data -is [string]){'String'}else{'DWord'}
    $items.Add([pscustomobject]@{Key=$Key;Name=$Name;Kind=$kind;Value=$Data;Exists=$true})
}
# Player controls. Keep the hardware vendor applets, mouse, keyboard and audio available.
Add-Setting $ex 'SettingsPageVisibility' $pages
Add-Setting $ex 'DisallowCpl' 1
$i=0
foreach($applet in @('Microsoft.AdministrativeTools','Microsoft.AutoPlay','Microsoft.BackupAndRestore','Microsoft.BitLockerDriveEncryption',
    'Microsoft.CredentialManager','Microsoft.DefaultPrograms','Microsoft.DeviceManager','Microsoft.FileHistory',
    'Microsoft.IndexingOptions','Microsoft.InternetOptions','Microsoft.NetworkAndSharingCenter','Microsoft.Personalization',
    'Microsoft.PowerOptions','Microsoft.ProgramsAndFeatures','Microsoft.Recovery','Microsoft.RemoteAppAndDesktopConnections',
    'Microsoft.SecurityCenter','Microsoft.StorageSpaces','Microsoft.SyncCenter','Microsoft.System','Microsoft.UserAccounts',
    'Microsoft.WindowsFirewall','Microsoft.WindowsUpdate')){
    $i++
    Add-Setting "$ex\DisallowCpl" ([string](1100+$i)) $applet
}
Add-Setting "$cv\Uninstall" 'NoAddRemovePrograms' 1
Add-Setting "$pol\Installer" 'AlwaysInstallElevated' 0
# Active image path stays constant when the event artwork is replaced. Policy style 4 is Fill.
Add-Setting $sys 'Wallpaper' $wall
Add-Setting $sys 'WallpaperStyle' '4'
Add-Setting "$cv\ActiveDesktop" 'NoChangingWallPaper' 1
Add-Setting $ex 'NoThemesTab' 1
Add-Setting $sys 'NoDispAppearancePage' 1
Add-Setting $sys 'NoColorChoice' 1
Add-Setting $sys 'NoVisualStyleChoice' 1
Add-Setting $sys 'NoDispBackgroundPage' 1
Add-Setting $sys 'DisableRegistryTools' 2
Add-Setting $disks 'Deny_Read' 1
Add-Setting $disks 'Deny_Write' 1
# Shell launch restrictions are user-interface controls. They are not an application allowlist.
$denied=@('regedit.exe','regedt32.exe','msiexec.exe','winget.exe','AppInstaller.exe','setup.exe','install.exe')
if($Tools -ne 'Standard'){
    Add-Setting "$pol\System" 'DisableCMD' 2
    $denied+=@('powershell.exe','powershell_ise.exe','pwsh.exe','WindowsTerminal.exe','wt.exe','reg.exe')
}
if($Tools -eq 'Strict'){Add-Setting $sys 'DisableTaskMgr' 1}
Add-Setting $ex 'DisallowRun' 1
$i=0
foreach($app in $denied){$i++;Add-Setting "$ex\DisallowRun" ([string](1100+$i)) $app}
if($Mode -eq 'Preview'){
    "Preview only. $($items.Count) User settings. Tools profile: $Tools"
    $items|Select-Object Key,Name,Value
    return
}
$who=[Security.Principal.WindowsIdentity]::GetCurrent()
$elevated=([Security.Principal.WindowsPrincipal]::new($who)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$account=Get-LocalUser -Name 'User'
$sid=$account.SID.Value
if(!$account.Enabled -or $sid -match '-(500|501|503|504)$'){throw 'Expected the local standard User account.'}
if(!$elevated -and ($Mode -ne 'Verify' -or $who.User.Value -ne $sid)){throw 'Only Verify is available in the User session.'}
if($elevated -and ($who.User.Value -eq $sid -or $sid -in @((Get-LocalGroupMember -SID 'S-1-5-32-544').SID.Value))){throw 'User must be outside Administrators.'}
if(!$elevated -and $who.Groups.Value -contains 'S-1-5-32-544'){throw 'Unexpected membership in Administrators.'}
$profile=[Environment]::ExpandEnvironmentVariables((Get-ItemPropertyValue "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" ProfileImagePath))
if ($profile -ne 'C:\Users\User'){throw 'Unexpected profile location. No changes made.'}
if ($Mode -eq 'Apply' -and !(Test-Path -LiteralPath $wall -PathType Leaf)){throw 'Active branding is missing. Apply the branding stage first.'}
if ($Mode -ne 'Verify') {
    if((Get-CimInstance Win32_ComputerSystem).PartOfDomain){throw 'For standalone event PCs only.'}
    if(!(Test-Path -LiteralPath $station)){ $null=New-Item -ItemType Directory -Path $station }
    foreach($path in $station,$profile,(Join-Path $profile 'NTUSER.DAT'),$baseline) {
        if((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){
            throw 'Unexpected link in station or profile path.'
        }
    }
}
function Read-Entry([Microsoft.Win32.RegistryKey]$Hive,$Item){
    $key=$Hive.OpenSubKey([string]$Item.Key)
    $exists=$false
    $value=$null
    $type=$null
    try {
        if($key -and $key.GetValueNames() -contains $Item.Name){
            $exists=$true
            $type=[string]$key.GetValueKind($Item.Name)
            if ($type -notin 'String','DWord','ExpandString'){throw "Unexpected type for $($Item.Name)"}
            $value=$key.GetValue($Item.Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    } finally {if($key){$key.Dispose()}}
    return [pscustomobject]@{Key=$Item.Key;Name=$Item.Name;Exists=$exists;Kind=$type;Value=$value}
}
function Write-Entry([Microsoft.Win32.RegistryKey]$Hive,$Item){
    if($Item.Exists) {
        $key=$Hive.CreateSubKey([string]$Item.Key)
        try {
            $val=if($Item.Kind -eq 'DWord'){[int]$Item.Value}else{[string]$Item.Value}
            $key.SetValue($Item.Name,$val,[Microsoft.Win32.RegistryValueKind]$Item.Kind)
        } finally {$key.Dispose()}
    } else {
        $key=$Hive.OpenSubKey([string]$Item.Key,$true)
        if($key){try{$key.DeleteValue($Item.Name,$false)}finally{$key.Dispose()}}
    }
}
function Test-Entry($A,$B){
    return ($A.Exists -eq $B.Exists -and (!$A.Exists -or ($A.Kind -eq $B.Kind -and [string]$A.Value -ceq [string]$B.Value)))
}
function Test-Entries([Microsoft.Win32.RegistryKey]$Hive,$List){
    $bad=0
    foreach($want in $List){
        $current=Read-Entry $Hive $want
        if(!(Test-Entry $current $want)){
            $bad++
            Write-Warning "Review $($want.Key) / $($want.Name)"
        }
    }
    if($bad){throw "$bad policy values need review."}
}
function Save-Baseline($Entries) {
    $payload=[ordered]@{Version=1;Account='User';Profile=$profile;Tools=$Tools;Original=$Entries}
    $bytes=[Text.Encoding]::UTF8.GetBytes(($payload|ConvertTo-Json -Depth 6))
    $stream=[IO.File]::Open($baseline,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)} finally {$stream.Dispose()}
}
$reg=Join-Path $env:SystemRoot 'System32\reg.exe'
$mount=$sid
$loadedByScript=$false
$root=$null
try{
    if(!$elevated){
        $root=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('')
    } else {
        if(!(Test-Path "Registry::HKEY_USERS\$sid")){
            $mount='Station11_'+[Guid]::NewGuid().ToString('N')
            & $reg load "HKU\$mount" (Join-Path $profile 'NTUSER.DAT')|Out-Null
            if($LASTEXITCODE -ne 0){throw 'Unable to load User. Sign User out, then retry.'}
            $loadedByScript=$true
        }
        $root=[Microsoft.Win32.Registry]::Users.OpenSubKey($mount,($Mode -ne 'Verify'))
    }
    if(!$root){throw 'Cannot open the intended User hive.'}
    if($Mode -eq 'Verify'){
        Test-Entries $root $items
        Write-Output "PASS $($items.Count) User registry settings ($Tools)."
        Write-Output "Session $($who.Name). Elevated=$elevated. Target=$profile."
        return
    }
    $existing=@(foreach($row in $items){Read-Entry $root $row})
    if($Mode -eq 'Apply'){
        foreach($key in $ex,$sys) {
            $v=Read-Entry $root @{Key=$key;Name=$(if($key -eq $ex){'NoControlPanel'}else{'NoDispCPL'})}
            if($v.Exists -and $v.Value -eq 1){throw "Existing policy blocks required access: $($v.Name)"}
        }
        if(!(Test-Path -LiteralPath $baseline)){
            foreach($old in $existing){
                if ($old.Exists -and $old.Key -in "$ex\DisallowRun","$ex\DisallowCpl"){throw 'Existing numbered restriction. Review before merging.'}
            }
            Save-Baseline $existing
        }
    }
    $backup=([IO.File]::ReadAllText($baseline)|ConvertFrom-Json)
    if($backup.Version -ne 1 -or $backup.Tools -ne $Tools -or $backup.Account -ne 'User' -or
       $backup.Profile -ne $profile -or $backup.Original.Count -ne $items.Count){throw 'Unexpected baseline or profile. Use the same Tools selection.'}
    for($i=0;$i -lt $items.Count;$i++){
        $b=$backup.Original[$i]
        if($b.Key -cne $items[$i].Key -or $b.Name -cne $items[$i].Name -or
           ($b.Exists -and $b.Kind -notin 'String','ExpandString','DWord')){throw 'Unexpected baseline entry.'}
        if($Mode -eq 'Restore' -and !(Test-Entry $existing[$i] $items[$i]) -and !(Test-Entry $existing[$i] $b)){
            throw "Newer policy detected at $($b.Key) / $($b.Name). Resolve it before restoring."
        }
    }
    $target=if($Mode -eq 'Apply'){$items}else{$backup.Original}
    try {
        foreach($row in $target){Write-Entry $root $row}
        $root.Flush()
        Test-Entries $root $target
    } catch {
        $failure=$_.Exception.Message
        foreach($row in $existing){Write-Entry $root $row}
        $root.Flush()
        Test-Entries $root $existing
        throw "Changes rolled back. $failure"
    }
    Write-Output "PASS $Mode - $($items.Count) User settings verified. Profile=$profile."
    Write-Output "Original values: $baseline"
    Write-Output 'Sign User out and back in. Restart before testing removable disks.'
} finally {
    if($root){$root.Dispose()}
    if($loadedByScript){
        & $reg unload "HKU\$mount"|Out-Null
        if($LASTEXITCODE -ne 0){throw "User hive still mounted at HKU\$mount. Do not sign in until unloaded."}
    }
}
