#Requires -Version 5.1
$ErrorActionPreference='Stop'
# Extract only the retry policy. Mock all service, event, file, network and sleep calls.
$file=(Resolve-Path -LiteralPath "$PSScriptRoot\..\..\Station\12-Management.ps1").Path
$tokens=$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors){throw $errors}
$policy=@($ast.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq 'Invoke-StationBootRetry'
})
if ($policy.Count -ne 1){throw 'Expected one top-level Invoke-StationBootRetry function.'}
$hostFile='fixture-host'
$pin='SHA256:'+('A'*43)
function Get-EnrollmentState {
    if ($f.Withdrawn){throw 'No enrollment'}
    return $f.Station.PSObject.Copy()
}
function Read-PublicKey($Path) {
    if ($Path -cne "$hostFile.pub"){throw 'Unexpected host key path'}
    return [pscustomobject]@{Fingerprint=$f.Key}
}
function Get-StationNetwork($Alias,$Operator) {
    if ($Alias -cne 'Ethernet' -or $Operator -cne '10.77.40.10'){throw 'Unexpected network query'}
    if ($f.Age -lt $f.ReadyAt){throw 'Address not ready'}
    return $f.Nic
}
function Get-CimInstance($ClassName,$Filter,$OperationTimeoutSec) {
    if ($ClassName -ne 'Win32_Service' -or $Filter -ne "Name='sshd'"){throw 'Unexpected service query'}
    return $f.Service.PSObject.Copy()
}
function Get-StationBootAge {return $f.Age}
function Test-StationBindError($State) {return $f.BindError}
function Assert-EnrollmentFiles($State) {
    if ($f.BadConfig){throw 'Untrusted configuration'}
    $f.Verified=$true
    if ($f.OnVerify){& $f.OnVerify}
}
function Get-NetTCPConnection($LocalPort,$State,$ErrorAction) {
    if ($State -ne 'Listen' -or ($null -ne $LocalPort -and $LocalPort -ne 22)){throw 'Unexpected socket query'}
    if ($f.Occupied){return [pscustomobject]@{LocalPort=22;State='Listen';OwningProcess=911}}
}
function Start-Service($Name) {
    $f.Starts++
    if ($Name -cne 'sshd' -or !$f.Verified -or $f.Age -lt $f.ReadyAt){throw 'Unexpected start'}
    if ($f.StartFails){throw 'Simulated startup failure'}
    $f.Service.State='Running'
    $f.Service.ProcessId=123
}
function Get-Service($Name) {
    if ($Name -cne 'sshd'){throw 'Unexpected service'}
    $mock=[pscustomobject]@{}
    $mock | Add-Member -MemberType ScriptMethod -Name WaitForStatus -Value {
        param($Status,$Timeout)
        if ($Status -ne 'Running' -or $Timeout.TotalSeconds -le 0){throw 'Expected a bounded wait for Running'}
    }
    return $mock
}
function Assert-StationListener($State) {
    $f.ListenerChecks++
    if ($f.BadListener){throw 'Unexpected listener'}
}
function Start-Sleep($Seconds) {
    $f.Age+=$Seconds
    $f.Sleeps++
    if ($f.Sleeps -gt 4){throw 'Fixture sleep limit'}
    if ($f.OnSleep){& $f.OnSleep}
}

# Reject new or dynamic external calls before loading the fixture. The only
# pipeline command used directly by the policy is Where-Object.
$commands=$policy[0].FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)
foreach ($cmd in $commands){
    $name=$cmd.GetCommandName()
    if ($name -eq 'Where-Object'){continue}
    if (!$name -or $name -notin 'Get-EnrollmentState','Get-StationNetwork','Get-StationBootAge','Read-PublicKey',
        'Test-StationBindError','Get-CimInstance','Get-NetTCPConnection','Get-Service','Start-Service',
        'Start-Sleep','Assert-EnrollmentFiles','Assert-StationListener' -or !(Test-Path -LiteralPath "Function:\$name")){
        throw "Unmocked boot policy command: $name"
    }
}
. ([scriptblock]::Create($policy[0].Extent.Text))

