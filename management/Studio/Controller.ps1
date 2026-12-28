function Run-Job4($kind,[hashtable]$options) {
    if($ui.Demo){throw 'Preview is isolated. Use the installed app for live actions.'}
    $options.Server=$ui.Server
    if(!$ui.Server){$options.Admin=$ui.Admin;$options.Name=$ui.Focus}
    # A full set of long WUA queries can occupy the six normal workers for minutes.
    # This independent pool can only dispatch read-only, periodic Status requests.
    $pool=$ui.Pool
    if ($options.DuringScan){
        if ($kind -cne 'Query' -or $options.Action -cne 'Status'){throw 'Only status can run in the scan monitor.'}
        if (!$ui.MonitorPool){
            $monitor=[runspacefactory]::CreateRunspacePool(1,3)
            try {$monitor.Open();$ui.MonitorPool=$monitor}catch{$monitor.Dispose();throw}
        }
        $pool=$ui.MonitorPool
    }
    $ps=[PowerShell]::Create()
    $ps.RunspacePool=$pool
    $null=$ps.AddCommand("$PSScriptRoot\Worker.ps1").AddArgument($kind).AddArgument($options)
    $handle=$ps.BeginInvoke()
    $ui.Jobs.Add(@{Kind=$kind;O=$options;PS=$ps;Handle=$handle})
}
function Get-Seat4($name) {return ($ui.Seats|Where-Object Host -eq $name|Select-Object -First 1)}
function Busy4 {return @($ui.Jobs|Where-Object {$_.Kind -notin 'Routes','Terminal'}).Count -gt 0}
function Read-Seats($mode='Status',$names=@()){
    if($ui.Demo){Notice 'Preview data only. No station was contacted.';return}
    if(Busy4){
        if($mode -ne 'Status'){$ui.Queue=@{Action=$mode;Names=$names};Notice 'Diagnostics queued after the current operation.' $accent}
        return
    }
    $ui.Last=Get-Date
    # A missing key needs local operator attention. Do not start a failed read for every seat.
    if ($ui.Server -and $ui.Event.Exists -and !$ui.Event.KeyLoaded){Show-RosterHint4;return}
    if (!$ui.Seats.Count){
        if ($ui.Server -and $mode -ne 'Status'){Show-RosterHint4}
        return
    }
    foreach($seat in $ui.Seats){
        if($names.Count -and $seat.Host -notin $names){continue}
        Run-Job4 Query @{Seat=$seat;Action=$mode}
    }
    if ($mode -ne 'Status'){Notice 'Checking hardware, security, remote access and game files...' -Reading $mode}
    elseif ($ui.NoticeRead -eq 'Roster'){Notice 'Reading station status...' -Reading Status}
}
function Read-DuringScan4([datetime]$Now) {
    if (!$ui.Auto -or $ui.Demo -or (!$ui.Server -and !$ui.Admin) -or ($ui.Server -and !$ui.Event.KeyLoaded) -or
        $ui.Rollout -or $ui.PendingAction -or ($Now-$ui.Last).TotalSeconds -lt 30){return}
    $checking=$false
    foreach ($job in $ui.Jobs){
        if ($job.Kind -in 'Routes','Terminal'){continue}
        # Never overlap another poll, a preflight, a queued approval or an installer.
        if ($job.Kind -cnotin 'Query','Local' -or $job.O.Action -cnotin 'Hardware','ServiceHistory','ScanWindows' -or
            $job.O.ProgressPoll -or $job.O.JobId -or $job.O.RolloutId){return}
        $checking=$true
    }
    if (!$checking){return}
    $ui.Last=$Now
    foreach ($seat in $ui.Seats){Run-Job4 Query @{Seat=$seat;Action='Status';DuringScan=$true}}
}
function Show-RosterHint4 {
    if (!$ui.Event.Exists){Notice 'Create or resume an event in Deployment.' $accent}
    elseif (!$ui.Event.KeyLoaded){Notice 'Load the event key under Deployment.' $accent}
    else {Notice 'Enroll your first station under Deployment.' $accent}
}
function Read-Roster4 {
    if(Busy4){throw 'Wait for the current operation to finish.'}
    $ui.Last=Get-Date
    Run-Job4 Roster @{}
}
function Start-PendingVideo4($row) {
    if ($ui.Server -or $ui.Admin -or $ui.Demo -or !$row.Ok){return}
    $video=$row.GameInfo.Video
    if ($row.SteamState -cne 'Account active' -or
        ($video -cne 'New profile / video pending' -and $video -cnotmatch '^[1-9][0-9]* quality fields pending$')){
        $ui.VideoCheck=$null
        return
    }
    if ($row.Games -or $row.Session -cne 'User' -or ($row.ServiceState -and $row.ServiceState -cne 'Idle') -or
        $row.PresetDefault -cne 'StationDesk' -or $row.GameInfo.Preset -cne 'Applied' -or
        !(Test-ActiveSteamSeat4 $row) -or (Busy4)){return}
    # Limit unresolved retries without retaining a Steam ID or profile path.
    $key="$($row.Assignment)|$($row.MapVersion)|$($row.MapHash)"
    $now=[datetime]::UtcNow
    if ($ui.VideoCheck.Key -ceq $key -and $ui.VideoCheck.Until -gt $now){return}
    Run-Job4 Local @{Action='ApplyManagedVideo'}
    $ui.VideoCheck=@{Key=$key;Until=$now.AddSeconds(60)}
}
function Complete-Job4($job,$result) {
    $o=$job.O;$kind=$job.Kind;$data=@($result.Data);$last=$data|Select-Object -Last 1
    Complete-Recipient4 $job $result
    if ($kind -in 'Local','Query' -and $o.Action -in 'Hardware','ScanWindows','InstallWindows','InstallDriver','ServiceHistory','Reconcile','CloseFailed'){
        Complete-Maintenance4 $job $result
        return
    }
    $n=$o.Seat.Host
    $isRead=$kind -eq 'Query' -and $o.Action -in 'Status','Readiness','Diagnostics'
    if(!$result.Success) {
        if($isRead){$last=[pscustomobject]@{Ok=$false;Host=$n;Detail=$result.Problem}}
        else {
            if ($o.Action -eq 'MaintenanceCycle'){$ui.ServiceUntil=$null}
            if ($kind -eq 'Enroll'){$ui.PendingLocal=$true;Read-Seats}
            if ($kind -eq 'Query'){$ui.Idle.Remove($n);$ui.Reports.Remove($n);$ui.Infos.Remove($n);$ui.UpdateAt.Remove($n)}
            if ($kind -eq 'Roster') {$ui.Approvals.Clear();$ui.PendingAction=$null;$ui.Rollout=$null;$ui.MapPin=$null;$ui.PlayerSeats=@();$ui.FlexibleSeats=@(Get-DefaultFlexibleSeats4);$ui.ShowSteamPlan=$false;$ui.Ledger=@();$ui.GameLedger=@();$ui.Servicing=@{};$ui.ExpiredService=@{};$ui.Event=$null;$ui.Seats=@();$ui.Route='';$ui.Source='';$ui.Selected=@();$ui.Idle=@{};$ui.Status=@{};$ui.Candidates=@();$ui.Remaining=@()}
            $ui.Message=$result.Problem;Notice $result.Problem $bad;Log-Action "$n $kind" $result.Problem
            if ($kind -notin 'Routes','Terminal'){$ui.Dirty=$true}
            return
        }
    }
    switch ($kind) {
        Roster {
            $prior=($ui.Seats|ForEach-Object {"$($_.Host):$($_.Fingerprint):$($_.Address):$($_.Mac):$($_.Group):$($_.Admin)"}) -join '|'
            $next=($last.Seats|ForEach-Object {"$($_.Host):$($_.Fingerprint):$($_.Address):$($_.Mac):$($_.Group):$($_.Admin)"}) -join '|'
            if($ui.Event.Fingerprint -ne $last.Fingerprint -or $prior -ne $next){
                foreach($prop in 'Reports','History','Infos','Status','Idle','Servicing','ExpiredService','Files','Times','Warnings','SuccessAt','UpdateAt','GameAt'){$ui[$prop]=@{}}
                $ui.PlayerSeats=@();$ui.FlexibleSeats=@(Get-DefaultFlexibleSeats4);$ui.ShowSteamPlan=$false
                $ui.Selected=@();$ui.Focus='';$ui.Inspect='';$ui.Candidates=@();$ui.Outcomes=@{};$ui.Approvals.Clear()
                $ui.BatchId='';$ui.PendingAction=$null;$ui.Rollout=$null
            }
            $ui.Event=$last;$ui.Seats=@($last.Seats);$ui.Route=$last.ConnectionType;$ui.Source=$last.ActiveAddress
            $ui.MapPin=Get-EventMapPin4
            $ui.Ledger=@(Get-ServiceLedger4)
            $ui.GameLedger=@()
            try {$ui.GameLedger=@(Get-GameLedger4)}catch{Notice 'Game observation history needs review. Original records have been left in place.' $bad}
            if ($ui.Remaining) {
                $ui.Candidates=@($ui.Remaining | Where-Object {$_.EventFingerprint -ceq $last.Fingerprint})
                $ui.Remaining=@()
            }
            if($ui.Seats.Count -and !$ui.Focus -and $prior -ne $next){$ui.Focus=$ui.Seats[0].Host;$ui.Selected=@($ui.Focus)}
            if(!$ui.Seats.Count){$ui.Page='Deployment'}
            if(!$last.KeyLoaded){
                $ui.Status=@{};$ui.Idle=@{};$ui.Reports=@{};$ui.Servicing=@{};$ui.ExpiredService=@{}
            }
            if(!$last.KeyLoaded -or !$ui.Seats.Count){
                if($ui.NoticeRead -eq 'Roster' -or ($last.Exists -and !$last.KeyLoaded)){Show-RosterHint4}
            } elseif (!$ui.Candidates.Count) {Read-Seats}
            elseif ($ui.NoticeRead -eq 'Roster'){Notice 'Compare the station identity in person.' $accent}
            $ui.Dirty=$true
        }
        Routes {
            # .Address on an array is a CLR method, not the list of IPv4 properties.
            $signature=@($data|ForEach-Object {"$($_.ConnectionType)-$($_.Address)"}) -join '/'
            if($signature -ne $ui.Links -or (!$signature -and $ui.Route)){
                $ui.Links=$signature;$ui.Route=$data[0].ConnectionType;$ui.Source=$data[0].Address
                Render-Connection
                if($ui.Auto -and $ui.Event.KeyLoaded){$ui.Last=[datetime]::MinValue}
            }
        }
        Query {
            if ($isRead) {
                if(!$last -or $last.Host -cne $n){throw 'Unexpected station reply.'}
                if(!$ui.Server -and $last.Ok){
                    $ui.Local=$last
                    Start-PendingVideo4 $last
                }
                if ($last.ConnectionType -and $ui.Server -and $ui.Source -ne $last.SourceIP) {$ui.Route=$last.ConnectionType;$ui.Source=$last.SourceIP;Render-Connection}
                Save-Reading $n $last ($o.Action -ne 'Status')
                if ($o.RolloutId){Complete-RolloutCheck4 $o $last}
                if ($o.Action -ne 'Status'){Log-Action "$n readiness" (Readiness $n)}
                if($ui.Page -notin 'Management','Deployment' -or $o.Action -ne 'Status'){$ui.Dirty=$true}
                if(!$ui.Server -and $ui.PendingLocal){$ui.PendingLocal=$false;$ui.Dirty=$true}
                if(!$last.Ok){Notice "$n   $($last.Detail)" $bad}
            } else {
                if ($o.Action -notin 'CheckUpdates','Message'){
                    $ui.Reports.Remove($n)
                    $ui.UpdateAt.Remove($n)
                    $ui.Last=[datetime]::MinValue
                    $ui.RefreshAfterAction=$true
                    if($o.Action -in 'PublishMap','PublishPreset','Apply','Restore','EnableDefault','DisableDefault','RollbackPreset','ApplyVideo','RestoreVideo','Launch','Join'){$ui.Infos.Remove($n)}
                }
                if ($last.GameInfo -or $o.Action -eq 'CheckUpdates'){Set-GameReading4 $n $last.GameInfo -Online:($o.Action -eq 'CheckUpdates' -and $last.Ok)}
                if (!$last.Ok){$ui.Idle.Remove($n)}
                Notice "$n   $($last.Detail)" $(if($last.Ok){$good}elseif($o.Action -eq 'Join'){$accent}else{$bad})
                if ($o.Action -eq 'Message'){Log-Action "$n Message" $(if($last.Ok){'Accepted'}else{'Refused'})}
                else {Log-Action "$n $($o.Action)" $last.Detail}
                $ui.Dirty=$true
            }
        }
        Import {$ui.Candidates=$data;$ui.Dirty=$true;Notice 'Compare the station identity in person.' $accent}
        Material {$ui.Material=$last.Material;$ui.Adapters=@($last.Adapters);$ui.Dirty=$true}
        Rdp {
            if(CheckPrompt 'Remote Desktop' "$n   /   $($last.Address)    Windows thumbprint    $($last.Thumbprint)    Compare this value in Windows. The local session can be interrupted."){
                $o.Request.Payload=$last.Thumbprint
                Start-RecipientCheck4 $o.Request
            }
        }
        VendorPackage {
            $text="Verified $($last.Tool) $($last.Version) from $($last.Publisher). Needs local action."
            Log-Action 'Vendor tool' $text;Notice $text $good
            [void][Windows.MessageBox]::Show($w,"$text`r`n`r`n$($last.Path)`r`nSHA-256  $($last.Hash)`r`n`r`nCheck the exact model and close other installers before starting setup locally. No setup program was run.",'Verified installer')
        }
        DriverRecovery {
            $ui.RecoveryPath=$last.Path
            $text="Verified $($last.Driver.Provider) $($last.Driver.Version) for $($last.Driver.Hardware). $($last.Detail)"
            Log-Action 'Recovery folder' $text;Notice $text $good
            [void][Windows.MessageBox]::Show($w,"$text`r`n`r`n$($last.Path)\Files\$($last.Driver.Inf)`r`n`r`nNo driver was installed.",'Offline driver verification')
            $ui.Dirty=$true
        }
        DriverArchive {
            $ui.DriverHash=$last.SHA256
            $ui.ServiceView='Drivers'
            $text="Verified $($last.Driver.Provider) $($last.Driver.Version) for $($last.Driver.Hardware). SHA-256 $($last.SHA256)"
            Log-Action 'Driver package' $text;Notice $text $good
            [void][Windows.MessageBox]::Show($w,"$text`r`n$($last.Path)",'Keep the independent driver package digest')
            $ui.Dirty=$true
        }
        Preset {
            $text="Prepared $($last.Folder)   SHA-256   $($last.ManifestHash)"
            $ui.PresetHash=$last.ManifestHash;Log-Action 'Preset' $text;Notice $text $good
            [void][Windows.MessageBox]::Show($w,$text,'Record the manifest hash')
            $ui.Dirty=$true
        }
        {$_ -in 'Enroll','Local'} {
            $captureNote=if ($kind -eq 'Enroll' -and $last.PSObject.Properties['CaptureNote']){$last.CaptureNote}
            if ($last.Identity){$last=$last.Identity}
            $text=if ($last.Fingerprint) {"Verified $($last.Seat)   $($last.Fingerprint)   $($last.ExportPath)   $($last.ExportError)"}
                elseif ($last.Detail){$last.Detail}else{[string]$last}
            if ($captureNote){$text+="   $captureNote"}
            if ($o.Action -ceq 'ApplyManagedVideo' -and $last.Ok -and $last.Games.Video -cmatch '^([1-9][0-9]*) of \1 quality fields match$'){
                $ui.VideoCheck=$null
            }
            if($last.Games -and $last.Games.Updates){Set-GameReading4 $ui.Focus $last.Games -Online:($o.Action -in 'MaintenanceCycle','CheckUpdates' -and $last.Ok)}
            if ($o.Action -eq 'MaintenanceCycle' -and !$last.Ok){$ui.ServiceUntil=$null}
            $ui.Message=$text;Log-Action "$kind $($o.Action)" $text;Notice $text $(if ($last.Ok -eq $false -or $last.ExportError){$bad}else{$good})
            $ui.Dirty=$true
            if ($kind -eq 'Enroll' -or $o.Action -in 'Wifi','Withdraw','FinishCleanup','Initialize','Verify','SshAuto','Repair','InstallPreset','SteamOn','SteamOff','EnableDefault','DisableDefault','EnableRdp','DisableRdp','ApplyNotices','RestoreNotices','StartCapture','StopCapture','RepairChrome','RestoreChrome','ImportMap','PolicyOn','PolicyOff'){
                $ui.Reports.Remove($ui.Focus)
                $ui.Material=$null;$ui.PendingLocal=$true
                if ($kind -eq 'Enroll') {Read-Seats Readiness}else{Read-Seats}
            }
        }
        default {
            Notice "$kind   $last" $good;Log-Action "$kind $($o.Action)" "$last"
            if ($kind -eq 'Trust') {
                $ui.Remaining=@($ui.Candidates|Where-Object Host -ne $o.Seat.Host)
            }
            if ($kind -in 'Trust','Retire','Wifi','Event' -and $o.Action -ne 'Preflight'){$ui.Candidates=@();Read-Roster4}
        }
    }
}
function Tick-Maintenance4($now){
    if (!$ui.ServiceUntil -or $ui.Demo -or $ui.Server -or $ui.Admin){return}
    if ($now -ge $ui.ServiceUntil -or $ui.Local.Games -or $ui.Local.Session -ne 'User' -or (Get-State $ui.Focus) -notin 'Online','Review'){
        $ui.ServiceUntil=$null;$ui.Dirty=$true
        Log-Action 'Maintenance' 'Window ended or player session changed. Check download queues locally.'
        Notice 'Automatic maintenance ended. Check launcher queues.' $accent
        return
    }
    if($now -ge $ui.NextPatch){
        $ui.NextPatch=$now.AddMinutes(10)
        Run-Job4 Local @{Action='MaintenanceCycle'}
    }
}
function Tick-Studio {
    if($ui.Lock){return};$ui.Lock=$true
    try {
        # Drain the private sender even while another page is visible.
        if ($ui.Server -and $ui.NetworkDesk.Process) {
            try {Update-NetworkDesk4 $ui.NetworkDesk}
            catch {Set-NetworkState4 $ui.NetworkDesk 'Check sender status' $_.Exception.Message $bad}
        }
        $now=Get-Date
        foreach($job in @($ui.Jobs.ToArray())){
            if(!$job.Handle.IsCompleted){continue}
            [void]$ui.Jobs.Remove($job)
            try {
                $reply=@($job.PS.EndInvoke($job.Handle)) | Select-Object -Last 1
                if(!$reply) {throw "Worker stopped. $($job.PS.Streams.Error | Select-Object -Last 1)"}
                Complete-Job4 $job $reply
            } catch {
                if ($job.O.JobId -or $job.O.RolloutId -or $job.O.ProgressPoll){$ui.Rollout=$null;Stop-Approval4 $job.O.Seat.Host}
                Notice $_.Exception.Message $bad;Log-Action $job.Kind $_.Exception.Message
            }
            finally {$job.PS.Dispose()}
        }
        if($ui.PendingAction){Submit-Recipients4}
        Watch-Service4 $now
        $pending=@($ui.Jobs|Where-Object {$_.Kind -notin 'Routes','Terminal'}).Count
        if ($ui.PendingCount -gt 0 -and !$pending) {$ui.Last=$now}
        if (!$pending -and $ui.RefreshAfterAction){
            $ui.RefreshAfterAction=$false
            $ui.Last=[datetime]::MinValue
        }
        $ui.PendingCount=$pending
        if ($pending -and $ui.Dirty -and $ui.Page -in 'Overview','Diagnostics','Monitoring','Servicing','Activity' -and (!$ui.LastDraw -or ($now-$ui.LastDraw).TotalSeconds -gt 2)){
            Render-Page -Refresh
            $ui.LastDraw=$now
        }
        if (!$pending -and $ui.Dirty) {
            $ui.Dirty=$false;Render-Page -Refresh
        }
        if (!$pending -and $ui.NoticeRead) {
            if ($ui.NoticeRead -eq 'Status') {Notice 'Station status updated.'}
            elseif ($ui.NoticeRead -in 'Readiness','Diagnostics') {
                if ($ui.Page -eq 'Diagnostics' -and $ui.Reports.Count) {
                    $pass=0;$suppressed=0
                    foreach ($seat in $ui.Seats) {
                        $checks=@(Get-Checks $seat.Host)
                        if ((Readiness $seat.Host $checks) -eq 'PASS'){$pass++}
                        $suppressed+=@($checks|Where-Object Suppressed).Count
                    }
                    $note=if ($suppressed){" $suppressed reviews suppressed."}else{''}
                    Notice "$pass of $($ui.Seats.Count) registered stations passed.$note Inspect remaining checks before play." $(if($pass -eq $ui.Seats.Count -and !$suppressed){$good}else{$accent})
                } else {Notice 'Checks finished. Review the results in Diagnostics.'}
            }
        }
        if($ui.Queue -and !$pending){$q=$ui.Queue;$ui.Queue=$null;Read-Seats $q.Action $q.Names}
        $ui.Clock.Text=if ($pending){"$pending pending   /   $($now.ToString('HH:mm:ss'))"}else{$now.ToString('HH:mm:ss')}
        if ($ui.Demo){return}
        if(($now-$ui.RouteTime).TotalSeconds -ge 5) {
            $ui.RouteTime=$now
            if ($ui.Server -and $ui.Event.Exists -and !@($ui.Jobs|Where-Object {$_.Kind -notin 'Query','Terminal'}).Count){Run-Job4 Routes @{}}
            foreach ($seat in $ui.Seats) {
                if((Get-State $seat.Host) -eq 'Stale' -and $ui.Warnings[$seat.Host] -ne 'Stale'){
                    Stop-Approval4 $seat.Host;$ui.Warnings[$seat.Host]='Stale';$ui.Dirty=$true
                    Log-Action $seat.Host 'Telemetry stale. Station protected.'
                }
            }
        }
        if ($pending){Read-DuringScan4 $now}else{Tick-Maintenance4 $now}
        if ($ui.Auto -and !$pending -and ($now-$ui.Last).TotalSeconds -ge 30 -and (!$ui.Server -or $ui.Event.KeyLoaded)){Read-Seats}
    } finally {$ui.Lock=$false}
}
