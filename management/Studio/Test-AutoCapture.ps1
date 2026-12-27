#Requires -Version 5.1
# No live scheduler, processes, logs, network or elevation prompts.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Sensors.ps1"
function Expect-Auto4($Result,$Message){if (!$Result){throw $Message};"PASS $Message"}
function Refuse-Auto4([scriptblock]$Action,$Message){
    $refused=$false
    try {$null=& $Action} catch {$refused=$true}
    Expect-Auto4 $refused $Message
}
$spec=@{Name='StationDesk-GameSensors-PC-01';Description='Dummy';Engine='C:\Windows\test.exe';Arguments='fixed';User='PC-01\User';Sid='S-1-5-21-99-1001'}
$task=[pscustomobject]@{
    TaskName=$spec.Name;TaskPath='\';Description=$spec.Description;State='Ready'
    Principal=@{UserId='S-1-5-18';LogonType='ServiceAccount';RunLevel='Highest'}
    Actions=@(@{Execute=$spec.Engine;Arguments=$spec.Arguments})
    Triggers=@(@{UserId=$spec.Sid;Enabled=$true;CimClass=@{CimClassName='MSFT_TaskLogonTrigger'}})
    Settings=@{Enabled=$true;AllowDemandStart=$true;MultipleInstances='IgnoreNew';ExecutionTimeLimit='PT0S'}
}
function Get-ScheduledTask {
    if ($script:failedStop -and [IO.File]::Exists("$script:folder\pause")){
        Set-FrameRecord4 $script:folder $script:id Failed
        $script:task.State='Ready'
    }
    return $script:task
}
function Get-CimInstance {return $script:providerProcess}
function Register-ScheduledTask {throw 'No live registration'}
function Get-AutoTaskSpec4 {return $script:spec}
function Test-AutoSeat4 {return $script:enrolled}
function Test-AutoPlayer4 {return $true}
function Start-ScheduledTask {
    $script:launches++
    Set-FrameRecord4 $script:folder $script:id Capturing
}
function Unregister-ScheduledTask {$script:removed=$true}
$root=Join-Path ([IO.Path]::GetTempPath()) ('StationDesk.AutoTest.'+[guid]::NewGuid().ToString('N'))
$folder="$root\Automatic"
function Get-StationData4 {return $script:root}
$null=[IO.Directory]::CreateDirectory($folder)
try {
    $id=[guid]::NewGuid().ToString('N')
    $args4=Get-FrameArguments4 $id -Continuous
    Expect-Auto4 ($args4 -notmatch 'timed|stop_existing|terminate_on_proc_exit|captureall' -and
        $args4 -match '--output_stdout' -and ($args4 -split '--process_name').Count -eq 4) 'Continuous capture has only game filters and no ten minute stop'
    Expect-Auto4 ((Get-AutoTask4 $spec).TaskName -ceq $spec.Name) 'Fixed player task'
    $task.Actions[0].Arguments='changed'
    Refuse-Auto4 {Get-AutoTask4 $spec} 'Reject changed command'
    $task.Actions[0].Arguments=$spec.Arguments
    $task.Triggers[0].UserId='Other'
    Refuse-Auto4 {Get-AutoTask4 $spec} 'Reject different logon'
    $task.Triggers[0].UserId=$spec.User
    $task.Principal.UserId='Other'
    Refuse-Auto4 {Remove-AutoCapture4} 'Never unregister a foreign task'
    $task.Principal.UserId='SYSTEM'
    $task.Settings.MultipleInstances='Parallel'
    Refuse-Auto4 {Get-AutoTask4 $spec} 'Reject concurrent collectors'
    $task.Settings.MultipleInstances='IgnoreNew'
    $task.Settings.ExecutionTimeLimit='PT10M'
    Refuse-Auto4 {Get-AutoTask4 $spec} 'Reject unintended timeout'
    $task.Settings.ExecutionTimeLimit='PT0S'
    Expect-Auto4 (!(Test-AutoCapture4 $root)) 'Manual station has no automatic flag'
    Write-StudioGameBytes "$folder\enabled" ([Text.Encoding]::ASCII.GetBytes('Other'))
    Refuse-Auto4 {Test-AutoCapture4 $root} 'Reject foreign marker'
    Write-StudioGameBytes "$folder\enabled" ([Text.Encoding]::ASCII.GetBytes("StationDesk-$([Environment]::MachineName)")) -Replace
    Expect-Auto4 ((Test-AutoCapture4 $root) -and (Get-AutoState4 $folder) -eq 'Automatic / waiting') 'Automatic station before player logon'
    $enrolled=$false;$launches=0
    Refuse-Auto4 {Invoke-AutoControl4 $root} 'No automatic start without enrollment'
    $enrolled=$true
    $null=Invoke-AutoControl4 $root
    $task.State='Running'
    $null=Invoke-AutoControl4 $root
    Expect-Auto4 ($launches -eq 1 -and (Get-AutoState4 $folder) -eq 'Automatic / active') 'Start is idempotent'
    $failedStop=$true
    Refuse-Auto4 {Invoke-AutoControl4 $root -Stop} 'Never report a failed stop as paused'
    $failedStop=$false
    Expect-Auto4 (!(Test-AutoPause4 $folder ('f'*32)) -and (Test-AutoPause4 $folder $id)) 'Pause targets only this recorder'
    $providerProcess=@{ExecutablePath="$root\Intel-2.6.1\PresentMon-2.6.1-x64.exe";CommandLine="record.exe $args4"}
    Refuse-Auto4 {Invoke-AutoControl4 $root} 'Leftover recorder blocks a second start'
    Refuse-Auto4 {Remove-AutoCapture4} 'Leftover recorder blocks task removal'
    $providerProcess.CommandLine='record.exe --session_name unrelated'
    Assert-AutoIdle4 $root
    $providerProcess=$null
    $task.State='Ready'
    $expired=@{Id=$id;State='Capturing';At=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-80}
    Write-StudioGameBytes "$folder\capture.json" ([Text.Encoding]::ASCII.GetBytes(($expired|ConvertTo-Json -Compress))) -Replace
    Expect-Auto4 ((Get-AutoState4 $folder) -eq 'Interrupted') 'Stale worker loses active status'
    Set-FrameRecord4 $folder $id Stopped
    Expect-Auto4 ((Get-AutoState4 $folder) -eq 'Automatic / paused') 'Pause reported'
    Write-StudioGameBytes "$folder\Current.csv" ([Text.Encoding]::ASCII.GetBytes('preserved'))
    Remove-AutoCapture4
    Expect-Auto4 ($removed -and !(Test-AutoCapture4 $root) -and [IO.File]::Exists("$folder\Current.csv")) 'Withdrawal retains measurement files'
} finally {
    $path=(Resolve-Path -LiteralPath $root).Path
    if ($path -ne $root -or [IO.Path]::GetDirectoryName($path) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($path) -cnotmatch '^StationDesk\.AutoTest\.[a-f0-9]{32}\z'){throw 'Check fixture path'}
    Remove-Item -LiteralPath $path -Recurse -Force
}

