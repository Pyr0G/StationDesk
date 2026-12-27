#requires -Version 5.1
# Scoped to this offline reference only. Review the preview before using -Apply.
[CmdletBinding(SupportsShouldProcess=$true)]
param([switch]$Apply)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$who=[Security.Principal.WindowsIdentity]::GetCurrent()
$state=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState
$computer=Get-CimInstance Win32_ComputerSystem
$base='C:\Program Files\Station Maintenance'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
   $computer.Model -notlike '*VirtualBox*' -or $computer.PartOfDomain -or
   !$who.User.Value.EndsWith('-500') -or ![Security.Principal.WindowsPrincipal]::new($who).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
   $state -ne 'IMAGE_STATE_SPECIALIZE_RESEAL_TO_AUDIT' -or
   $env:USERPROFILE -ne 'C:\Users\Administrator' -or
   !(Test-Path -LiteralPath "$base\UserPolicy-Before.json" -PathType Leaf) -or
   (Test-Path -LiteralPath "$base\ManagementState.json") -or
   (Get-Service sshd).StartType -ne 'Disabled' -or (Get-Service sshd).Status -ne 'Stopped' -or
   @(Get-NetAdapter | Where-Object Status -eq 'Up').Count){
    throw 'Expected an offline unenrolled VirtualBox reference in Audit Mode as built-in Administrator.'
}
if((Get-FileHash -LiteralPath "$base\12-Management.ps1").Hash -ne 'CA16E2A8909401D7F4DD07C898EA4389B1A8FC4EFAC7CC3062A1E3B1470396F8'){
    throw 'Unexpected reference revision.'
}
$player=Get-LocalUser -Name User
if(!$player.Enabled -or (Get-CimInstance Win32_UserProfile | Where-Object {$_.SID -eq $player.SID.Value -and $_.Loaded})){
    throw 'Expected the player to be signed out.'
}
$power="$env:SystemRoot\System32\powercfg.exe"
function Get-StandbyTimes {
    $values=(& $power /query SCHEME_CURRENT SUB_SLEEP STANDBYIDLE) -join ' '
    $hex=[regex]::Matches($values,'(?i)0x([a-f0-9]{8})\b')
    if ($LASTEXITCODE -or $hex.Count -lt 2){throw 'Cannot determine sleep timeouts'}
    [Convert]::ToUInt32($hex[$hex.Count-2].Groups[1].Value,16)
    [Convert]::ToUInt32($hex[$hex.Count-1].Groups[1].Value,16)
}
function Assert-BuildFile([string]$Path) {
    $file=Get-Item -LiteralPath $Path -Force
    if($file.PSIsContainer -or $file.FullName -ne $Path){throw 'Unexpected file'}
    if($file.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link'}
    for($entry=$file.Directory; $entry; $entry=$entry.Parent){
        if($entry.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link'}
    }
    if($Path -eq $setup -and (Get-FileHash -LiteralPath $Path).Hash -ne '4DF36CC517138360913AD1B8BE71BFA6D1941B6AD6B4150DC13CD551FB247367'){
        throw 'Epic temporary installer has changed.'
    }
    if($Path -eq $history -and $file.Length -ne 804){throw 'Build history has changed. Inspect locally first.'}
}
$setup='C:\Users\User\AppData\Local\Temp\EpicGamesLauncherSetup-U09.exe'
$history='C:\Users\Administrator\AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt'
$files=@($setup,$history | Where-Object {Test-Path -LiteralPath $_})
foreach($path in $files){Assert-BuildFile $path}
$old=@(Get-StandbyTimes)
"Sleep seconds before AC=$($old[0]) DC=$($old[1]). Target AC=0 DC=0."
"Remaining files from the build=$($files.Count)"
if(!$Apply){'Preview only. No changes.';return}
if(!$PSCmdlet.ShouldProcess('Offline Windows reference','Set sleep to Never and remove build installer and build history')){return}
foreach($flag in 'standby-timeout-ac','standby-timeout-dc'){
    & $power /change $flag 0
    if($LASTEXITCODE){throw "Failed to set $flag"}
}
$now=@(Get-StandbyTimes)
if($now[0] -ne 0 -or $now[1] -ne 0){throw 'Sleep readback failed'}
foreach($path in $files){
    Assert-BuildFile $path
    Remove-Item -LiteralPath $path -Force
    if(Test-Path -LiteralPath $path){throw 'Cleanup incomplete'}
}
'PASS Sleep Never AC and DC. Both build-only files absent.'
