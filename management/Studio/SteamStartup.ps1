#Requires -Version 5.1
# Windows User startup only. The official Steam preference takes precedence.
param([switch]$VideoOnly)
$ErrorActionPreference='Stop'
function Get-StartupCommandBytes4 {
    $cmd='@echo off'+"`r`n"+'"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk\Studio\SteamStartup.ps1"'+"`r`n"
    return ,([Text.Encoding]::ASCII.GetBytes($cmd))
}
function Get-StartupValue4([Microsoft.Win32.RegistryKey]$Hive,[string]$Path,[string]$Name) {
    # Windows PowerShell 5.1 can throw on a missing value even with SilentlyContinue.
    $key=$Hive.OpenSubKey($Path,$false)
    if ($null -eq $key){return $null}
    try {
        return $key.GetValue($Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    } finally {$key.Dispose()}
}
function Test-SteamRun4 {
    foreach ($hive in [Microsoft.Win32.Registry]::CurrentUser,[Microsoft.Win32.Registry]::LocalMachine){
        if (Get-StartupValue4 $hive 'Software\Microsoft\Windows\CurrentVersion\Run' 'Steam'){return $true}
    }
    return $false
}
function New-VideoWatcherStart4 {
    # A hidden window alone still inherits the Startup CMD's terminal. Give the
    # bounded video check its own console-free process in the same User session.
    $start=[Diagnostics.ProcessStartInfo]::new()
    $start.FileName=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $start.Arguments='-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk\Studio\SteamStartup.ps1" -VideoOnly'
    $start.WorkingDirectory=[Environment]::SystemDirectory
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.WindowStyle=[Diagnostics.ProcessWindowStyle]::Hidden
    return $start
}
if ($MyInvocation.InvocationName -eq '.'){return}
if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio'){throw 'Use the installed startup helper.'}
. "$PSScriptRoot\..\SeatGames\Games.ps1"
$null=Assert-SeatGamesUser
# Preferences imports this script again, so decide the role before loading it.
$watchHere=[bool]$VideoOnly
if (!$watchHere -and !(Test-SteamRun4)){Start-SeatSteam}
. "$PSScriptRoot\Sensors.ps1"
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Preferences.ps1"
if ((Get-Default4) -ne 'StationDesk'){return}
if ($watchHere){Watch-FirstVideo4;return}
$watcher=[Diagnostics.Process]::Start((New-VideoWatcherStart4))
$watcher.Dispose()