function Get-Process {return $script:running}
function Test-StudioSensorPath($Path){return $Path -ceq 'C:\Program Files\HWiNFO64\HWiNFO64.exe'}
function Get-AuthenticodeSignature {return $script:signature}
function Start-Process($FilePath,$WorkingDirectory,$WindowStyle,$Verb){
    if ($FilePath -cne 'C:\Program Files\HWiNFO64\HWiNFO64.exe' -or $WorkingDirectory -cne 'C:\Program Files\HWiNFO64' -or
        $WindowStyle -ne 'Normal' -or $Verb -ne 'RunAs'){throw 'Unexpected launcher'}
    $script:starts++
}
$starts=0
$running=$true
$null=Open-StudioHwInfo4
Expect-Auto4 (!$starts) 'No duplicate HWiNFO instance'
$running=$false
$signature=@{Status='NotSigned'}
Refuse-Auto4 {Open-StudioHwInfo4} 'Reject unsigned HWiNFO'
$signer=New-Object psobject
$signer|Add-Member ScriptMethod GetNameInfo {return $script:publisher}
$signature=@{Status='Valid';SignerCertificate=$signer}
$publisher='Unrelated'
Refuse-Auto4 {Open-StudioHwInfo4} 'Reject different signer'
$publisher='REALiX, s.r.o.'
$null=Open-StudioHwInfo4
Expect-Auto4 ($starts -eq 1) 'Launch only the signed interactive HWiNFO application'
function Test-StudioSensorPath($Path){return $Path -ceq 'C:\Program Files\HWiNFO\HWiNFO64.exe'}
function Start-Process($FilePath,$WorkingDirectory,$WindowStyle,$Verb){
    if ($FilePath -cne 'C:\Program Files\HWiNFO\HWiNFO64.exe' -or $WorkingDirectory -cne 'C:\Program Files\HWiNFO' -or $Verb -ne 'RunAs'){throw 'Unexpected launcher'}
    $script:starts++
}
$null=Open-StudioHwInfo4
Expect-Auto4 ($starts -eq 2) 'Support the alternate approved HWiNFO installation'

