#requires -Version 5.1
# Read-only post-boot checks. Run elevated after Finish, then as User on each cold start.
[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
function Require([bool]$Valid,[string]$Message){if(!$Valid){throw $Message}}
function Test-TimeoutPair([string]$Group,[string]$Setting){
    $values=(& "$env:SystemRoot\System32\powercfg.exe" /query SCHEME_CURRENT $Group $Setting) -join ' '
    $hex=[regex]::Matches($values,'(?i)0x([a-f0-9]{8})\b')
    Require ($LASTEXITCODE -eq 0 -and $hex.Count -ge 2) "Cannot read $Setting timeouts."
    $ac=[Convert]::ToUInt32($hex[$hex.Count-2].Groups[1].Value,16)
    $dc=[Convert]::ToUInt32($hex[$hex.Count-1].Groups[1].Value,16)
    "Timeout $Setting AC=$ac DC=$dc seconds"
    Require ($ac -eq 0 -and $dc -eq 0) "Unexpected $Setting timeout."
}
Require ($PSVersionTable.PSEdition -eq 'Desktop' -and [Environment]::Is64BitProcess -and
    $env:SystemDrive -eq 'C:' -and !(Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) 'Run in installed x64 Windows PowerShell.'
$hostInfo=Get-CimInstance Win32_ComputerSystem
Require ($env:COMPUTERNAME -eq $Seat -and $hostInfo.Name -eq $Seat -and !$hostInfo.PartOfDomain -and
    $hostInfo.Model -like '*VirtualBox*' -and $hostInfo.UserName -eq "$Seat\User") 'Unexpected lab computer or console session.'
$who=[Security.Principal.WindowsIdentity]::GetCurrent()
$admin=([Security.Principal.WindowsPrincipal]::new($who)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if($admin){
    Require ($who.User.Value.EndsWith('-500')) 'Elevate as the built-in Administrator.'
}else{
    Require ($who.Name -eq "$Seat\User" -and $who.Groups.Value -notcontains 'S-1-5-32-544') 'Expected the standard User session.'
}
$root='C:\Program Files\Station Maintenance'
& "$root\10-Accounts.ps1" -Check
& "$root\11-Restrictions.ps1" -Mode Verify -Tools Standard
$win='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Require ((Get-ItemPropertyValue $win DefaultDomainName) -eq $Seat) 'Unexpected default logon domain.'
"Sign-in domain $Seat, counter $(Get-ItemPropertyValue $win AutoLogonCount)"
Test-TimeoutPair SUB_SLEEP STANDBYIDLE
Test-TimeoutPair SUB_VIDEO VIDEOIDLE
if($admin){
    Require (Confirm-SecureBootUEFI) 'Secure Boot is disabled.'
    $system=Get-Partition -DriveLetter C
    $partitions=@(Get-Partition -DiskNumber $system.DiskNumber | Sort-Object PartitionNumber)
    $types=@('c12a7328-f81f-11d2-ba4b-00a0c93ec93b','e3c9e316-0b5c-4db8-817d-f92df00215ae',
             'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7','de94bba4-06d1-4d40-a16a-bfd50179d6ac')
    Require ($system.PartitionNumber -eq 3 -and $partitions.Count -eq 4) 'Unexpected lab disk layout.'
    for($i=0;$i -lt 4;$i++){
        Require (([string]$partitions[$i].GptType).Trim('{}') -eq $types[$i]) 'Unexpected GPT type.'
    }
    $re=(& "$env:SystemRoot\System32\reagentc.exe" /info) -join ' '
    $location='harddisk'+$system.DiskNumber+'\partition4\Recovery\WindowsRE'
    Require ($LASTEXITCODE -eq 0 -and $re -like "*$location*" -and $re -match '(?i)\b(Enabled|W\u0142\u0105czon[ey])\b') 'Check Windows RE manually with reagentc /info.'
    "PASS Secure Boot and Windows RE on $location"
    if(Test-Path -LiteralPath 'C:\Windows\Panther\unattend.xml'){'REVIEW Cached setup answer remains. Follow the Stage 10 guide.'}
    'PASS Elevated lab checks'
}else{
    'PASS Standard User session checks. Elevated checks are separate.'
}
