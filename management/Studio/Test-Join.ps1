#Requires -Version 5.1
# Only synthetic CS2 log lines and a disposable console.log. Never start Steam or a game.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Join.ps1"

function Assert-JoinTest4([bool]$Pass,[string]$Case) {
    if (!$Pass) {throw "CS2 Join test failed: $Case"}
}
function Test-JoinPhase4([string]$Case,[string]$Text,[string[]]$Expected,[switch]$Sent) {
    $phase=Get-JoinPhase4 $Text $endpoint -Sent:$Sent
    Assert-JoinTest4 ($phase -cin $Expected) "$Case (received '$phase', expected $($Expected -join ' or '))"
}

$endpoint='10.77.40.111:27015'
$launch="12/26 11:12:26 [CommandLine] -steam -condebug`r`n"
$menu="12/26 11:12:31 ChangeGameUIState: CSGO_GAME_UI_STATE_INVALID -> CSGO_GAME_UI_STATE_MAINMENU`r`n"
$loop="12/26 11:12:32 [Client] CL:  Connected to 'loopback:1'`r`n"
$local="12/26 11:12:32 [Client] CL:  CGameClientConnectPrerequisite connection succeeded`r`n"
$ready=$launch+$menu+$loop+$local
$queued="12/26 11:13:45 [HostStateManager] CHostStateMgr::QueueNewRequest( Remote Connect ($endpoint), 2 )`r`n"
$remote="12/26 11:13:45 [Client] CL:  Connected to '$endpoint'`r`n"
$loading="12/26 11:13:45 ChangeGameUIState: CSGO_GAME_UI_STATE_MAINMENU -> CSGO_GAME_UI_STATE_LOADINGSCREEN`r`n"
$ingame="12/26 11:13:47 ChangeGameUIState: CSGO_GAME_UI_STATE_LOADINGSCREEN -> CSGO_GAME_UI_STATE_INGAME`r`n"
$active="12/26 11:13:47 [HostStateManager] Host activate: Remote Connect ($endpoint)`r`n"
$arrived=$queued+$remote+$loading+$ingame+$active

Test-JoinPhase4 'no startup evidence' '' Waiting
Test-JoinPhase4 'no new launch' ($menu+$loop) Waiting
Test-JoinPhase4 'no debug flag' ($ready.Replace(' -condebug','')) Waiting
Test-JoinPhase4 'menu before new launch' ($menu+$loop+$launch) Waiting
Test-JoinPhase4 'menu still loading' ($launch+$menu) Waiting
Test-JoinPhase4 'local menu ready' $ready Ready
Test-JoinPhase4 'pre-existing connect command' ($ready.Replace('-steam',"-steam +connect $endpoint")) Busy
foreach ($line in $queued,$remote,$loading,$ingame,$active) {
    Test-JoinPhase4 "do not redirect an active game: $line" ($ready+$line) Busy
}
Test-JoinPhase4 'local connection prerequisite alone' $local Waiting -Sent
Test-JoinPhase4 'loopback is not a remote player' ($loop+$local) Waiting,Busy -Sent
Test-JoinPhase4 'remote connection pending' ($queued+$remote+$loading) Waiting -Sent
Test-JoinPhase4 'no remote client confirmation' ($ingame+$active) Waiting -Sent
Test-JoinPhase4 'no in-game state' ($remote+$active) Waiting -Sent
Test-JoinPhase4 'no host activation' ($remote+$ingame) Waiting -Sent
Test-JoinPhase4 'chat is not a host activation' ($remote+$ingame+$active.Replace('[HostStateManager]','[Chat] [HostStateManager]')) Waiting -Sent
Test-JoinPhase4 'exact server reached' $arrived Connected -Sent
foreach ($other in '10.77.40.11:27015','10.77.40.111:27016') {
    Test-JoinPhase4 'another server' ($arrived.Replace($endpoint,$other)) Waiting,Busy -Sent
    Test-JoinPhase4 'mixed destinations' ($remote.Replace($endpoint,$other)+$arrived) Waiting,Busy -Sent
}

function Test-JoinDispatch4([bool]$SwitchAccount) {
    $calls=[Collections.Generic.List[string]]::new()
    function Assert-StudioGameActor([switch]$Player){}
    function Assert-StudioGamePath($Path,[switch]$MissingOK){}
    function Get-JoinSteam4 {
        if ($SwitchAccount -and $calls.Count){return 'changed'}
        return 'original'
    }
    function Get-JoinProcess4 {return '1/100'}
    function Get-SeatGamesClient {return @{FilePath='fixture'}}
    function Get-CimInstance {return [pscustomobject]@{CommandLine='cs2.exe -steam -condebug'}}
    function Invoke-CimMethod {return [pscustomobject]@{User='User'}}
    function New-JoinCursor4 {return @{Started=$false}}
    function Read-JoinLog4 {
        if ($calls.Count -gt 1){return $arrived}
        return $ready
    }
    function Start-Process($FilePath,$ArgumentList){
        Assert-JoinTest4 ($FilePath -ceq 'fixture') 'verified launcher only'
        $calls.Add($ArgumentList)
    }
    $result=''
    try {$result=Start-PlayerJoin4 @{FilePath='fixture'} @{Game='fixture'} $endpoint 'stamp'}
    catch {if (!$SwitchAccount -or $_.Exception.Message -ne 'Join session changed.'){throw}}
    Assert-JoinTest4 ($calls[0] -ceq '-applaunch 730 -condebug') 'cold launch without connect'
    if ($SwitchAccount){
        Assert-JoinTest4 ($calls.Count -eq 1 -and !$result) 'no handoff after account switch'
    } else {
        Assert-JoinTest4 ($calls.Count -eq 2 -and $calls[1] -ceq "steam://connect/$endpoint") 'single warm handoff'
        Assert-JoinTest4 ($result -ceq "CS2 connected to $endpoint.") 'confirmed reply'
    }
}
Test-JoinDispatch4 $false
Test-JoinDispatch4 $true

