#requires -Version 5.1
# Readiness checks only. The caller may redirect the resulting text to trusted media.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$WarningPreference='SilentlyContinue'
$me=[Security.Principal.WindowsIdentity]::GetCurrent()
$state=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState
$computer=Get-CimInstance Win32_ComputerSystem
$tools='C:\Program Files\Station Maintenance'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
   $computer.Model -notlike '*VirtualBox*' -or $computer.PartOfDomain -or
   !$me.User.Value.EndsWith('-500') -or ![Security.Principal.WindowsPrincipal]::new($me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
   $state -ne 'IMAGE_STATE_SPECIALIZE_RESEAL_TO_AUDIT' -or
   !(Test-Path -LiteralPath "$tools\UserPolicy-Before.json" -PathType Leaf) -or
   @(Get-NetAdapter | Where-Object Status -eq 'Up').Count){
    throw 'Expected an offline VirtualBox reference in Audit Mode as built-in Administrator.'
}
. "$PSScriptRoot\Test-Player.ps1"
. "$PSScriptRoot\Test-Settings.ps1"
. "$PSScriptRoot\Test-Image.ps1"

function Invoke-VerifiedSection([string]$name,[scriptblock]$body){
    try { & $body } catch {
        "REVIEW $name failed at line $($_.InvocationInfo.ScriptLineNumber) ($($_.Exception.GetType().Name))"
    }
}
function Compare-ReferenceSettings([string]$scope,[string]$hive) {
    $section=if($scope -eq 'Machine'){'Profile.HKLM'}else{'Profile.HKCU'}
    $expected=if($scope -eq 'Machine'){46}else{82}
    $list=@(Import-Csv -LiteralPath "$PSScriptRoot\Baseline.csv" | Where-Object Section -eq $section)
    if($list.Count -ne $expected){throw 'Incomplete settings baseline'}
    $same=0
    foreach($row in $list){
        $where=$row.Key.LastIndexOf('\')
        $name=$row.Key.Substring($where+1)
        $key=$row.Key.Substring(0,$where)
        $val=[Microsoft.Win32.Registry]::GetValue("$hive\$key",$name,$null)
        if($null -eq $val){$val='<unset>'}
        elseif($name -eq 'WallPaper'){
            if($val -ieq "$env:SystemRoot\Web\Wallpaper\Windows\img19.jpg"){$val='Windows dark'}
            elseif($val -ieq 'C:\ProgramData\Branding\Active\Desktop.bmp'){$val='Stage08'}
            else{$val='Other wallpaper'}
        } elseif($val -is [byte[]]){$val=[BitConverter]::ToString($val)}
        elseif([string]$val -eq ''){$val='<empty>'}
        if($val -eq $row.Value){$same++}
        else { "INFO Baseline difference $scope $name in $(($key -split '\\')[-1])" }
    }
    "INFO $scope $same/$expected matches against the pre-branding stage 05 baseline"
}
function Invoke-ProfileAudit {
    $sid=(Get-LocalUser -Name User).SID.Value
    $loaded=$false
    $reg="$env:windir\System32\reg.exe"
    $hive="HKEY_USERS\$sid"
    if(!(Test-Path "Registry::$hive")){
        $hive='HKEY_USERS\Stage13User'
        if(Test-Path "Registry::$hive"){throw 'User hive mount already occupied'}
        $profile=Get-ItemPropertyValue "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" ProfileImagePath
        if([Environment]::ExpandEnvironmentVariables($profile) -ne 'C:\Users\User'){throw 'Unexpected profile'}
        foreach($p in 'C:\Users\User','C:\Users\User\NTUSER.DAT'){
            if((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Profile link'}
        }
        & $reg load 'HKU\Stage13User' 'C:\Users\User\NTUSER.DAT' | Out-Null
        if($LASTEXITCODE){throw 'Mount failed'}
        $loaded=$true
    }
    try {
        Invoke-VerifiedSection 'Settings' { Invoke-SettingsChecks }
        Compare-ReferenceSettings Machine 'HKEY_LOCAL_MACHINE'
        Compare-ReferenceSettings Administrator 'HKEY_CURRENT_USER'
        Compare-ReferenceSettings User $hive
    } finally {
        if($loaded){
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            & $reg unload 'HKU\Stage13User' | Out-Null
            if($LASTEXITCODE){throw 'User hive must be unloaded before sign-in.'}
            'PASS User hive released'
        }
    }
}
$script:reviews=0
$script:passed=0
'BEGIN Stage 13 offline pre-capture audit'
& {
    'PASS Offline VirtualBox Audit Mode'
    $versions=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    "INFO Windows $($versions.EditionID) $($versions.DisplayVersion) $($versions.CurrentBuild).$($versions.UBR)"
    $pins=@(Get-Content -LiteralPath "$PSScriptRoot\Reference.sha256")
    $valid=$pins.Count -eq 8
    foreach($line in $pins){
        if($line -notmatch '^([a-zA-Z0-9-]+\.(?:cmd|ps1)) ([0-9A-F]{64})$'){throw 'Bad reference manifest'}
        $path=Join-Path $tools $Matches[1]
        $hash=$Matches[2]
        if(!(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-FileHash -LiteralPath $path).Hash -ne $hash){
            $valid=$false
            "REVIEW Unexpected reference file $([IO.Path]::GetFileName($path))"
        }
    }
    if($valid){
        'PASS All eight maintenance files match the saved reference'
        Invoke-VerifiedSection 'Player' {Invoke-PlayerChecks}
    } else {'REVIEW Player tests skipped because maintenance file validation failed'}
    Invoke-VerifiedSection 'Profiles' {Invoke-ProfileAudit}
    Invoke-VerifiedSection 'Image' {Invoke-ImageChecks}
} | ForEach-Object {
    $msg=[string]$_
    if($msg -like 'REVIEW *'){$script:reviews++}
    if($msg -like 'PASS *'){$script:passed++}
    $msg
}
"END Stage 13 passes=$script:passed reviews=$script:reviews"
if($script:reviews){exit 2}
