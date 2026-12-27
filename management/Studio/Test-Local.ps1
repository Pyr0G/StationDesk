#Requires -Version 5.1
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Local.ps1"
. "$PSScriptRoot\..\Field\Notifications.ps1"

# No live enrollment, game client, WMI or station records needed.
function Assert-LocalResult($Pass,[string]$Case) {if (!$Pass) {throw "Local test failed for $Case"}}
if ([Environment]::MachineName -notmatch '^PC-(0[1-9]|1[0-5])$') {
    $blocked=$false
    try {Get-StudioLocalContext} catch {$blocked=$_.Exception.Message -like 'Open the station client*'}
    Assert-LocalResult $blocked 'host guard'
}
$ctxFixture=[pscustomobject]@{Host='PC-01';Admin=$false;Session='User'}
$linkFixture=[pscustomobject]@{Address='10.1.2.3';Mac='02-00-00-00-00-01'}
$records=@{}
$script:protectedReads=0
$script:sshd=[pscustomobject]@{Start=2;DelayedAutoStart=1}
function Get-StudioLocalContext {$ctxFixture}
function Get-StudioLocalNic {$linkFixture}
function Read-StudioLocalRecord($Name) {$script:protectedReads++;$records[$Name]}
function Get-StationServiceState4 {'Idle'}
function Test-Path {param($LiteralPath,$PathType,$ErrorAction) $script:protectedReads++;$false}
function Get-ItemProperty {
    [CmdletBinding()]param($LiteralPath,[string[]]$Name)
    if ($LiteralPath -like '*\Policies\System') {
        return [pscustomobject]@{EnableLUA=1;ConsentPromptBehaviorUser=3;PromptOnSecureDesktop=1}
    }
    if ($LiteralPath -ne 'HKLM:\SYSTEM\CurrentControlSet\Services\sshd' -or $Name) {throw 'Expected the entire sshd key.'}
    if ($null -eq $script:sshd) {throw [UnauthorizedAccessException]::new('Fixture read denied.')}
    $script:sshd
}
function Get-StudioPlayerSid {'S-1-5-21-1-2-3-1001'}
function Read-FieldNoticeValue($Sid,$Item) {[string]$Item.Value}
function Get-CimInstance {
    param($ClassName,$Filter,$Property,$OperationTimeoutSec)
    if ($ClassName -eq 'Win32_OperatingSystem') {
        return [pscustomobject]@{FreePhysicalMemory=10MB;LastBootUpTime=[datetime]::Now.AddSeconds(-500)}
    }
    [pscustomobject]@{PercentProcessorTime=11}
}
function Get-StudioSensors([switch]$Diagnostics) {
    $x=[pscustomobject]@{SteamState='Account active';RiotState='Running';EpicState='Files present'
        Cs2State='Running';FortniteState='Files present';ValorantState='Running';CpuTempC=58
        Gpu=32;TempC=46.5;GpuSource='NVIDIA SMI';TempSource='NVIDIA SMI'}
    if ($Diagnostics) {$x | Add-Member Diagnostics @(New-StudioSensorCheck Hardware PASS 'OK';Get-StudioPolicyChecks)}
    $x
}
function Get-StudioGames {[pscustomobject]@{Preset='Ready'}}
$a=Get-StudioLocal
Assert-LocalResult ($a.Ok -and $a.Host -eq 'PC-01' -and $a.Session -eq 'User' -and $a.Delayed -and
    $a.SshStartup -ceq 'Delayed automatic') 'status'
Assert-LocalResult ($null -eq $a.Enrolled -and $null -eq $a.CachedAnswer -and !$script:protectedReads) 'standard user boundaries'
Assert-LocalResult ($a.Cpu -eq 11 -and $a.Gpu -eq 32 -and $a.TempC -eq 46.5 -and $a.TempSource -eq 'NVIDIA SMI' -and
    $a.FreeRamGB -eq 10 -and $a.UptimeSec -ge 499) 'telemetry'
Assert-LocalResult ($a.Games -eq 'CS2, VALORANT' -and $a.Launchers -eq 'Steam, Riot' -and $a.GameInfo.Preset -eq 'Ready') 'games'
Assert-LocalResult ($a.Diagnostics.Count -eq 0 -and $a.CpuTempC -eq 58 -and $a.Address -eq $linkFixture.Address) 'polling'
$script:sshd=[pscustomobject]@{Start=2}
$a=Get-StudioLocal -Diagnostics
Assert-LocalResult ($a.SshStartup -ceq 'Automatic' -and !$a.Delayed -and $null -eq $a.Enrolled -and
    !($a.Diagnostics | Where-Object Name -like 'SSH*')) 'standard user sees startup mode without enrollment diagnostics'