function Test-JoinResult4 {
    . "$PSScriptRoot\Endpoint.ps1"
    # Stand in for Task Scheduler and check every player result code.
    $scheduler=@{Starts=0;Removals=0;Limit=0}
    function Get-LocalUser {return @{Enabled=$true;SID=@{Value='S-1-5-21-1001'}}}
    function Get-LocalGroupMember {}
    function Get-CimInstance {return @{UserName="$env:COMPUTERNAME\User"}}
    function Test-StudioSensorPath {return $true}
    function New-ScheduledTaskAction {}
    function New-ScheduledTaskPrincipal {}
    function New-ScheduledTaskSettingsSet($ExecutionTimeLimit){$scheduler.Limit=$ExecutionTimeLimit.TotalSeconds}
    function Register-ScheduledTask {return 'fixture'}
    function Start-ScheduledTask {$scheduler.Starts++}
    function Get-ScheduledTaskInfo {return @{LastRunTime=(Get-Date);LastTaskResult=$code}}
    function Get-ScheduledTask {return @{State='Ready'}}
    function Stop-ScheduledTask {throw 'Unexpected cancellation'}
    function Unregister-ScheduledTask {$scheduler.Removals++}
    function Start-Sleep {}
    $expected=@{0="CS2 connected to $endpoint.";21='Player action JoinEvent*';22='Verify the Steam*';
        23='CS2 menu not detected*';24='Join sent once*';25='CS2 or the player session*';26='CS2 log changed*'}
    foreach($code in $expected.Keys){
        $refused=$false
        try {$detail=Invoke-PlayerSession4 JoinEvent $endpoint}
        catch {$detail=$_.Exception.Message;$refused=$true}
        Assert-JoinTest4 ($refused -eq ($code -ne 0) -and $detail -clike $expected[$code]) "task result $code ($detail)"
        Assert-JoinTest4 ($scheduler.Limit -eq 120) 'Join task limit'
    }
    Assert-JoinTest4 ($scheduler.Starts -eq $expected.Count -and $scheduler.Removals -eq $expected.Count) 'one task per Join, each removed'
    $code=0
    $result=Invoke-PlayerSession4 LaunchEvent
    Assert-JoinTest4 ($scheduler.Limit -eq 60 -and $result -clike 'LaunchEvent requested*') 'original launch task limit'
}
Test-JoinResult4

$root=[IO.Path]::Combine([IO.Path]::GetTempPath(),('join-'+[guid]::NewGuid().ToString('N')))
$null=[IO.Directory]::CreateDirectory($root)
$path="$root\console.log"
try {
    $cursor=New-JoinCursor4 $path
    Assert-JoinTest4 (!(Read-JoinLog4 $cursor)) 'waiting for log creation'
    $writer=[IO.File]::Open($path,'CreateNew','Write','ReadWrite')
    try {
        Assert-JoinTest4 (!(Read-JoinLog4 $cursor)) 'empty file during early startup'
        $bytes=[Text.Encoding]::UTF8.GetBytes($ready)
        $writer.Write($bytes,0,$bytes.Length)
        $writer.Flush()
        Test-JoinPhase4 'log still open for writing' (Read-JoinLog4 $cursor) Ready
    } finally {$writer.Dispose()}

    [IO.File]::AppendAllText($path,$arrived)
    $cursor=New-JoinCursor4 $path
    Assert-JoinTest4 (!(Read-JoinLog4 $cursor)) 'previous match ignored'
    [IO.File]::AppendAllText($path,$remote+$ingame+$active.TrimEnd())
    $partial=Read-JoinLog4 $cursor
    Test-JoinPhase4 'incomplete host line' $partial Waiting -Sent
    Assert-JoinTest4 ($partial -notmatch 'Host activate') 'withhold unfinished row'
    [IO.File]::AppendAllText($path,"`r`n")
    Test-JoinPhase4 'cumulative, completed on next poll' (Read-JoinLog4 $cursor) Connected -Sent
    Test-JoinPhase4 'unchanged log' (Read-JoinLog4 $cursor) Connected -Sent

    $cursor=New-JoinCursor4 $path
    [IO.File]::WriteAllText($path,$ready)
    Test-JoinPhase4 'initial truncation' (Read-JoinLog4 $cursor) Ready
    $cursor=New-JoinCursor4 $path
    [IO.File]::Delete($path)
    [IO.File]::WriteAllText($path,$ready.Replace('11:12:','11:14:')+$local)
    Test-JoinPhase4 'replacement on startup' (Read-JoinLog4 $cursor) Ready

    $cursor=New-JoinCursor4 $path
    $cursor.Started=$true
    [IO.File]::WriteAllText($path,$arrived)
    $refused=$false
    try {$null=Read-JoinLog4 $cursor} catch {$refused=$_.Exception.Message -eq 'Join log changed.'}
    Assert-JoinTest4 $refused 'no replay from a replaced log after dispatch'
    'PASS CS2 Join readiness, single handoff, account switch, exact arrival, task results and fresh logs'
} finally {
    $dir=[IO.DirectoryInfo]::new($root)
    if ($dir.Parent.FullName.TrimEnd('\') -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        $dir.Name -cnotmatch '^join-[0-9a-f]{32}\z' -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected Join fixture path.'
    }
    if ([IO.File]::Exists($path)) {[IO.File]::Delete($path)}
    [IO.Directory]::Delete($root,$false)
}
