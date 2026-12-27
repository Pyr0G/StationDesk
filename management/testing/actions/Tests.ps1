#Requires -Version 5.1
# Run only in a local PowerShell subprocess. Mock all mutating cmdlets.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..\..\Station')).Path
foreach($file in '12-Actions.ps1','12-Player.ps1'){
    $tokens=$null; $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw "$file syntax error: $($errors[0].Message)"}
}
$scriptText=Get-Content -LiteralPath (Join-Path $root '12-Actions.ps1') -Raw
$definitions=$scriptText.Substring($scriptText.IndexOf('function Assert-ServerEndpoint'),$scriptText.IndexOf("if($"+ "Action -in 'Install'")-$scriptText.IndexOf('function Assert-ServerEndpoint'))
. ([scriptblock]::Create($definitions))
function Test-Result($ok,[string]$desc){ if(!$ok){throw "FAILED $desc"}; "PASS $desc" }
function Test-Rejection([scriptblock]$test,[string]$desc) {
    $rejected=$false
    try { $null=& $test } catch {$rejected=$true}
    Test-Result $rejected $desc
}
$machine='PC-07'
$ExpectedHost='PC-08'
Test-Rejection {Assert-StationIdentity $true} 'different station identity rejected'
$note="Półfinał o 17.30. Życzymy powodzenia! "+[char]10+"Łódź"
$encoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($note))
Test-Result ((ConvertFrom-Notice $encoded) -ceq $note) 'Polish UTF-8 notice preserved'
Test-Rejection { ConvertFrom-Notice 'AA==' } 'message with NUL rejected'
Test-Rejection { ConvertFrom-Notice '7+8=' } 'invalid UTF-8 rejected'
Test-Rejection { ConvertFrom-Notice 'X;&' } 'malformed Base64 rejected'
Test-Rejection { ConvertFrom-Notice ([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(('a'*501)))) } 'oversize message rejected'
$json=ConvertTo-StationJson @{Detail=$note}
Test-Result (($json -notmatch '[^\x20-\x7e]') -and ($json|ConvertFrom-Json).Detail -ceq $note) 'ASCII JSON round-trip'
foreach($bad in '1:2','10.77.40.10:33&shutdown','10.0.0.1:99999','10.0.0.1:0000','010.77.40.10:30','127.0.0.1:22','example.com:22','0.0.0.0:80'){
    Test-Rejection {Assert-ServerEndpoint $bad} "reject $bad"
}
$taskTag='Station Maintenance 12 | interactive User | v1'
$playerPath=Join-Path $root '12-Player.ps1'
$psExe=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$mockTasks=@{}
function Get-PlayerSid {return 'S-1-5-21-555-555-555-1001'}
function Get-ScheduledTask([string]$TaskPath,[string]$TaskName){ if($TaskName){return $mockTasks[$TaskName]}; return $mockTasks.Values }
function Unregister-ScheduledTask([string]$TaskPath,[string]$TaskName,$Confirm){ $mockTasks.Remove($TaskName) }
function Register-ScheduledTask([string]$TaskName,[string]$TaskPath,$Action,$Settings,$Principal,$Description){
    if($mockTasks.ContainsKey($TaskName)){throw 'Unexpected overwrite'}
    $mockTasks[$TaskName]=[pscustomobject]@{
        TaskName=$TaskName; TaskPath=$TaskPath; Actions=@($Action); Settings=$Settings;Principal=$Principal;
        Description=$Description;State='Ready';Triggers=$null
    }
}
function New-ScheduledTaskSettingsSet([switch]$AllowStartIfOnBatteries,[switch]$DontStopIfGoingOnBatteries,$MultipleInstances,$ExecutionTimeLimit) {
    return [pscustomobject]@{Enabled=$true;AllowDemandStart=$true}
}
function New-ScheduledTaskPrincipal($UserId,$LogonType,$RunLevel){
    return [pscustomobject]@{UserId=$UserId;LogonType=$LogonType;RunLevel=$RunLevel}
}
function New-ScheduledTaskAction($Execute,$Argument,$WorkingDirectory){
    return [pscustomobject]@{Execute=$Execute;Arguments=$Argument;WorkingDirectory=$WorkingDirectory}
}
$ServerEndpoint='10.77.40.10:27015'
Set-SeatTasks Install
Set-SeatTasks Install
Set-SeatTasks Verify
Test-Result ($mockTasks.Count -eq 3) 'idempotent install and verify'
Test-Result ($mockTasks['Station12-Join'].Actions[0].Arguments.EndsWith(' -Action Join -ServerEndpoint 10.77.40.10:27015')) 'fixed player endpoint'
$serverEndpoint='10.77.40.12:27015'
Test-Rejection {Set-SeatTasks Install} 'reject modified endpoint on repeat'
$serverEndpoint='10.77.40.10:27015'
$mockTasks['Station12-Pause'].Principal.RunLevel='Highest'
Test-Rejection {Set-SeatTasks Verify} 'reject elevated player task'
$mockTasks['Station12-Pause'].Principal.RunLevel='Limited'
$mockTasks['Station12-Launch'].Description='Foreign'
Test-Rejection {Set-SeatTasks Remove} 'do not withdraw unrelated task'
$mockTasks['Station12-Launch'].Description=$taskTag
function Start-ScheduledTask($InputObject){$script:ran=$true}
function Get-ScheduledTaskInfo($InputObject){[pscustomobject]@{LastRunTime=[int]$script:ran;LastTaskResult=$script:resultCode}}
$script:ran=$false
$script:resultCode=0
function Get-ConsoleInfo {[pscustomobject]@{Label='None'}}
Test-Rejection {Start-PlayerAction Launch} 'fail without interactive User'
Test-Result (!$script:ran) 'no pending launch'
function Get-ConsoleInfo {[pscustomobject]@{Label='User'}}
Test-Result ((Start-PlayerAction Join) -like 'Steam request*') 'dispatch interactive task'
$script:ran=$false
$script:resultCode=22
Test-Rejection {Start-PlayerAction Launch} 'report Steam unavailable'
Set-SeatTasks Remove
Set-SeatTasks Remove
Test-Result ($mockTasks.Count -eq 0) 'idempotent removal'
$ServerEndpoint=''
Set-SeatTasks Install
Set-SeatTasks Verify
Test-Result ($mockTasks.Count -eq 2) 'optional game server endpoint'
Test-Rejection {Start-PlayerAction Join} 'no join without endpoint'
Set-SeatTasks Remove