Assert-LocalResult (!$script:protectedReads -and ($a.Diagnostics | Where-Object Name -eq UAC).Status -eq 'PASS' -and
    ($a.Diagnostics | Where-Object Name -eq 'User notifications').Status -eq 'PASS') 'standard user policy checks'
$ctxFixture.Admin=$true
$a=Get-StudioLocal -Diagnostics
Assert-LocalResult ($a.Enrolled -eq $false -and $a.CachedAnswer -eq $false -and $a.Diagnostics.Count -eq 3) 'unregistered'
$records.ManagementState=[pscustomobject]@{Host='PC-01';OperatorIP='10.1.2.2';OperatorWifiIP='10.1.2.4';Address='10.1.2.3';Mac=$linkFixture.Mac}
$records.StationIdentity=[pscustomobject]@{Host='PC-01';OperatorIP='10.1.2.2';Address='10.1.2.3';Mac=$linkFixture.Mac;Fingerprint='SHA256:'+('A'*43)}
$a=Get-StudioLocal -Diagnostics
Assert-LocalResult ($a.Enrolled -and $a.OperatorWifiIP -eq '10.1.2.4' -and $a.Fingerprint -eq $records.StationIdentity.Fingerprint) 'two management addresses'
function Assert-SshMode4($Fixture,[string]$Mode,[string]$Status,[string]$Case) {
    $script:sshd=$Fixture
    $result=Get-StudioLocal -Diagnostics
    $delayed=$Mode -ceq 'Delayed automatic'
    $name=if ($delayed) {'SSH delayed start'} else {'SSH startup'}
    $checks=@($result.Diagnostics | Where-Object Name -like 'SSH*')
    Assert-LocalResult ($result.Enrolled -and $result.SshStartup -ceq $Mode -and $result.Delayed -is [bool] -and
        $result.Delayed -eq $delayed) "SSH mode, $Case"
    Assert-LocalResult ($checks.Count -eq 1 -and $checks[0].Name -ceq $name -and $checks[0].Status -ceq $Status) "SSH diagnostic, $Case"
}
Assert-SshMode4 ([pscustomobject]@{Start=2}) 'Automatic' PASS 'absent DelayedAutoStart'
Assert-SshMode4 ([pscustomobject]@{Start=2;DelayedAutoStart=0}) 'Automatic' PASS 'DWORD zero'
Assert-SshMode4 ([pscustomobject]@{Start=2;DelayedAutoStart=1}) 'Delayed automatic' PASS 'DWORD one'
foreach ($invalid in 2,'1','0',$null) {
    Assert-SshMode4 ([pscustomobject]@{Start=2;DelayedAutoStart=$invalid}) 'Unknown' FAIL "bad delayed value [$invalid]"
}
foreach ($invalid in 3,4,'2') {
    Assert-SshMode4 ([pscustomobject]@{Start=$invalid;DelayedAutoStart=1}) 'Not automatic' FAIL "bad start value [$invalid]"
}
Assert-SshMode4 $null 'Unknown' FAIL 'registry read denied'
$script:sshd=[pscustomobject]@{Start=2;DelayedAutoStart=1}
$a=Get-StudioLocal
Assert-LocalResult ($a.Enrolled -and $a.Delayed -and !$a.Diagnostics.Count) 'enrolled polling without diagnostics'
$linkFixture.Address='10.1.2.5'
$records.ManagementState.PSObject.Properties.Remove('OperatorWifiIP')
$a=Get-StudioLocal -Diagnostics
Assert-LocalResult ($a.Enrolled -and !$a.OperatorWifiIP -and ($a.Diagnostics | Where-Object Name -eq Ethernet).Status -eq 'FAIL') 'address drift on single address enrollment'
$records.StationIdentity.Host='PC-02'
$a=Get-StudioLocal -Diagnostics
Assert-LocalResult ($null -eq $a.Enrolled -and !$a.Fingerprint -and $a.Diagnostics[-1].Name -eq 'Enrollment') 'mismatched identity'
'PASS Local client fixtures'
