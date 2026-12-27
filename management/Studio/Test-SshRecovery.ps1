#Requires -Version 5.1
# Synthetic records only. No live service or event log is required.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Sensors.ps1"
function Assert-Recovery4([bool]$Condition,[string]$Label) {
    if (!$Condition) {throw "FAIL $Label"}
    "PASS $Label"
}

$fixture=@{Address='10.1.1.20';Clock=[datetime]::UtcNow.AddHours(-2);Count=4}
function New-TestEvent4($Seconds,$Id,$Payload,$Source=101) {
    [pscustomobject]@{
        ProviderName='OpenSSH';ProcessId=$Source;Id=$Id;Level=$Id
        Properties=@([pscustomobject]@{Value='sshd'},[pscustomobject]@{Value=$Payload})
        TimeCreated=$fixture.Clock.AddSeconds($Seconds)
    }
}
function Reset-History4 {
    $fixture.Count=4
    $fixture.Address='10.1.1.20'
    $fixture.Failed=$false
    $fixture.Events=@{
        System=@((New-TestEvent4 0 12 ''),(New-TestEvent4 900 12 ''),(New-TestEvent4 2700 12 ''))
        'OpenSSH/Admin'=@(
            New-TestEvent4 5 2 'error: Bind to port 22 on 10.1.1.20 failed: Unknown error.'
            New-TestEvent4 5.001 1 'fatal: Cannot bind any address.'
            New-TestEvent4 2711 2 'error: Bind to port 22 on 10.1.1.20 failed: Unknown error.' 201
            New-TestEvent4 2711.001 1 'fatal: Cannot bind any address.' 201
        )
        'OpenSSH/Operational'=@(
            New-TestEvent4 22 4 'Server listening on 10.1.1.20 port 22.' 102
            New-TestEvent4 906 4 'Server listening on 10.1.1.20 port 22.' 103
            New-TestEvent4 2727 4 'Server listening on 10.1.1.20 port 22.' 202
        )
    }
}
function Get-CimInstance($ClassName,$Filter,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction) {
    switch ($ClassName) {
        MSFT_NetTCPConnection {
            if ($Filter -ne 'LocalPort=22 AND State=2') {throw 'Expected port 22 listener filter.'}
            return $fixture.Sockets
        }
        Win32_Service {
            if ($Filter -eq "Name='sshd'") {return $fixture.Service}
            foreach ($name in 'sshd','Schedule','MpsSvc','TermService') {[pscustomobject]@{Name=$name;State='Running'}}
        }
        MSFT_NetAdapter {[pscustomobject]@{ReceiveLinkSpeed=1e9;TransmitLinkSpeed=1e9}}
        default {throw 'Unexpected hardware query.'}
    }
}
$fixture.Service=[pscustomobject]@{State='Running';ProcessId=123}
$socket=[pscustomobject]@{LocalAddress='10.1.1.20';OwningProcess=124}
$fixture.Sockets=@($socket)
Assert-Recovery4 (!(Get-StudioSshListener4)) 'port owned by wrong process'
$socket.OwningProcess=123
$fixture.Sockets=@($socket,$socket)
Assert-Recovery4 (!(Get-StudioSshListener4)) 'ambiguous listeners'
$fixture.Sockets=@($socket)
$socket.LocalAddress='0.0.0.0'
Assert-Recovery4 (!(Get-StudioSshListener4)) 'wildcard listener'
$socket.LocalAddress='10.1.1.20'
$fixture.Service.State='Stopped'
Assert-Recovery4 (!(Get-StudioSshListener4)) 'stopped service'

function Get-StudioSshListener4 {return $fixture.Address}
function Read-StudioSshEvents4($Log,$Address) {
    if ($fixture.Failed) {throw 'Private event log detail'}
    foreach ($event in $fixture.Events[$Log]) {
        $kind=if ($Log -eq 'System') {'Boot'} else {Get-StudioSshEventKind4 $event $Address}
        [pscustomobject]@{Kind=$kind;At=$event.TimeCreated;Source=$event.ProcessId}
    }
}
function Get-StudioLogCount($Log) {if ($Log -eq 'System') {return 1};return $fixture.Count}
function Read-StudioRecoveryInfo {return $true}
function Get-StudioChromeVersion {return '1.2.3.4'}
function Test-Path($LiteralPath,$ErrorAction) {return $false}
function Get-FixtureCheck4 {
    Get-StudioOperationsChecks | Where-Object Name -eq 'SSH errors and critical events'
}
Reset-History4
$check=Get-FixtureCheck4
Assert-Recovery4 ($check.Status -eq 'PASS' -and $check.Detail -like '4 in OpenSSH/Admin*recovered*' -and
    $check.Detail -notmatch '10\.1\.1|Unknown error|sshd:') 'two proven boot recoveries and a normal boot, sanitized count'
Assert-Recovery4 ((Get-StudioOperationsChecks | Where-Object Name -eq 'Windows critical events').Status -eq 'REVIEW') 'independent System warning'
$fixture.Count=0
Assert-Recovery4 ((Get-FixtureCheck4).Status -eq 'PASS') 'zero errors'
$fixture.Count=50
$check=Get-FixtureCheck4
Assert-Recovery4 ($check.Status -eq 'REVIEW' -and $check.Detail -like '50+ in*') 'overflow remains review'
$fixture.Count=4
$fixture.Failed=$true
$check=Get-FixtureCheck4
Assert-Recovery4 ($check.Status -eq 'REVIEW' -and $check.Detail -like '4 in*' -and $check.Detail -notmatch 'Private') 'unavailable evidence retains count without details'

$cases=[ordered]@{
    'no current listener'={$fixture.Address=$null}
    'unmatched address'={$fixture.Address='10.1.1.21'}
    'new error after count'={$fixture.Count=2}
    'unpaired event'={$fixture.Count=3}
    'mixed errors'={$admin[0].Properties[1].Value='error: unrelated event'}
    'unknown sender'={$admin[2].Properties[0].Value='other'}
    'different process'={$admin[3].ProcessId=410}
    'different provider'={$admin[2].ProviderName='Other'}
    'different level'={$admin[2].Level=1}
    'fatal outside pair'={$admin[3].TimeCreated=$admin[3].TimeCreated.AddSeconds(3)}
    'missing boot evidence'={$fixture.Events.System=@()}
    'boot started after failure'={$fixture.Events.System[0].TimeCreated=$fixture.Clock.AddSeconds(6)}
    'next boot before listener'={$fixture.Events.System[1].TimeCreated=$fixture.Clock.AddSeconds(10)}
    'earlier listener'={$oper[0].TimeCreated=$fixture.Clock.AddSeconds(4)}
    'late recovery'={$oper[0].TimeCreated=$fixture.Clock.AddSeconds(121)}
    'wrong port'={$oper[2].Properties[1].Value='Server listening on 10.1.1.20 port 2222.'}
    'missing last recovery'={$fixture.Events['OpenSSH/Operational']=@($oper[0],$oper[1])}
    'ambiguous recovery'={$fixture.Events['OpenSSH/Operational']+=$oper[0]}
}
foreach($label in $cases.Keys) {
    Reset-History4
    $admin=$fixture.Events['OpenSSH/Admin']
    $oper=$fixture.Events['OpenSSH/Operational']
    & $cases[$label]
    Assert-Recovery4 ((Get-FixtureCheck4).Status -eq 'REVIEW') $label
}
