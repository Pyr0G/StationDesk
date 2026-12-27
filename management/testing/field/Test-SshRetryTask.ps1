#Requires -Version 5.1
$ErrorActionPreference='Stop'
# Load the in-memory New-ScheduledTask* constructors before defining the mocks,
# so module autoloading cannot replace a mock during registration.
Import-Module ScheduledTasks -ErrorAction Stop
$fixture=@{Task=$null;Writes=0;Deletes=0;Core='C:\Program Files\StationDesk\Station\12-Management.ps1'}
function Get-FieldCore {return $fixture.Core}
function Get-ScheduledTask($TaskPath,$ErrorAction) {
    if ($TaskPath -or $ErrorAction -ne 'Stop'){throw 'Unexpected task lookup'}
    if ($fixture.Task){return $fixture.Task}
}
function Register-ScheduledTask($TaskName,$TaskPath,$Description,$Action,$Trigger,$Settings,$Principal,$ErrorAction,[switch]$Force) {
    $fixture.Writes++
    if ($Force -or $fixture.Task -or $ErrorAction -ne 'Stop'){throw 'Unexpected task replacement'}
    if (!$fixture.DropWrite){
        $fixture.Task=[pscustomobject]@{
            TaskName=$TaskName;TaskPath=$TaskPath;Description=$Description
            Actions=@($Action);Triggers=@($Trigger);Settings=$Settings;Principal=$Principal
        }
    }
}
function Unregister-ScheduledTask($InputObject,[switch]$Confirm,$ErrorAction) {
    $fixture.Deletes++
    if (!$PSBoundParameters.ContainsKey('Confirm') -or $Confirm -or $ErrorAction -ne 'Stop' -or
        ![object]::ReferenceEquals($InputObject,$fixture.Task)){throw 'Unexpected task removal'}
    if (!$fixture.DropDelete){$fixture.Task=$null}
}
foreach ($name in 'Get-ScheduledTask','Register-ScheduledTask','Unregister-ScheduledTask'){
    if ((Get-Command $name).ScriptBlock.File -cne $PSCommandPath){throw "Missing fixture for $name"}
}

# Never execute the station entry point. Load only these four function definitions.
$file=(Resolve-Path -LiteralPath "$PSScriptRoot\..\..\Field\Station.ps1").Path
$tokens=$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors){throw $errors}
foreach ($name in 'Get-FieldRetryArguments','Get-FieldSshRetry','Set-FieldSshRetry','Remove-FieldSshRetry'){
    $def=@($ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq $name
    })
    if ($def.Count -ne 1){throw "Expected one top-level $name function"}
    . ([scriptblock]::Create($def[0].Extent.Text))
}
function Reject-Task([scriptblock]$Call,[string]$Expected='Unexpected task *') {
    try {$null=& $Call} catch {
        if ($_.Exception.Message -notlike $Expected){throw}
        return
    }
    throw "Expected refusal for $Call"
}
$pin='SHA256:'+('A'*43)
$other='SHA256:'+('a'*43)
Reject-Task {Set-FieldSshRetry PC-00 $pin} 'Invalid SSH retry seat*'
Reject-Task {Set-FieldSshRetry PC-01 "$pin -Other"} 'Invalid SSH retry fingerprint*'
$installed=$fixture.Core
$fixture.Core='D:\StationDesk\Station\12-Management.ps1'
Reject-Task {Set-FieldSshRetry PC-01 $pin} 'Use the installed*'
$fixture.Core=$installed
if ($fixture.Writes -or $fixture.Deletes){throw 'Invalid input changed tasks'}
'PASS seat, fingerprint and installed path validation'

