#requires -Version 5.1
# Read-only checks after Finish-Accounts.cmd. Run locally on the User desktop.
# Elevate as the built-in Administrator once, then repeat as User after each cold start.
[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
function Require([bool]$Valid,[string]$Message){
    if(!$Valid){throw $Message}
}

function Test-MaintenanceFiles([string]$Folder,[bool]$Elevated){
    # Installed copies from 13-PreCapture/Reference.sha256, including the in-image Stage 10 script.
    $expected=[ordered]@{
        '12-Actions.ps1' = 'BB095B4930B37D25C757AC86544EA7F84B2345D5D28E62569B05A2D7C5297E8D'
        '12-Management.ps1' = 'CA16E2A8909401D7F4DD07C898EA4389B1A8FC4EFAC7CC3062A1E3B1470396F8'
        '12-Player.ps1' = '24E1B7AF0DE7DAA471D539FC5E9FCF4897423D7EF42F549B755B9EF0D9786B7D'
        '12-Station.cmd' = '33C05E4C30AD6920084F83DA753C1883F91BC293756231A30EEC59143157613D'
        '12-Station.ps1' = '5A4A8CA225F1AA07BFB579A1A0D1BFED9F3CBB13EE8873CD76654C1FEC9350C5'
        '11-Restrictions.ps1' = 'C8B7326F9CA89D6920B8DAC21F5D017CBA96C26AC73BFB49D374A7DDD5EB1F4C'
        'Finish-Accounts.cmd' = 'C3008EE463DCBEFAE52CF9E51EA9B89B0D7319C1A678560B111AE10D38A707D5'
        '10-Accounts.ps1' = '3F3AC341A06D5C742E57ECBE2421F3BD844E85C3050AA416DB117B8013DFAD55'
    }
    foreach($path in @('C:\Program Files',$Folder)){
        $dir=Get-Item -LiteralPath $path -Force
        Require ($dir.PSIsContainer -and !($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected maintenance path.'
    }
    # Stage 12 deliberately makes its preparation script private to Administrators and SYSTEM.
    $names=if($Elevated){$expected.Keys}else{'10-Accounts.ps1','11-Restrictions.ps1'}
    foreach($name in $names){
        $item=Get-Item -LiteralPath (Join-Path $Folder $name) -Force
        Require (!$item.PSIsContainer -and !($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) "Unexpected file type for $name."
        Require ((Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash -eq $expected[$name]) "Unexpected installed version of $name."
    }
    "PASS $($names.Count) installed maintenance files match Stage 13."
}

function Test-TimeoutPair([string]$Group,[string]$Setting){
    $values=(& "$env:SystemRoot\System32\powercfg.exe" /query SCHEME_CURRENT $Group $Setting) -join ' '
    $hex=[regex]::Matches($values,'(?i)0x([a-f0-9]{8})\b')
    Require ($LASTEXITCODE -eq 0 -and $hex.Count -ge 2) "Cannot read $Setting timeouts."
    $ac=[Convert]::ToUInt32($hex[$hex.Count-2].Groups[1].Value,16)
    $dc=[Convert]::ToUInt32($hex[$hex.Count-1].Groups[1].Value,16)
    Require ($ac -eq 0 -and $dc -eq 0) "Unexpected $Setting timeout (AC=$ac, DC=$dc seconds)."
    "PASS $Setting AC=0 DC=0 seconds."
}

function Test-RecoveryStatus([string[]]$Lines,[uint32]$DiskNumber){
    $location='\\?\GLOBALROOT\device\harddisk'+$DiskNumber+'\partition4\Recovery\WindowsRE'
    $paths=@($Lines | Where-Object {$_ -match (':\s*'+[regex]::Escape($location)+'\s*$')})
    $enabled=@($Lines | Where-Object {$_ -match ':\s*(Enabled|W\u0142\u0105czon[ey])\s*$'})
    Require ($paths.Count -eq 1 -and $enabled.Count -eq 1) 'Check the Windows RE status and path with reagentc /info.'
    "PASS Windows RE enabled on $location."
}

function Test-StationFirmware {
    Require (Confirm-SecureBootUEFI) 'Secure Boot is disabled.'
    $system=Get-Partition -DriveLetter C
    $disk=Get-Disk -Number $system.DiskNumber
    Require ($disk.PartitionStyle -eq 'GPT' -and $disk.IsBoot -and $disk.IsSystem) 'Check that Windows and its EFI system partition share the same GPT disk.'
    $parts=@(Get-Partition -DiskNumber $system.DiskNumber | Sort-Object PartitionNumber)
    $types=@('c12a7328-f81f-11d2-ba4b-00a0c93ec93b','e3c9e316-0b5c-4db8-817d-f92df00215ae',
             'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7','de94bba4-06d1-4d40-a16a-bfd50179d6ac')
    Require ($system.PartitionNumber -eq 3 -and $parts.Count -eq 4) 'Unexpected station partition layout.'
    for($i=0;$i -lt 4;$i++){
        Require ($parts[$i].PartitionNumber -eq $i+1 -and ([string]$parts[$i].GptType).Trim('{}') -eq $types[$i]) 'Unexpected partition number or GPT type.'
    }
    Require (!$parts[3].DriveLetter -or [int][char]$parts[3].DriveLetter -eq 0) 'The recovery partition has a drive letter.'
    'PASS Secure Boot and UEFI partition layout.'
    $lines=@(& "$env:SystemRoot\System32\reagentc.exe" /info)
    Require ($LASTEXITCODE -eq 0) 'Cannot query Windows RE with reagentc /info.'
    Test-RecoveryStatus $lines $system.DiskNumber
}

try {
    Require ($PSVersionTable.PSEdition -eq 'Desktop' -and [Environment]::Is64BitProcess -and
        $env:SystemDrive -eq 'C:' -and $env:SystemRoot -eq 'C:\Windows' -and
        !(Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) 'Run in installed x64 Windows PowerShell.'
    $root='C:\Program Files\Station Maintenance'
    Require ($PSScriptRoot -eq $root) 'Run the installed copy from C:\Program Files\Station Maintenance.'
    $hostInfo=Get-CimInstance Win32_ComputerSystem
    Require ($env:COMPUTERNAME -eq $Seat -and $hostInfo.Name -eq $Seat -and !$hostInfo.PartOfDomain -and
        $hostInfo.UserName -eq "$Seat\User") 'Check the assigned seat and the active local User desktop.'
    $who=[Security.Principal.WindowsIdentity]::GetCurrent()
    $admin=([Security.Principal.WindowsPrincipal]::new($who)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if($admin){
        Require ($who.User.Value.EndsWith('-500')) 'Elevate as the built-in Administrator.'
        $player=Get-LocalUser -Name User
        Require (Test-Path -LiteralPath "Registry::HKEY_USERS\$($player.SID.Value)") 'The player profile must already be loaded.'
    }else{
        Require ($who.Name -eq "$Seat\User" -and $who.Groups.Value -notcontains 'S-1-5-32-544') 'Expected the standard User session.'
    }
    Test-MaintenanceFiles $root $admin
    & "$root\10-Accounts.ps1" -Check
    & "$root\11-Restrictions.ps1" -Mode Verify -Tools Standard
    $win='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    Require ((Get-ItemPropertyValue $win DefaultDomainName) -eq $Seat) 'Unexpected default logon domain.'
    $counter=Get-ItemPropertyValue $win AutoLogonCount
    Require ($counter -gt 0) 'Automatic sign-in counter exhausted.'
    "PASS Local sign-in domain $Seat, counter $counter."
    Test-TimeoutPair SUB_SLEEP STANDBYIDLE
    Test-TimeoutPair SUB_VIDEO VIDEOIDLE
    if($admin){
        Test-StationFirmware
        Require (!(Test-Path -LiteralPath 'C:\Windows\Panther\unattend.xml')) 'Cached setup answer remains. Follow Stage 10 cleanup instructions and repeat the check.'
        'PASS Elevated station checks. Verify two responsive automatic cold starts separately.'
    }else{
        'PASS Standard User session checks. Elevated verification is still required separately.'
    }
} catch {
    throw "REVIEW Station check stopped. $($_.Exception.Message)"
}
