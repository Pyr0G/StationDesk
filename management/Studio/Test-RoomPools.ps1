#Requires -Version 5.1
# Exercises the shipped controller with two real runspace pools and a local-only
# reply fixture. Invoke after verifying the release. No event, station or keys.
[CmdletBinding()]
param([string]$AppRoot,[switch]$RealTime)
$ErrorActionPreference='Stop'
if (!$AppRoot){$AppRoot=$PSScriptRoot}
. "$AppRoot\App.ps1" -Role Server -Preview
function Assert-RoomPool4($ok,[string]$why){if (!$ok){throw $why}}
function DataDir {return $poolFixture}
$replyWorker={
    param($Kind,$Options)
    $ErrorActionPreference='Stop'
    if ($Kind -ceq 'Routes'){
        return @{Success=$true;Data=@([pscustomobject]@{Address='192.0.2.10';ConnectionType='Ethernet'})}
    }
    $seat=$Options.Seat
    if ($Kind -cne 'Query' -or $seat.Address -cnotmatch '^192\.0\.2\.1(0[1-9]|1[0-5])\z' -or
        $seat.Host -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or !$seat.Probe){throw 'Only simulated room reads are supported.'}
    $name=$seat.Host
    $state=$seat.Probe
    if ($Options.Action -ceq 'ScanWindows' -and !$Options.DuringScan){
        $state.Scanning.Enqueue($name)
        if (!$state.Drain.Wait([timespan]::FromSeconds(215))){throw 'Test scan gate expired.'}
        $answer=[pscustomobject]@{Host=$name;Ok=$true;Detail="Simulated review $name";Maintenance=@(
            [pscustomobject]@{Name='Definitions';Detail="Test only $name";Status='Local review'}
        )}
    } elseif ($Options.Action -ceq 'Status' -and $Options.DuringScan){
        $n=$seat.Sequence.Count+1
        $seat.Sequence.Enqueue($n)
        if ($n -eq 1 -and $name -in 'PC-01','PC-02','PC-03'){
            $state.AllReaders.Enqueue($name)
            if (!$state.Ready.Wait([timespan]::FromSeconds(25))){throw 'Test readers did not run concurrently.'}
        }
        Start-Sleep -Milliseconds (50+13*[int]$name.Substring(3))
        $answer=$seat.Seed.PSObject.Copy()
        $answer.Detail="Simulated poll $n"
        if ($n -ge 2 -and $name -ceq 'PC-13'){$answer.BootId='1798121999';$answer.UptimeSec=30}
        if ($n -ge 2 -and $name -ceq 'PC-14'){$answer.ClientBuild='B'*64}
        if ($n -eq 2 -and $name -ceq 'PC-15'){return @{Success=$false;Problem='Simulated link interruption.'}}
    } else {throw 'No other actions are supported by this test.'}
    return @{Success=$true;Data=@($answer)}
}
$poolFixture=[IO.Path]::Combine([IO.Path]::GetTempPath(),('desk-pools-'+[guid]::NewGuid().ToString('N')))
$ownsFixture=$false
$probe=@{
    Scanning=[Collections.Concurrent.ConcurrentQueue[string]]::new()
    AllReaders=[Collections.Concurrent.ConcurrentQueue[string]]::new()
    Drain=[Threading.ManualResetEventSlim]::new($false)
    Ready=[Threading.ManualResetEventSlim]::new($false)
}
$ticks=[Collections.Generic.List[double]]::new()
function Invoke-RoomTick4 {
    $tick=[Diagnostics.Stopwatch]::StartNew()
    Tick-Studio
    $ticks.Add($tick.Elapsed.TotalMilliseconds)
    Assert-RoomPool4 (!$ui.Approvals.Count -and !$ui.Idle.Count -and !$ui.Rollout -and !$ui.PendingAction) 'Unexpected authority in a protected room.'
    Assert-RoomPool4 (($ui.Selected -join ',') -ceq 'PC-06,PC-07,PC-08,PC-09,PC-10') 'Polling changed team selection.'
    Assert-RoomPool4 (!@($ui.Log|Where-Object Task -cin 'Query','Routes','Local').Count) 'A worker envelope failed.'
    if($probe.AllReaders.Count -eq 3){$probe.Ready.Set()}
}
function Wait-RoomPool4([scriptblock]$Done,[int]$MaxSeconds=20) {
    $until=[datetime]::UtcNow.AddSeconds($MaxSeconds)
    do {
        Invoke-RoomTick4
        if (& $Done){return}
        if ([datetime]::UtcNow -gt $until){throw "Timed out waiting for $Done. $($ui.Notice.Text)"}
        Start-Sleep -Milliseconds $(if ($RealTime){350}else{60})
    } while($true)
}
try {
    Assert-RoomPool4 ($ui.Demo -and !$ui.Pool -and !$ui.MonitorPool -and $ui.Event.Fingerprint -ceq 'Preview only') 'Use a fresh preview.'
    if (Test-Path -LiteralPath $poolFixture){throw 'Use a new fixture.'}
    $null=New-Item -ItemType Directory -Path $poolFixture -ErrorAction Stop
    $ownsFixture=$true
    $controller=Join-Path $poolFixture 'Controller.ps1'
    [IO.File]::Copy((Resolve-Path -LiteralPath "$AppRoot\Controller.ps1").ProviderPath,$controller,$false)
    [IO.File]::WriteAllText("$poolFixture\Worker.ps1",$replyWorker.ToString())
    . $controller
    if ((Get-Command Run-Job4).ScriptBlock.File -ine $controller -or
        (Get-FileHash -LiteralPath $controller).Hash -cne (Get-FileHash -LiteralPath "$AppRoot\Controller.ps1").Hash -or
        [IO.File]::ReadAllText("$poolFixture\Worker.ps1") -cne $replyWorker.ToString()){throw 'Synthetic worker was not bound.'}
    $seed=$ui.Status['PC-03']
    $ui.Seats=@(foreach($i in 1..15){
        $name='PC-{0:00}' -f $i
        $s=$seed.PSObject.Copy()
        $s.Host=$name;$s.BootId=[string](1798121000+$i)
        [pscustomobject]@{
            Host=$name;Address="192.0.2.$(100+$i)";Admin='Test';Mac=('02-00-00-01-00-{0:00}' -f $i)
            Group=if($i -le 5){'A'}elseif($i -le 10){'B'}else{'Extra'}
            EventFingerprint=$ui.Event.Fingerprint;Fingerprint="Preview identity $i"
            Seed=$s;Probe=$probe;Sequence=[Collections.Concurrent.ConcurrentQueue[int]]::new()
        }
    })
    foreach($prop in 'Reports','History','Infos','Status','Idle','Servicing','ExpiredService','Files','Times','Warnings','SuccessAt','UpdateAt','GameAt'){$ui[$prop]=@{}}
    $ui.Route='Ethernet';$ui.Source='192.0.2.10';$ui.Links='Ethernet-192.0.2.10'
    Dispatch group B
    $ui.Pool=[runspacefactory]::CreateRunspacePool(1,6)
    $ui.Pool.Open()
    $ui.Demo=$false;$ui.Auto=$false
    foreach($seat in $ui.Seats){Save-Reading $seat.Host $seat.Seed $true}
    $blocked=$false
    try {Run-Job4 Query @{Action='ScanWindows';DuringScan=$true;Seat=$ui.Seats[0]}} catch {$blocked=$_.Exception.Message -like 'Only status*'}
    Assert-RoomPool4 ($blocked -and !$ui.Jobs.Count) 'Only read-only status can use the monitor pool.'
    $clock=[Diagnostics.Stopwatch]::StartNew()
    Read-Seats ScanWindows
    Wait-RoomPool4 {$probe.Scanning.Count -eq 6}
    Assert-RoomPool4 (@($ui.Jobs|Where-Object {$_.O.Action -eq 'ScanWindows'}).Count -eq 15 -and $ui.Pool.GetAvailableRunspaces() -eq 0) 'Expected six busy workers and nine queued scans.'
    Invoke-RoomTick4
    Assert-RoomPool4 (!$ui.MonitorPool) 'Polling ran during a pause.'
    'PASS six busy workers, nine queued scans, protected selection, paused polling and restricted monitor pool.'
    $ui.Auto=$true
    for ($pass=1;$pass -le 4;$pass++){
        if (!$RealTime){$ui.Last=(Get-Date).AddSeconds(-31)}
        Wait-RoomPool4 {@($ui.Jobs|Where-Object {$_.O.DuringScan}).Count -eq 15} 42
        $status=@($ui.Jobs|Where-Object {$_.O.DuringScan})
        Assert-RoomPool4 ($ui.MonitorPool.GetMaxRunspaces() -eq 3 -and
            @($status|Where-Object {$_.Kind -cne 'Query' -or $_.O.Action -cne 'Status'}).Count -eq 0 -and
            @($status|ForEach-Object {$_.O.Seat.Host}|Sort-Object -Unique).Count -eq 15) 'Incomplete or duplicated monitor batch.'
        Read-DuringScan4 (Get-Date).AddMinutes(1)
        Assert-RoomPool4 (@($ui.Jobs|Where-Object {$_.O.DuringScan}).Count -eq 15) 'A second poll overtook the first.'
        Wait-RoomPool4 {!@($ui.Jobs|Where-Object {$_.O.DuringScan}).Count}
        foreach($seat in $ui.Seats){
            $n=$seat.Host
            Assert-RoomPool4 ($seat.Sequence.Count -eq $pass -and $ui.History[$n].Count -eq $pass+1 -and $ui.Status[$n].Host -ceq $n) "Missing or duplicate sample for $n."
            if ($pass -eq 2 -and $n -ceq 'PC-15'){
                Assert-RoomPool4 (!$ui.Status[$n].Ok -and $ui.Status[$n].Detail -ceq 'Simulated link interruption.') 'Transport failure hidden.'
            }else{
                Assert-RoomPool4 ($ui.Status[$n].Ok -and $ui.Status[$n].Detail -ceq "Simulated poll $pass") "Unexpected status $n."
            }
        }
        Assert-RoomPool4 ($probe.Scanning.Count -eq 6 -and $probe.AllReaders.Count -eq 3 -and $ui.Pool.GetAvailableRunspaces() -eq 0) 'Did not hold all six scans while polling.'
        $dropped=@($ui.Jobs|Where-Object {$_.O.DiscardSnapshot}|ForEach-Object {$_.O.Seat.Host}|Sort-Object)
        $expected=if ($pass -eq 1){''}else{'PC-13,PC-14,PC-15'}
        Assert-RoomPool4 (($dropped -join ',') -ceq $expected) 'Invalidation did not follow reboot, Client change and interrupted contact.'
        "PASS 15 status replies in cycle $pass, elapsed $([math]::Round($clock.Elapsed.TotalSeconds,1)) s."
    }
    $ui.Auto=$false
    $probe.Drain.Set()
    Wait-RoomPool4 {!(Busy4)}
    Assert-RoomPool4 ($probe.Scanning.Count -eq 15 -and @($probe.Scanning.ToArray()|Sort-Object -Unique).Count -eq 15) 'Missing or repeated scan.'
    foreach ($seat in $ui.Seats){
        $n=$seat.Host
        $key=Get-MaintenanceKey4 $seat
        if ($n -in 'PC-13','PC-14','PC-15'){
            Assert-RoomPool4 (!$ui.Servicing[$key] -and !$ui.ExpiredService[$key] -and !$ui.Reports[$n]) "Late reply reused after change for $n."
        }else{
            $scan=$ui.Servicing[$key].ScanWindows
            Assert-RoomPool4 ($scan.Ok -and $scan.Text -ceq "Simulated review $n" -and $scan.Rows[0].Detail -ceq "Test only $n") "Lost or misdirected scan $n."
        }
        Assert-RoomPool4 (@([IO.File]::ReadAllLines($ui.Files[$n])).Count -eq 5) "Wrong persisted telemetry for $n."
    }
    $largest=[math]::Round(($ticks|Measure-Object -Maximum).Maximum)
    "PASS 60 simulated polls, 12 current scans, 3 discarded replies and 75 persisted readings. Largest dispatcher tick $largest ms. RealTime=$([bool]$RealTime)."
} finally {
    $ui.Demo=$true;$ui.Auto=$false
    $probe.Ready.Set();$probe.Drain.Set()
    foreach ($job in $ui.Jobs){if ($job.PS){$job.PS.Dispose()}}
    if($ui.Pool){$ui.Pool.Dispose()}
    if($ui.MonitorPool){$ui.MonitorPool.Dispose()}
    $probe.Ready.Dispose();$probe.Drain.Dispose()
    $w.Close()
    if (!$ownsFixture -or [IO.Path]::GetDirectoryName($poolFixture) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($poolFixture) -cnotmatch '^desk-pools-[a-f0-9]{32}\z' -or
        ([IO.File]::GetAttributes($poolFixture) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid pool test directory.'}
    foreach ($file in [IO.Directory]::GetFileSystemEntries($poolFixture)){
        if ([IO.Path]::GetFileName($file) -cnotmatch '^(Controller\.ps1|Worker\.ps1|trend-[A-F0-9]{20}\.jsonl|activity-[0-9]{8}\.jsonl)\z' -or
            ([IO.File]::GetAttributes($file) -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint))){throw 'Unexpected test file.'}
        [IO.File]::Delete($file)
    }
    [IO.Directory]::Delete($poolFixture)
}
