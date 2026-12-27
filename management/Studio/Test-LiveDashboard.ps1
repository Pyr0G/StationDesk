#Requires -Version 5.1
# Explicitly opt in. Reads a single trusted station through the actual dashboard pool.
[CmdletBinding()]
param([string]$AppRoot,[ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat,[switch]$Scan,
      [ValidatePattern('^[0-9A-F]{64}\z')][string]$ExpectedClient,
      [ValidateRange(0,20)][int]$PollCycles=0,[switch]$CheckExpiry,[switch]$ExerciseMonitor,[switch]$ExpireInventory)
if (!$AppRoot){$AppRoot=$PSScriptRoot}
if (!$Seat){throw 'Use -Seat with one already trusted pilot. This test makes real read requests.'}
$ErrorActionPreference='Stop'
if ($ExerciseMonitor -and (!$Scan -or $ExpireInventory)){throw 'Use -Scan for monitor testing. Exercise paused expiry in a separate run.'}
. "$AppRoot\App.ps1" -Role Server
$pilot=$Seat
$ui.Auto=$false
$ui.Pool=[runspacefactory]::CreateRunspacePool(1,6)
$ui.Pool.Open()
$base=Join-Path ([IO.Path]::GetTempPath()) ('pilot-check-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($base)
function DataDir {return $base}
$runActual=(Get-Command Run-Job4).ScriptBlock
$script:scanPolls=0
function Run-Job4($kind,[hashtable]$options){
    if ($kind -eq 'Query'){
        if ($options.Seat.Host -cne $script:pilot -or $options.Action -cnotin 'Status','Readiness','CheckUpdates','Hardware','ServiceHistory','ScanWindows' -or
            ($options.Action -eq 'ScanWindows' -and !$script:Scan)){throw 'Only the requested station and safe reads are allowed.'}
    } elseif ($kind -notin 'Roster','Routes'){throw 'Only the event roster and routes can be read locally.'}
    if ($options.DuringScan){
        if (!$ExerciseMonitor -or !$ui.Auto -or $kind -cne 'Query' -or $options.Action -cne 'Status'){throw 'Invalid background operation.'}
        $script:scanPolls++
    }
    & $script:runActual $kind $options
}
function Wait-Desk4([int]$Seconds=130) {
    $end=[datetime]::Now.AddSeconds($Seconds)
    do {
        Tick-Studio
        if ([datetime]::Now -gt $end){throw 'Dashboard request did not finish in time.'}
        Start-Sleep -Milliseconds 90
    } while((Busy4) -or $ui.PendingAction)
    if ($ui.Notice.Text -match 'Only the requested|Only the event'){throw 'Read test attempted a forbidden operation.'}
}
try {
    Read-Roster4
    Wait-Desk4
    if ($ui.Seats.Count -ne 1 -or $ui.Seats[0].Host -cne $pilot -or !$ui.Event.KeyLoaded -or !$ui.Status[$pilot].Ok -or $ui.Status[$pilot].Protocol -cne '4.1'){
        throw "Expected a one-seat pilot event with a trusted, responding client. $($ui.Notice.Text)"
    }
    if ($ui.Selected.Count -ne 1 -or $ui.Selected[0] -cne $pilot -or $ui.Idle.Count){throw 'Unexpected selection or match protection.'}
    if ($ExpectedClient -and $ui.Status[$pilot].ClientBuild -cne $ExpectedClient){throw 'Wrong installed Client on pilot.'}
    "PASS $pilot dashboard roster, worker status and default protection over $($ui.Route)."
    $ui.Page='Diagnostics'
    Read-Seats Readiness @($pilot)
    Wait-Desk4
    if (!$ui.Reports[$pilot].Rows.Count){throw "Missing report $($ui.Notice.Text)"}
    "PASS $pilot dashboard readiness returned $($ui.Reports[$pilot].Rows.Count) checks with result $(Readiness $pilot)."
    $ui.Page='Games'
    Start-RecipientCheck4 (New-RecipientRequest4 CheckUpdates)
    Wait-Desk4
    if (!$ui.UpdateAt[$pilot] -or $ui.Outcomes[$pilot].State -ne 'Accepted'){throw "No game report $($ui.Notice.Text)"}
    $checked=@(Get-ReportRows4 exportGames)
    if (@($checked|Where-Object {$_.Title -in 'CS2','Fortnite','VALORANT' -and $_.LocalCheckUTC}).Count -ne 3){throw 'Missing game installation checks before servicing.'}
    "PASS $pilot games review, recipient recheck, fresh game export and per-seat result."
    $ui.Page='Servicing'
    $key=Get-MaintenanceKey4 (Get-Seat4 $pilot)
    $read='Hardware','ServiceHistory'
    if ($Scan){$read+='ScanWindows'}
    foreach ($action in $read){
        if ($ExerciseMonitor -and $action -eq 'ScanWindows'){$ui.Auto=$true;$ui.Last=(Get-Date).AddSeconds(-31)}
        Invoke-ServicingDesk4 @{Action=$action}
        if ($action -eq 'ScanWindows'){Wait-Desk4 660}else{Wait-Desk4 300}
        if ($ExerciseMonitor -and $action -eq 'ScanWindows'){
            $ui.Auto=$false
            if (!$script:scanPolls -or !$ui.MonitorPool -or !$ui.Status[$pilot].Ok -or (Get-State $pilot) -eq 'Stale'){throw 'No fresh telemetry during scan.'}
            "PASS $script:scanPolls automatic status check(s) from the independent scan monitor."
        }
        $kind=if ($action -eq 'ServiceHistory'){'Journal'}else{$action}
        $record=$ui.Servicing[$key]
        if (!$record -or !$record[$kind]){
            $history=@($ui.Log | Select-Object -First 8 | ForEach-Object {"$($_.At) $($_.Task) $($_.Text)"})
            throw "$action did not leave a current record for $pilot. $(Protect-ReportText4 $ui.Notice.Text) $($history -join ' | ')"
        }
        $snapshot=$record[$kind]
        if (!$snapshot.Ok){throw "Missing $action report $($ui.Notice.Text)"}
        if ($action -eq 'Hardware' -and $snapshot.Rows.Name -contains 'More results'){throw 'Hardware inventory was truncated.'}
        "PASS $pilot $action returned $($snapshot.Rows.Count) rows."
    }
    if (!(Get-RolloutHardware4 $ui.Servicing[$key])){throw 'Inventory could not assign a hardware group.'}
    foreach ($page in $ui.Pages){
        $ui.Page=$page
        Render-Page $true
        $w.Measure([Windows.Size]::new(1180,800))
        $w.Arrange([Windows.Rect]::new(0,0,1180,800))
        if (!$ui.Body.Children.Count){throw "Empty page $page"}
    }
    foreach ($tab in 'Games','Servicing'){
        Dispatch page $tab
        $options=if ($tab -eq 'Games'){$gameViews4.Keys}else{$serviceViews4.Keys}
        foreach ($part in $options){
            if ($tab -eq 'Games'){Dispatch gameView $part}else{Dispatch serviceView $part}
            $w.Measure([Windows.Size]::new(980,710))
            $w.Arrange([Windows.Rect]::new(0,0,980,710))
            if ($ui.Body.Children.Count -lt 2){throw "Missing $tab view $part"}
        }
        "PASS $tab displayed $(@($options).Count) live views."
    }
    if ($ExpireInventory){
        $saved=$ui.Times[$pilot]
        $until=(Get-Date).AddSeconds(140)
        while((Get-State $pilot) -ne 'Stale'){
            Tick-Studio;Start-Sleep -Milliseconds 350
            if ($ui.Auto -or $ui.Times[$pilot] -ne $saved -or (Get-Date) -ge $until){throw 'Could not test paused inventory expiry.'}
        }
    }
    $beforeRefresh=@(Get-ReportRows4 exportInventory)
    $staleBeforeRefresh=(Get-State $pilot) -eq 'Stale'
    if ($staleBeforeRefresh){
        $expired=@(Get-ReportRows4 exportGames)
        if ($expired.Count -ne 1 -or $expired[0].Reading -ne 'Stale' -or $expired[0].Title -ne 'Games'){
            throw 'Long maintenance exposed an old game status as a live check.'
        }
        'PASS expired readings suppressed after a long maintenance scan'
    }
    # This harness disables auto-refresh. Refresh as the live timer does after long queries.
    Read-Seats Status @($pilot)
    Wait-Desk4
    $games=@(Get-ReportRows4 exportGames)
    if (@($games|Where-Object {$_.Title -in 'CS2','Fortnite','VALORANT' -and $_.LocalCheckUTC}).Count -ne 3){throw "Missing game installation checks after fresh status. $(Get-State $pilot) $($ui.Notice.Text)"}
    $games|Select-Object Title,Status,Build,Detail|Format-List
    if ($ui.Idle.Count -or $ui.Approvals.Count -or $ui.Selected[0] -cne $pilot){throw 'Unexpected recipient or approval state.'}
    "PASS All $($ui.Pages.Count) live dashboard pages laid out, no outstanding approvals."
    foreach($kind in 'exportCsv','exportGames','exportReport','exportInventory','exportLog'){
        $rows=@(Get-ReportRows4 $kind)
        if (!$rows.Count){throw "No $kind pilot report."}
        Write-Report4 "$base\$kind.csv" $rows
        $result=@(Import-Csv -LiteralPath "$base\$kind.csv" -UseCulture)
        if ($result.Count -ne $rows.Count){throw "Incorrect $kind export count."}
        if ($kind -eq 'exportInventory'){
            if ($result.Count -ne $beforeRefresh.Count -or @($result | Where-Object Source -eq 'Hardware').Count -lt 1 -or
                ($Scan -and !@($result | Where-Object Source -eq 'ScanWindows').Count)){throw 'Incomplete inventory data.'}
            if ($staleBeforeRefresh -and ($ui.Servicing[$key] -or @($result|Where-Object Evidence -ne 'Expired - export only').Count)){throw 'Stale scan available for approval.'}
            if ($staleBeforeRefresh){"PASS expired hardware and servicing exported as history only. No offers available."}
            if (!$staleBeforeRefresh -and @($result|Where-Object Evidence -ne 'Recorded').Count){throw 'Fresh scan was archived.'}
        }
        if ($kind -ne 'exportLog' -and @($result | Where-Object Seat -cne $pilot).Count){throw "Wrong recipient in $kind."}
        if ($ExpectedClient -and $kind -in 'exportReport','exportGames','exportInventory' -and
            @($result|Where-Object ClientManifestSHA256 -cne $ExpectedClient).Count){throw "No package identifier in $kind."}
        "PASS $kind verified $($result.Count) rows through CSV readback."
    }
    if ($PollCycles -or $CheckExpiry) {
        Dispatch page Monitoring
        $savedBoot=$ui.Status[$pilot].BootId
        $savedRoute=$ui.Route
        $last=$ui.Times[$pilot]
        if ($CheckExpiry) {
            if ($ui.Auto){throw 'Expected paused pilot polling.'}
            $limit=(Get-Date).AddSeconds(140)
            do {
                Tick-Studio
                if ($ui.Times[$pilot] -ne $last){throw 'Pilot refreshed during pause.'}
                if ((Get-Date) -ge $limit){throw 'Paused reading did not expire.'}
                Start-Sleep -Milliseconds 350
            } while ($ui.Warnings[$pilot] -ne 'Stale')
            if ((Get-State $pilot) -ne 'Stale' -or (Readiness $pilot) -cne 'FAIL' -or $ui.Idle.Count -or
                @(Get-ReportRows4 exportGames | Where-Object Title -ne Games).Count){throw 'Expired data still presented as current.'}
            $age=[math]::Round(((Get-Date)-$last).TotalSeconds,1)
            "PASS paused reading expired after $age seconds. Protection active, readiness failed and game status hidden."
            Dispatch refresh
            Wait-Desk4
            if ($ui.Times[$pilot] -le $last -or !$ui.Status[$pilot].Ok -or
                $ui.Reports[$pilot] -or $ui.UpdateAt[$pilot] -or $ui.Servicing[$key]){throw 'Expired details survived manual refresh.'}
            "PASS manual refresh restored live status without carrying over old readiness, scan or Valve results."
            $last=$ui.Times[$pilot]
        }
        if ($PollCycles) {
            Dispatch toggleAuto
            $sampleCount=$ui.History[$pilot].Count
            $timer=[Diagnostics.Stopwatch]::StartNew()
            $maxMs=0
            for($i=1;$i -le $PollCycles;$i++){
                $by=(Get-Date).AddSeconds(95)
                do {
                    $t=$timer.ElapsedMilliseconds
                    Tick-Studio
                    $maxMs=[math]::Max([long]$maxMs,[long]($timer.ElapsedMilliseconds-$t))
                    if ((Get-Date) -gt $by){throw 'Automatic polling did not complete.'}
                    Start-Sleep -Milliseconds 350
                } while($ui.Times[$pilot] -le $last)
                $current=$ui.Status[$pilot]
                $delta=($ui.Times[$pilot]-$last).TotalSeconds
                if (!$current.Ok -or $current.Host -cne $pilot -or $current.BootId -cne $savedBoot -or
                    ($ExpectedClient -and $current.ClientBuild -cne $ExpectedClient) -or
                    ($ui.Route -eq $savedRoute -and $delta -lt 29) -or $ui.Idle.Count -or $ui.Approvals.Count -or
                    $ui.Selected.Count -ne 1 -or $ui.Selected[0] -cne $pilot){
                    throw "Unexpected poll $i at $([math]::Round($delta,1)) seconds. OK=$($current.Ok) Host=$($current.Host) BootMatch=$($current.BootId -ceq $savedBoot) ClientMatch=$($current.ClientBuild -ceq $ExpectedClient) Route=$savedRoute/$($ui.Route) Approved=$($ui.Approvals.Count) Idle=$($ui.Idle.Count) Selected=$($ui.Selected -join ',') Detail=$($current.Detail)"
                }
                $last=$ui.Times[$pilot];$savedRoute=$ui.Route
                "PASS automatic poll $i at $([math]::Round($delta,1)) seconds. $savedRoute, seat protected."
            }
            Dispatch toggleAuto
            $timer.Stop()
            if ($ui.Auto -or $ui.History[$pilot].Count -lt [math]::Min(240,$sampleCount+$PollCycles)){throw 'Missing samples or polling did not pause.'}
            "PASS $PollCycles live updates. Largest dispatcher tick $maxMs ms."
        }
    }
} finally {
    $ui.Pool.Dispose()
    if ($ui.MonitorPool){$ui.MonitorPool.Dispose()}
    $w.Close()
    if ([IO.Path]::GetDirectoryName($base) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($base) -cnotmatch '^pilot-check-[a-f0-9]{32}\z' -or
        ([IO.File]::GetAttributes($base) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid fixture folder.'}
    Remove-Item -LiteralPath $base -Recurse -Force
}