Set-FieldSshRetry PC-01 $pin
$fixture.Task.Triggers[0].Delay='PT0S'
Set-FieldSshRetry PC-01 $pin
$t=Get-FieldSshRetry PC-01 $pin
if ($fixture.Writes -ne 1 -or $t.TaskName -cne 'StationDesk-SSH-Boot-PC-01' -or
    $t.Actions[0].Arguments -cne ('-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$installed+'" -Mode BootRetry -ExpectedFingerprint '+$pin)){
    throw 'Wrong task action or duplicate registration'
}
Remove-FieldSshRetry PC-02 $pin
Reject-Task {Set-FieldSshRetry PC-01 $other}
Reject-Task {Remove-FieldSshRetry PC-01 $other}
if ($fixture.Writes -ne 1 -or $fixture.Deletes){throw 'Attempted to change another enrollment'}
Remove-FieldSshRetry PC-01 $pin
Remove-FieldSshRetry PC-01 $pin
if ($fixture.Deletes -ne 1 -or $fixture.Task){throw 'Task cleanup was not idempotent'}
'PASS one registration, case-sensitive enrollment pin, unrelated seat and idempotent cleanup'

$fixture.DropWrite=$true
Reject-Task {Set-FieldSshRetry PC-01 $pin} '*not saved*'
$fixture.DropWrite=$false
Set-FieldSshRetry PC-01 $pin
$fixture.DropDelete=$true
Reject-Task {Remove-FieldSshRetry PC-01 $pin} 'Check the SSH boot retry task*'
$fixture.DropDelete=$false
Remove-FieldSshRetry PC-01
if ($fixture.Task){throw 'Verified post-withdrawal cleanup failed'}
'PASS missing write and delete readback, cleanup after enrollment removal'

function Test-ForeignTask([string]$Case,[scriptblock]$Change) {
    $fixture.Task=$null
    Set-FieldSshRetry PC-01 $pin
    $t=$fixture.Task
    & $Change
    $writes=$fixture.Writes
    $deletes=$fixture.Deletes
    try {
        Reject-Task {Set-FieldSshRetry PC-01 $pin}
        Reject-Task {Remove-FieldSshRetry PC-01}
    } catch {throw "$Case. $($_.Exception.Message)"}
    if ($writes -ne $fixture.Writes -or $deletes -ne $fixture.Deletes){throw "Foreign task modified for $Case"}
    "PASS refuse $Case"
}
Test-ForeignTask 'unrelated description' {$t.Description='Other task'}
Test-ForeignTask 'other principal' {$t.Principal.UserId='S-1-5-19'}
Test-ForeignTask 'lower privilege' {$t.Principal.RunLevel='Limited'}
Test-ForeignTask 'foreign executable' {$t.Actions[0].Execute='example.exe'}
Test-ForeignTask 'custom working directory' {$t.Actions[0].WorkingDirectory='D:\'}
Test-ForeignTask 'different arguments' {$t.Actions[0].Arguments='-NoExit '+$t.Actions[0].Arguments}
Test-ForeignTask 'extra action' {$t.Actions+=@($t.Actions[0])}
Test-ForeignTask 'extra trigger' {$t.Triggers+=@($t.Triggers[0])}
Test-ForeignTask 'logon trigger' {$t.Triggers=@(New-ScheduledTaskTrigger -AtLogOn)}
Test-ForeignTask 'boot delay' {$t.Triggers[0].Delay='PT1M'}
Test-ForeignTask 'future start boundary' {$t.Triggers[0].StartBoundary='2045-01-01T00:00:00'}
Test-ForeignTask 'expired end boundary' {$t.Triggers[0].EndBoundary='2020-01-01T00:00:00'}
Test-ForeignTask 'disabled task' {$t.Settings.Enabled=$false}
Test-ForeignTask 'on-demand start' {$t.Settings.AllowDemandStart=$true}
Test-ForeignTask 'catch-up start' {$t.Settings.StartWhenAvailable=$true}
Test-ForeignTask 'battery start restriction' {$t.Settings.DisallowStartIfOnBatteries=$true}
Test-ForeignTask 'battery stop condition' {$t.Settings.StopIfGoingOnBatteries=$true}
Test-ForeignTask 'scheduler restarts' {$t.Settings.RestartCount=3}
Test-ForeignTask 'concurrent runs' {$t.Settings.MultipleInstances='Parallel'}
Test-ForeignTask 'unbounded execution' {$t.Settings.ExecutionTimeLimit='PT0S'}
