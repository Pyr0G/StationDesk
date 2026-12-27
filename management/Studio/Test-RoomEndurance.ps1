#Requires -Version 5.1
# Optional extended test. Verify the app release before supplying its Server\Studio folder.
# Only synthetic status and route workers. No operator credentials, SSH or enrolled stations.
[CmdletBinding()]
param([string]$AppRoot,[ValidateRange(8,192)][int]$Cycles=8,[switch]$RealTime)
$ErrorActionPreference='Stop'
if (!$AppRoot){$AppRoot=$PSScriptRoot}
. "$AppRoot\App.ps1" -Role Server -Preview
function Assert-RoomPool4($ok,[string]$why){if (!$ok){throw $why}}
function CheckPrompt {throw 'Approval is not part of this test.'}
function DataDir {return $poolFixture}
$replyWorker={
    param($Kind,$Options)
    $ErrorActionPreference='Stop'
    if ($Kind -ceq 'Routes'){
        return @{Success=$true;Data=@([pscustomobject]@{Address='192.0.2.10';ConnectionType='Ethernet'})}
    }
    $seat=$Options.Seat
    if ($Kind -cne 'Query' -or $Options.Action -cne 'Status' -or $Options.DuringScan -or !$seat.Probe -or
        $seat.Address -cnotmatch '^192\.0\.2\.1(0[1-9]|1[0-5])\z' -or $seat.Host -cnotmatch '^PC-(0[1-9]|1[0-5])\z'){
        throw 'Only synthetic status is permitted.'
    }
    $serial=[int]$seat.Host.Substring(3)
    $n=$seat.Sequence.Count+1
    $seat.Sequence.Enqueue($n)
    $delay=1900+(($serial*719+$n*281)%3100)
    if ($serial -eq 15 -and $n%22 -eq 6){$delay=32500}
    if (!$seat.Probe.Clock){$delay=[int]($delay/60)}
    Start-Sleep -Milliseconds $delay
    if (($n%22 -eq 3 -and $serial -eq 2) -or ($n%22 -eq 4 -and $serial -eq 15)){
        return @{Success=$false;Problem="No reply at cycle $n"}
    }
    $answer=$seat.Seed.PSObject.Copy()
    $answer.Cpu=($n*7+$serial)%91
    $answer.Detail="Poll $n / $serial"
    if ($serial -eq 13 -and $n -ge 5){$answer.BootId='1798121999';$answer.UptimeSec=10+$n*40}
    if ($serial -eq 14 -and $n -ge 7){$answer.ClientBuild='B'*64}
    return @{Success=$true;Data=@($answer)}
}
$poolFixture=[IO.Path]::Combine([IO.Path]::GetTempPath(),('desk-stamina-'+[guid]::NewGuid().ToString('N')))
$ownsFixture=$false
$probe=@{Clock=[bool]$RealTime}
$ticks=[Collections.Generic.List[double]]::new()
$requests=[Collections.Generic.List[double]]::new()
$gaps=[Collections.Generic.List[double]]::new()
$seen=@{}
$clock=[Diagnostics.Stopwatch]::new()
$state=@{Active=$false;Done=0;Misses=0;Restored=0;Waiting=0;Last=0;Enter=0}
function Show-RoomPage4([int]$Index) {
    $group=@('A','B','Extra','All')[$Index%4]
    $page=$ui.Pages[$Index%$ui.Pages.Count]
    $state.Expected=@($ui.Seats|Where-Object {$group -eq 'All' -or $_.Group -ceq $group}|ForEach-Object Host) -join ','
    Dispatch group $group
    if ($page -in 'Diagnostics','Monitoring'){
        $state.Inspect=if ($group -eq 'A'){'PC-15'}else{'PC-01'}
        Dispatch inspect $state.Inspect
    }
    Dispatch page $page
    $w.Measure([Windows.Size]::new(1180,800))
    $w.Arrange([Windows.Rect]::new(0,0,1180,800))
    Assert-RoomPool4 ($ui.Page -ceq $page -and $ui.Body.Children.Count) 'Page navigation failed.'
    $seen[$page]=$true
}
function Test-RoomBatch4([int]$Number) {
    foreach ($seat in $ui.Seats){
        $n=$seat.Host
        $serial=[int]$n.Substring(3)
        $row=$ui.Status[$n]
        Assert-RoomPool4 ($seat.Sequence.Count -eq $Number -and $ui.History[$n].Count -eq $Number+1 -and $row.Host -ceq $n) "Reply mismatch $n in batch $Number."
        if (($Number%22 -eq 3 -and $serial -eq 2) -or ($Number%22 -eq 4 -and $serial -eq 15)){
            Assert-RoomPool4 (!$row.Ok -and $row.Detail -ceq "No reply at cycle $Number" -and (Get-State $n) -ceq 'Offline') "Missed failure $n."
            $state.Misses++
        } else {
            Assert-RoomPool4 ($row.Ok -and $row.Detail -ceq "Poll $Number / $serial" -and $row.Cpu -eq ($Number*7+$serial)%91 -and
                (Get-State $n) -in 'Online','Review') "Wrong station or lost reply $n in batch $Number."
            if (($Number%22 -eq 4 -and $serial -eq 2) -or ($Number%22 -eq 5 -and $serial -eq 15)){$state.Restored++}
        }
        $cleared=($Number -ge 3 -and $serial -eq 2) -or ($Number -ge 4 -and $serial -eq 15) -or
            ($Number -ge 5 -and $serial -eq 13) -or ($Number -ge 7 -and $serial -eq 14)
        Assert-RoomPool4 ($ui.Reports.ContainsKey($n) -eq !$cleared) "Readiness invalidation failed $n in batch $Number."
    }
    Assert-RoomPool4 (!$ui.MonitorPool -and $ui.Pool.GetMaxRunspaces() -eq 6) 'Expected six regular workers.'
}
function Invoke-RoomTimer4 {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $at=$clock.Elapsed.TotalSeconds
    if ($at-$state.Last -gt 100){throw 'Room timer stopped making progress.'}
    if (!$RealTime -and !$state.Active){$ui.Last=(Get-Date).AddSeconds(-31)}
    Tick-Studio
    $ticks.Add($watch.Elapsed.TotalMilliseconds)
    Assert-RoomPool4 (!$ui.Approvals.Count -and !$ui.Idle.Count -and !$ui.Rollout -and !$ui.PendingAction -and !$ui.Queue) 'Unexpected queued command or approval.'
    Assert-RoomPool4 (($ui.Selected -join ',') -ceq $state.Expected) 'Recipients changed during polling.'
    if ($ui.Page -in 'Diagnostics','Monitoring'){Assert-RoomPool4 ($ui.Focus -ceq $state.Inspect) 'Lost inspection target.'}
    if (!$state.Active -and (Busy4)){
        $batch=@($ui.Jobs|Where-Object {$_.Kind -ceq 'Query' -and $_.O.Action -ceq 'Status'})
        Assert-RoomPool4 ($batch.Count -eq 15 -and @($batch|ForEach-Object {$_.O.Seat.Host}|Sort-Object -Unique).Count -eq 15) 'Incomplete or duplicated request.'
        if ($state.Done){
            $gaps.Add($at-$state.Enter)
            if ($RealTime){Assert-RoomPool4 ($at-$state.Last -ge 29.5) 'Overlapping or premature automatic poll.'}
        }
        $state.Enter=$at
        $state.Active=$true
    } elseif ($state.Active -and !(Busy4)){
        $state.Active=$false
        $state.Done++
        $state.Last=$at
        $requests.Add($at-$state.Enter)
        Test-RoomBatch4 $state.Done
        $proc=[Diagnostics.Process]::GetCurrentProcess()
        try {
            $proc.Refresh()
            if ($state.Done -eq 1){$state.FirstMiB=[math]::Round($proc.PrivateMemorySize64/1MB)}
            $state.LastMiB=[math]::Round($proc.PrivateMemorySize64/1MB)
            $state.PeakMiB=[math]::Round($proc.PeakWorkingSet64/1MB)
        } finally {$proc.Dispose()}
        if ($state.Done%4 -eq 0 -or $state.Done -eq 1 -or $state.Done -eq $Cycles) {
            [Console]::WriteLine(('Batch {0}/{1}, {2:N1} s elapsed, last poll {3:N1} s, private {4} MiB, peak working set {5} MiB, {6} simulated interruptions.' -f
                $state.Done,$Cycles,$at,($at-$state.Enter),$state.LastMiB,$state.PeakMiB,$state.Misses))
        }
        if ($state.Done -eq $Cycles){
            $ui.Auto=$false
        } else {
            Show-RoomPage4 $state.Done
        }
    }
    if ($state.Done -eq $Cycles -and !$ui.Jobs.Count){$frame.Continue=$false}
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
        $s.Host=$name;$s.Gpu=$i;$s.FrameMs=$null;$s.FrameP99Ms=$null;$s.BootId=[string](1798121000+$i)
        [pscustomobject]@{
            Host=$name;Address="192.0.2.$(100+$i)";Admin='Test';Mac=('02-00-00-01-00-{0:00}' -f $i)
            Group=if($i -le 5){'A'}elseif($i -le 10){'B'}else{'Extra'}
            EventFingerprint=$ui.Event.Fingerprint;Fingerprint="Preview identity $i"
            Seed=$s;Probe=$probe;Sequence=[Collections.Concurrent.ConcurrentQueue[int]]::new()
        }
    })
    foreach($prop in 'Reports','History','Infos','Status','Idle','Servicing','ExpiredService','Files','Times','Warnings','SuccessAt','UpdateAt','GameAt'){$ui[$prop]=@{}}
    $ui.Route='Ethernet';$ui.Source='192.0.2.10';$ui.Links='Ethernet-192.0.2.10'
    $ui.Pool=[runspacefactory]::CreateRunspacePool(1,6)
    $ui.Pool.Open()
    $ui.Demo=$false;$ui.Auto=$false
    foreach($seat in $ui.Seats){Save-Reading $seat.Host $seat.Seed $true}
    Show-RoomPage4 0
    $ui.Auto=$true;$ui.Last=[datetime]::MinValue
    $clock.Start()
    $frame=[Windows.Threading.DispatcherFrame]::new()
    $timer=[Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[timespan]::FromMilliseconds($(if($RealTime){350}else{60}))
    $handler=[EventHandler]{
        try {Invoke-RoomTimer4}
        catch {$state.Error=$_;$frame.Continue=$false}
    }
    $timer.Add_Tick($handler)
    $timer.Start()
    try {[Windows.Threading.Dispatcher]::PushFrame($frame)}
    finally {$timer.Stop();$timer.Remove_Tick($handler);$clock.Stop()}
    if ($state.Error){throw $state.Error}
    Assert-RoomPool4 (!$ui.Jobs.Count -and $state.Done -eq $Cycles -and $ui.Pool.GetAvailableRunspaces() -eq 6) 'Unexpected unfinished work.'
    Assert-RoomPool4 ($seen.Count -eq 8 -and $gaps.Count -eq $Cycles-1 -and $requests.Count -eq $Cycles) 'Expected eight views and all batches.'
    Assert-RoomPool4 ($ui.History.Count -eq 15 -and @($ui.Files.Values|Sort-Object -Unique).Count -eq 15) 'Station trend collision.'
    foreach ($seat in $ui.Seats){
        $n=$seat.Host
        $serial=[int]$n.Substring(3)
        $ui.Focus=$n
        $file="$poolFixture\samples-$n.csv"
        Write-Report4 $file @(Get-ReportRows4 exportCsv)
        $copy=@(Import-Csv -LiteralPath $file -UseCulture)
        $persisted=@([IO.File]::ReadAllLines($ui.Files[$n])|ForEach-Object {$_|ConvertFrom-Json})
        Assert-RoomPool4 ($copy.Count -eq $Cycles+1 -and $persisted.Count -eq $copy.Count) "Sample count mismatch $n."
        foreach($k in 0..$Cycles){
            $point=$copy[$k]
            $disk=$persisted[$k]
            $gpu=if (($k%22 -eq 3 -and $serial -eq 2) -or ($k%22 -eq 4 -and $serial -eq 15)){''}else{[string]$serial}
            Assert-RoomPool4 ($point.Seat -ceq $n -and $point.SampleUTC -clike '*Z' -and [string]$point.Gpu -ceq $gpu -and !$point.FrameMs -and
                [string]$disk.Gpu -ceq $gpu -and [string]$disk.Cpu -ceq [string]$point.Cpu -and
                $point.SampleUTC -ceq [datetime]::new([long]$disk.Stamp,[DateTimeKind]::Utc).ToString('o')) "Incorrect CSV row $k for $n."
        }
    }
    $order=@($ticks|Sort-Object)
    $p95=[math]::Round($order[[math]::Ceiling($order.Count*0.95)-1],1)
    $largest=[math]::Round($order[-1],1)
    $polls=@($requests|Sort-Object)
    $spacing=@($gaps|Sort-Object)
    "PASS 8 WPF views, $Cycles batches, $(15*$Cycles) simulated replies including $($state.Misses) link interruptions and $($state.Restored) recoveries."
    "PASS 15 trend files matched 15 CSV exports and $(15*($Cycles+1)) readings incl. seed. No approvals or pending work."
    "PASS $($ticks.Count) controller ticks, p95 $p95 ms, largest $largest ms. Private memory $($state.FirstMiB) to $($state.LastMiB) MiB, peak working set $($state.PeakMiB) MiB."
    'PASS Poll duration {0:N1} to {1:N1} s, start intervals {2:N1} to {3:N1} s. Elapsed {4:N1} s. RealTime={5}.' -f $polls[0],$polls[-1],$spacing[0],$spacing[-1],$clock.Elapsed.TotalSeconds,[bool]$RealTime
} finally {
    $ui.Demo=$true;$ui.Auto=$false
    foreach ($job in $ui.Jobs){if ($job.PS){$job.PS.Dispose()}}
    if($ui.Pool){$ui.Pool.Dispose()}
    if($ui.MonitorPool){$ui.MonitorPool.Dispose()}
    $w.Close()
    if (!$ownsFixture -or [IO.Path]::GetDirectoryName($poolFixture) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($poolFixture) -cnotmatch '^desk-stamina-[a-f0-9]{32}\z' -or
        ([IO.File]::GetAttributes($poolFixture) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid pool test directory.'}
    foreach ($file in [IO.Directory]::GetFileSystemEntries($poolFixture)){
        if ([IO.Path]::GetFileName($file) -cnotmatch '^(samples-PC-(0[1-9]|1[0-5])\.csv|Controller\.ps1|Worker\.ps1|trend-[A-F0-9]{20}\.jsonl|activity-[0-9]{8}\.jsonl)\z' -or
            ([IO.File]::GetAttributes($file) -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint))){throw 'Unexpected test file.'}
        [IO.File]::Delete($file)
    }
    [IO.Directory]::Delete($poolFixture)
}