function Test-BootRetryCase([string]$Case,[scriptblock]$Arrange,[int]$Starts=0,[string]$Failure='',
                            [int]$Checks=$Starts,[int]$Sleeps=-1) {
    $f=@{
        Station=[pscustomobject]@{Version=1;Host=$env:COMPUTERNAME;Mac='AA-BB-CC-DD-EE-FF';Address='10.77.40.101'
            Alias='Ethernet';OperatorIP='10.77.40.10';OperatorWifiIP=''}
        Nic=[pscustomobject]@{Mac='AA-BB-CC-DD-EE-FF';Address='10.77.40.101';Alias='Ethernet'}
        Service=[pscustomobject]@{State='Stopped';StartMode='Auto';DelayedAutoStart=$false;ExitCode=1;ProcessId=0}
        Age=18;ReadyAt=0;Key=$pin;Requested=$pin;Starts=0;Sleeps=0;ListenerChecks=0
    }
    & $Arrange
    $errorText=''
    try {$null=Invoke-StationBootRetry $f.Requested} catch {$errorText=$_.Exception.Message}
    if ($f.Starts -ne $Starts -or $f.ListenerChecks -ne $Checks -or $errorText -notlike $Failure -or
        ($Sleeps -ge 0 -and $f.Sleeps -ne $Sleeps)){
        throw "$Case failed. Starts=$($f.Starts) checks=$($f.ListenerChecks) sleeps=$($f.Sleeps) error=$errorText"
    }
    "PASS $Case"
}

Test-BootRetryCase 'normal startup already listening' {$f.Service.State='Running';$f.Occupied=$true} -Sleeps 0
Test-BootRetryCase 'late DHCP then one verified start' {$f.ReadyAt=22} -Starts 1 -Sleeps 2
Test-BootRetryCase 'clean stop without boot bind error' {$f.Service.ExitCode=0} -Sleeps 0
Test-BootRetryCase 'zero exit with boot bind error' {$f.Service.ExitCode=0;$f.BindError=$true} -Starts 1
Test-BootRetryCase 'service starts while waiting for address' {
    $f.ReadyAt=22
    $f.OnSleep={$f.Service.State='Running';$f.Occupied=$true}
} -Sleeps 1
Test-BootRetryCase 'bad retry identity' {$f.Requested='bad'} -Failure 'Invalid retry identity*'
Test-BootRetryCase 'stale task from a prior enrollment' {$f.Key='SHA256:'+('B'*43)} -Failure '*different enrollment*'
Test-BootRetryCase 'wrong seat' {$f.Station.Host='other-seat'} -Failure '*different enrollment*'
Test-BootRetryCase 'withdrawn' {$f.Withdrawn=$true} -Failure 'No enrollment'
Test-BootRetryCase 'expired boot window' {$f.Age=120} -Sleeps 0
Test-BootRetryCase 'negative boot time' {$f.Age=-1} -Sleeps 0
Test-BootRetryCase 'manual service' {$f.Service.StartMode='Manual'} -Sleeps 0
Test-BootRetryCase 'disabled service' {$f.Service.StartMode='Disabled'} -Sleeps 0
Test-BootRetryCase 'delayed service' {$f.Service.DelayedAutoStart=$true} -Sleeps 0
Test-BootRetryCase 'unknown delayed state' {$f.Service.DelayedAutoStart=$null} -Sleeps 0
Test-BootRetryCase 'changed address' {$f.Nic.Address='10.77.40.102'} -Failure 'Fixture sleep limit'
Test-BootRetryCase 'changed adapter' {$f.Nic.Mac='AA-BB-CC-DD-EE-00'} -Failure 'Fixture sleep limit'
Test-BootRetryCase 'untrusted configuration' {$f.BadConfig=$true} -Failure 'Untrusted configuration'
Test-BootRetryCase 'port conflict' {$f.Occupied=$true} -Failure 'TCP 22*'
Test-BootRetryCase 'withdrawn during verification' {$f.OnVerify={$f.Withdrawn=$true}} -Failure 'No enrollment'
Test-BootRetryCase 'key changed during verification' {$f.OnVerify={$f.Key='stale'}} -Failure '*changed during boot*'
Test-BootRetryCase 'operator changed during verification' {$f.OnVerify={$f.Station.OperatorIP='10.77.40.11'}} -Failure '*changed during boot*'
Test-BootRetryCase 'Wi-Fi changed during verification' {$f.OnVerify={$f.Station.OperatorWifiIP='10.77.40.12'}} -Failure '*changed during boot*'
Test-BootRetryCase 'service stopped cleanly during verification' {$f.OnVerify={$f.Service.ExitCode=0}}
Test-BootRetryCase 'service disabled during verification' {$f.OnVerify={$f.Service.StartMode='Disabled'}}
Test-BootRetryCase 'new listener startup during verification' {$f.OnVerify={$f.Service.State='Running'}}
Test-BootRetryCase 'failed retry never repeated' {$f.StartFails=$true} -Starts 1 -Checks 0 -Failure 'Simulated startup failure'
Test-BootRetryCase 'wrong listener after retry' {$f.BadListener=$true} -Starts 1 -Failure 'Unexpected listener'
