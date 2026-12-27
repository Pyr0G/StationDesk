$ErrorActionPreference='Stop'
. "$PSScriptRoot\App.ps1" -Role Server -Preview
function Check-Ui4($pass,$line){if(!$pass){throw $line}}
$ui.Demo=$false;$ui.Auto=$false
$ui.Pool=[runspacefactory]::CreateRunspacePool(1,3)
$ui.Pool.Open()
$base=[IO.Path]::Combine([IO.Path]::GetTempPath(),('desk-'+[guid]::NewGuid().ToString('N')))
$null=[IO.Directory]::CreateDirectory($base)
function DataDir {return $base}
try {
    # Never submit a real operation to a station. Exercise the worker envelope and the dispatcher.
    foreach($i in 1..8){Run-Job4 Invalid @{}}
    Check-Ui4 (Busy4) 'Busy detection'
    $limit=[datetime]::Now.AddSeconds(35)
    while($ui.Jobs.Count -and [datetime]::Now -lt $limit){Tick-Studio;Start-Sleep -Milliseconds 80}
    Check-Ui4 (!$ui.Jobs.Count -and $ui.Notice.Text -like '*Unknown management action*') "Worker failed $($ui.Notice.Text)"
    $ui.Demo=$true
    $original=$ui.Status['PC-01']
    $candidate=$ui.Seats[0]
    # A completed read must never leave the startup spinner text on an empty desk.
    $empty=[pscustomobject]@{Seats=@();Exists=$false;KeyLoaded=$false;Fingerprint=''}
    $rosterJob=@{Kind='Roster';O=@{}}
    Notice 'Reading the event roster...' -Reading Roster
    Complete-Job4 $rosterJob @{Data=@($empty);Success=$true}
    Tick-Studio
    Check-Ui4 ($ui.Notice.Text -like '*Create or resume*' -and !$ui.NoticeRead -and $ui.Page -eq 'Deployment') 'No event left the dashboard waiting for the roster'
    $ui.Demo=$false
    Read-Seats Readiness
    Check-Ui4 (!$ui.Jobs.Count -and $ui.Notice.Text -like '*Create or resume*') 'Empty desk queued a readiness scan'
    $ui.Demo=$true
    $empty.Exists=$true;$empty.Fingerprint='Example'
    Notice 'Reading the event roster...' -Reading Roster
    Complete-Job4 $rosterJob @{Data=@($empty);Success=$true}
    Check-Ui4 ($ui.Notice.Text -like '*Load the event key*' -and !$ui.NoticeRead) 'Missing key message'
    $empty.KeyLoaded=$true
    Notice 'Reading the event roster...' -Reading Roster
    Complete-Job4 $rosterJob @{Data=@($empty);Success=$true}
    Check-Ui4 ($ui.Notice.Text -like '*first station*' -and !$ui.NoticeRead) 'Empty roster message'
    Notice 'Reading the event roster...' -Reading Roster
    Complete-Job4 $rosterJob @{Data=@();Success=$false;Problem='Synthetic roster error'}
    Tick-Studio
    Check-Ui4 ($ui.Notice.Text -ceq 'Synthetic roster error' -and !$ui.NoticeRead) 'Roster error overwritten'
    'PASS first launch, no seats, key missing and roster refusal leave actionable notices'
    $eventInfo=[pscustomobject]@{Seats=@($candidate);KeyLoaded=$false;Fingerprint='Example';Exists=$true}
    Complete-Job4 @{Kind='Roster';O=@{}} @{Data=@($eventInfo);Success=$true}
    Check-Ui4 ($ui.Selected.Count -eq 1 -and $ui.Focus -eq 'PC-01' -and !$ui.Status.Count) 'Roster'
    $job=@{Kind='Query';O=@{Action='Diagnostics';Seat=$candidate}}
    Complete-Job4 $job @{Data=@($original);Success=$true}
    Check-Ui4 ((Readiness PC-01) -eq 'PASS') 'Dashboard diagnostics'
    $ui.Server=$false
    Notice 'Reading local station status...' -Reading Status
    $ui.PendingLocal=$true
    Complete-Job4 @{Kind='Query';O=@{Action='Status';Seat=$candidate}} @{Data=@($original);Success=$true}
    Tick-Studio
    Check-Ui4 (!$ui.PendingLocal -and !$ui.NoticeRead -and $ui.Notice.Text -notlike '*Reading*') 'Stale local status message'
    $ui.Server=$true
    Notice 'Checking hardware...' -Reading Diagnostics
    Tick-Studio
    Check-Ui4 (!$ui.NoticeRead -and $ui.Notice.Text -like '*Diagnostics*') 'Stale diagnostics message outside Diagnostics'
    Notice 'Checking hardware...' -Reading Readiness
    Notice 'Synthetic station warning' $bad
    $ui.Page='Diagnostics';$ui.Dirty=$true
    Tick-Studio
    Check-Ui4 ($ui.Notice.Text -ceq 'Synthetic station warning') 'Refresh concealed the latest warning'
    $ui.Page='Overview'
    'PASS Client status, background diagnostics and the latest error survive redraw'
    Complete-Job4 @{Kind='Routes';O=@{}} @{Success=$true;Data=@()}
    Check-Ui4 (!$ui.Route) 'Disconnected adapter'
    Complete-Job4 @{Kind='Routes';O=@{}} @{Success=$true;Data=@([pscustomobject]@{Address='192.0.2.11';ConnectionType='Wi-Fi'})}
    Check-Ui4 ($ui.Route -eq 'Wi-Fi') 'Changed adapter'
    $ui.Demo=$false;$ui.History=@{};$ui.Files=@{}
    Save-Reading PC-01 $original
    Check-Ui4 ([IO.File]::Exists($ui.Files['PC-01'])) 'Persist sample'
    $ui.History=@{}
    Save-Reading PC-01 $original
    Check-Ui4 ($ui.History['PC-01'].Count -eq 2) 'Resume sample series'
    $ui.Times['PC-01']=(Get-Date).AddSeconds(-130)
    Check-Ui4 ((Get-State PC-01) -eq 'Stale') 'Expiry'
    Complete-Job4 $job @{Data=@();Success=$false;Problem='Synthetic station failure'}
    Check-Ui4 ((Get-State PC-01) -eq 'Offline' -and (Readiness PC-01) -eq 'FAIL') 'Remove stale success'
    # A slow machine can lose one status reply while a read-only scan is still running.
    # Prove the later reply cannot restore outdated offers, even after the next valid poll.
    $name='PC-01'
    $key=Get-MaintenanceKey4 $candidate
    $sample=@{Host=$name;Session='User';BootId='1804000123';UptimeSec=90;ClientBuild=('A'*64);Ok=$true;Protocol='4.1'}
    $sample.GameInfo=@{Updates=@(@{Name='CS2';Status='INSTALLED';Detail='Build 1456. Check updates.'})}
    $poll=@{Kind='Query';O=@{Action='Status';Seat=$candidate}}
    Complete-Job4 $poll @{Success=$true;Data=@($sample)}
    $ui.Reports[$name]=@{Time=Get-Date;Rows=@(@{Name='Sample';Status='PASS'})}
    $ui.Servicing[$key]=@{ScanWindows=@{Ok=$true;Rows=@(@{Name='Old'})}}
    $ui.ExpiredService[$key]=@{Journal=@{Ok=$true;Rows=@(@{Name='Older'})}}
    $ui.Idle[$name]=$true;$ui.Approvals[$name]='in-memory fixture'
    $ui.UpdateAt[$name]=Get-Date
    $pendingRead=@{Kind='Query';O=@{Action='ScanWindows';Seat=$candidate}}
    $ui.Jobs.Add($pendingRead)
    Complete-Job4 $poll @{Success=$false;Problem='Synthetic station timeout.';Data=@()}
    $missing=@(Get-ReportRows4 exportGames)
    Check-Ui4 ((Get-State $name) -ceq 'Offline' -and (Readiness $name) -ceq 'FAIL' -and $missing.Count -eq 1 -and
        $missing[0].Reading -ceq 'Offline' -and $missing[0].Title -ceq 'Games' -and !$missing[0].Build -and !$missing[0].OnlineCheckUTC -and
        !$ui.Infos[$name] -and !$ui.Servicing[$key] -and !$ui.ExpiredService[$key] -and !$ui.Idle[$name] -and !$ui.Approvals.Count -and
        $pendingRead.O.DiscardSnapshot) 'Timed out poll left outdated readings or permissions'
    $sample.UptimeSec+=35
    $sample.GameInfo=@{Updates=@(@{Name='CS2';Status='INSTALLED';Detail='Build 1457. Check updates.'})}
    Complete-Job4 $poll @{Success=$true;Data=@($sample)}
    Complete-Job4 $pendingRead @{Success=$true;Data=@(@{Host=$name;Ok=$true;Detail='Sample';Maintenance=@(@{Name='Late offer'})})}
    $after=@(Get-ReportRows4 exportGames)
    Check-Ui4 ((Get-State $name) -cin 'Review','Online' -and (Readiness $name) -ceq 'REVIEW' -and $after.Count -eq 1 -and
        $after[0].Build -ceq '1457' -and !$after[0].OnlineCheckUTC -and !$ui.Reports[$name] -and !$ui.Servicing[$key] -and
        !$ui.Idle[$name] -and !$ui.Approvals.Count) 'Reconnect kept an old build, readiness or delayed offer'
    $ui.Jobs.Clear()
    'PASS timeout during scan, protected seat, current game build on reconnect, delayed offer discarded'
    $ui.Server=$false;$ui.Admin=$false;$ui.ServiceUntil=(Get-Date).AddHours(1);$ui.NextPatch=Get-Date
    $ui.Local=$original;$ui.Status['PC-01']=$original
    function Run-Job4($kind,$options){$script:requests+=$options.Action}
    $script:requests=@()
    $ui.Server=$true
    Dispatch refresh
    Check-Ui4 ($ui.NoticeRead -eq 'Roster' -and $requests.Count -eq 1) 'Refresh did not start a roster read'
    $script:requests=@()
    Complete-Job4 $rosterJob @{Data=@($eventInfo);Success=$true}
    Read-Seats Readiness
    Check-Ui4 (!$requests.Count -and $ui.Notice.Text -like '*Load the event key*') 'Polled locked seats instead of requesting the key'
    $eventInfo.KeyLoaded=$true
    Dispatch refresh
    $script:requests=@()
    Complete-Job4 $rosterJob @{Data=@($eventInfo);Success=$true}
    Check-Ui4 ($requests.Count -eq 1 -and $requests[0] -eq 'Status' -and $ui.NoticeRead -eq 'Status') 'Refresh did not transition to status'
    Complete-Job4 @{Kind='Query';O=@{Action='Status';Seat=$candidate}} @{Data=@($original);Success=$true}
    Tick-Studio
    Check-Ui4 (!$ui.NoticeRead -and $ui.Notice.Text -notlike '*Reading*') 'Completed status read left a pending message'
    $script:requests=@()
    $ui.Event.KeyLoaded=$true;$ui.Auto=$true;$ui.Last=(Get-Date).AddSeconds(-31)
    $readJob=@{Kind='Query';O=@{Action='ScanWindows';Seat=$candidate}}
    $ui.Jobs.Add($readJob)
    Read-DuringScan4 (Get-Date)
    Read-DuringScan4 (Get-Date)
    Check-Ui4 ($requests.Count -eq 1 -and $requests[0] -ceq 'Status') 'Polling unavailable during slow scan or early repeat'
    $ui.Last=(Get-Date).AddSeconds(-31)
    $readJob.O.Action='InstallWindows'
    Read-DuringScan4 (Get-Date)
    $readJob.O.Action='ServiceHistory';$readJob.O.ProgressPoll=$true
    Read-DuringScan4 (Get-Date)
    $readJob.O.ProgressPoll=$false
    $ui.Auto=$false;Read-DuringScan4 (Get-Date)
    $ui.Auto=$true
    $ui.Jobs.Add(@{Kind='Query';O=@{Action='Status';DuringScan=$true}})
    Read-DuringScan4 (Get-Date)
    Check-Ui4 ($requests.Count -eq 1) 'Entered monitor while paused, installing or already polling'
    $ui.Jobs.Clear();$ui.Jobs.Add($readJob)
    $a=@{Host='PC-01';Ok=$true;BootId='1800000001';ClientBuild=('A'*64);Session='User'}
    $b=$a.Clone();$b.ClientBuild='B'*64
    Save-Reading PC-01 $a
    Save-Reading PC-01 $b
    $key=Get-MaintenanceKey4 $candidate
    Complete-Job4 $readJob @{Success=$true;Data=@(@{Host='PC-01';Ok=$true;Detail='Sample';Maintenance=@(@{Name='Sample'})})}
    Check-Ui4 ($readJob.O.DiscardSnapshot -and !$ui.Servicing[$key]) 'Late service reply after replacement'
    $ui.Jobs.Clear();$ui.Server=$false;$ui.Auto=$false
    'PASS independent status polling during long reads, no duplicate, paused or install polls, late reply rejected'
    $script:requests=@()
    Tick-Maintenance4 (Get-Date)
    Check-Ui4 (!$ui.ServiceUntil -and !$requests.Count) 'Maintenance cannot launch during a match'
    $original.Games='';$ui.ServiceUntil=(Get-Date).AddHours(1)
    Tick-Maintenance4 (Get-Date);Tick-Maintenance4 (Get-Date)
    Check-Ui4 ($requests.Count -eq 1 -and $requests[0] -eq 'MaintenanceCycle') 'Maintenance cadence'
    Tick-Maintenance4 ((Get-Date).AddHours(2))
    Check-Ui4 (!$ui.ServiceUntil -and $requests.Count -eq 1) 'Maintenance stop'
    'PASS controller integration, route changes, history and worker isolation'
    & {
        $queue=[Collections.Generic.List[string]]::new()
        function Run-Job4($kind,$options){$queue.Add("$kind/$($options.Action)")}
        $pending='New profile / video pending'
        $row=@{Host='PC-01';Ok=$true;Games='';Session='User';ServiceState='Idle';PresetDefault='StationDesk'
            GameInfo=@{Preset='Applied';Video=$pending};SteamState='Account active';Assignment='Matched'
            MapVersion='1798128000';MapHash='A'*64;Flexible=$true}
        function Read-VideoFixture4 {Complete-Job4 $poll @{Success=$true;Data=@($row)}}
        $ui.Server=$true;Read-VideoFixture4
        $ui.Server=$false;$ui.Admin=$true;Read-VideoFixture4
        $ui.Admin=$false;$ui.Demo=$true;Read-VideoFixture4
        $ui.Demo=$false
        foreach ($blocked in @(@{Games='CS2'},@{Session='Other'},@{ServiceState='Installing'},@{PresetDefault='Custom file'},
            @{SteamState='Sign-in required'},@{Assignment='Wrong account'},@{Assignment='Player account';MapHash='invalid'},
            @{Assignment='Player account';Flexible=$false})){
            $originalRow=$row
            $row=$row.Clone()
            foreach ($key in $blocked.Keys){$row[$key]=$blocked[$key]}
            Read-VideoFixture4
            $row=$originalRow
        }
        $row.GameInfo.Preset='Different';Read-VideoFixture4
        $row.GameInfo.Preset='Applied'
        foreach ($status in 'Restored / automatic video off','Missing video / review','Local or Steam Cloud changes / review',
            '13 of 13 quality fields match','New profile / video pending extra','0 quality fields pending'){
            $row.GameInfo.Video=$status
            Read-VideoFixture4
        }
        $row.GameInfo.Video=$pending
        $ui.Jobs.Add(@{Kind='Local';O=@{Action='ApplyManagedVideo'}})
        Read-VideoFixture4
        $ui.Jobs.Clear()
        Check-Ui4 (!$queue.Count) 'A read-only, busy or ineligible video check started a write'
        Read-VideoFixture4
        Read-VideoFixture4
        Check-Ui4 ($queue.Count -eq 1 -and $queue[0] -ceq 'Local/ApplyManagedVideo') 'Missing or duplicate first-profile video action'
        $row.Assignment='Player account';Read-VideoFixture4
        Check-Ui4 ($queue.Count -eq 2) 'A new eligible assignment inherited the previous throttle'
        Complete-Job4 @{Kind='Local';O=@{Action='ApplyManagedVideo'}} @{Success=$true;Data=@(
            @{Ok=$true;Detail='Simulated match';Games=@{Video='13 of 13 quality fields match'}})}
        Read-VideoFixture4
        Check-Ui4 ($queue.Count -eq 3) 'A second personal profile was blocked after a confirmed match'
        $row.SteamState='Sign-in required';Read-VideoFixture4
        $row.SteamState='Account active';$row.GameInfo.Video='3 quality fields pending';Read-VideoFixture4
        Check-Ui4 ($queue.Count -eq 4) 'Returning player did not get an existing-file merge'
        $ui.VideoCheck.Until=[datetime]::UtcNow.AddSeconds(-1)
        Read-VideoFixture4
        Check-Ui4 ($queue.Count -eq 5) 'An unresolved video check could not retry after the cooldown'
        'PASS new profile and existing video checks, read-only guards, account changes and bounded retries'
    }
} finally {
    $ui.Pool.Dispose()
    if([IO.Path]::GetDirectoryName($base) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($base) -notmatch '^desk-[a-f0-9]{32}$'){throw 'Invalid fixture folder'}
    Remove-Item -LiteralPath $base -Recurse -Force
}
