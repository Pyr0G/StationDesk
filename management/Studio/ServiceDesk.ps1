function Get-ServiceFile4 {
    if ($ui.Server){return Get-EventDataPath4 jobs}
    return "$(DataDir)\station-jobs.json"
}
function Get-ServiceLedger4 {
    if ($ui.Demo -or ($ui.Server -and !$ui.Event.Fingerprint)){return}
    $file=Get-ServiceFile4
    if ([IO.File]::Exists($file)){
        Assert-StudioGamePath $file
        if ([IO.FileInfo]::new($file).Length -gt 4MB){throw 'Archive the previous event maintenance history before continuing.'}
        $rows=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
        foreach($row in $rows){
            if ($row.Id -cnotmatch '^[a-f0-9]{32}\z' -or $row.Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z'){throw 'Invalid saved job identifier.'}
            $row
        }
    }
}
function Save-ServiceLedger4 {
    if ($ui.Demo){throw 'Preview cannot save maintenance jobs.'}
    $file=Get-ServiceFile4
    $data=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @($ui.Ledger) -Depth 5 -Compress))
    $tmp="$file.$([guid]::NewGuid().ToString('N')).tmp"
    Assert-StudioGamePath $file -MissingOK
    try {
        [IO.File]::WriteAllBytes($tmp,$data)
        if ([IO.File]::Exists($file)){[IO.File]::Replace($tmp,$file,[NullString]::Value)}
        else {[IO.File]::Move($tmp,$file)}
    } finally {if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
}
function Get-RolloutHardware4($Record) {
    $hw=$Record.Hardware
    if (!$hw.Ok -or !$hw.At -or $hw.At -gt (Get-Date) -or ((Get-Date)-$hw.At).TotalMinutes -gt 30 -or !$hw.Rows){return ''}
    $base=Get-MaintenanceGroup4 $Record
    if (!$base){return ''}
    $sig=@(foreach($row in $hw.Rows){
        if ($row.Name -in 'Net','SCSIAdapter','HDC','Media','System','Operating system','DiskDrive','Hardware signature'){
            "$($row.Name)|$(($row.Detail -split '   /   ')[-1])"
        }
    })
    if ($hw.Rows.Name -contains 'More results' -or $hw.Rows.Name -notcontains 'Hardware signature'){return ''}
    return Get-StudioGameHash ([Text.Encoding]::UTF8.GetBytes($base+'|'+(($sig|Sort-Object)-join '|')))
}
function Register-ServiceRecord4($Data,$Row,[datetime]$Reviewed) {
    $n=$Data.Seat.Host;$key=Get-MaintenanceKey4 $Data.Seat
    $cutoff=$Reviewed.AddMinutes(15)
    if ($cutoff -le (Get-Date) -or $Reviewed -gt (Get-Date)){throw 'Approval expired. Review the current offer.'}
    $Data.JobId=[guid]::NewGuid().ToString('N')
    $Data.ExpiresUnix=[string]([DateTimeOffset]$cutoff).ToUnixTimeSeconds()
    if ($ui.Server){
        $Data.Authority=$ui.Approvals;$Data.Ticket=$Data.JobId;$Data.Expires=$cutoff.ToUniversalTime()
        if ($ui.Status){$Data.ExpectedBoot=[string]$ui.Status[$n].BootId;$Data.ExpectedClient=[string]$ui.Status[$n].ClientBuild}
        $ui.Approvals[$n]=$Data.Ticket
    }
    $entry=[pscustomobject]@{Id=$Data.JobId;Seat=$n;Identity=$key;Action=$Data.Action;Token=$Data.Message
        Hardware=Get-RolloutHardware4 $ui.Servicing[$key];At=[datetime]::UtcNow.ToString('s');State='Approved'
        Detail=$Row.Detail;Qualified=$false;Qualification=''}
    $ui.Ledger=@($entry)+@($ui.Ledger|Where-Object {$_})
    Save-ServiceLedger4
}
function Complete-ServiceRecord4($Options,$Snapshot) {
    $entry=$ui.Ledger|Where-Object Id -ceq $Options.JobId|Select-Object -First 1
    if (!$entry){throw 'Job record missing. Read station history before continuing.'}
    $entry.Detail=$Snapshot.Text
    $entry.State=if (!$Snapshot.Ok){'Review'}elseif ($Snapshot.Text -match 'Restart required'){'Restart required'}else{'Complete'}
    if ($ui.Approvals[$entry.Seat] -ceq $Options.JobId){$ui.Approvals.Remove($entry.Seat)}
    if ($entry.State -ne 'Complete'){$ui.Rollout=$null;Notice 'Rollout stopped. Read station history and recheck hardware before continuing.' $accent}
    Save-ServiceLedger4
}
function Sync-ServiceRecord4($Seat,$Rows) {
    $key=Get-MaintenanceKey4 $Seat;$changed=$false
    foreach($row in $Rows){
        $parts=$row.Detail -split '   /   ',4
        if ($parts.Count -lt 4 -or $parts[1] -cnotmatch '^[a-f0-9]{32}\z'){continue}
        $entry=$ui.Ledger|Where-Object {$_.Id -ceq $parts[1] -and $_.Identity -ceq $key -and $_.Token -ceq $parts[2]}|Select-Object -First 1
        if (!$entry -or $entry.Qualified -or $entry.State -eq $row.Status -or $entry.Action -cne $row.Name){continue}
        # A progress poll can return after the final response, even across a reconnect.
        # Never roll a terminal result back to an earlier step.
        $order=@{'Approved'=0;'Scanning'=1;'Downloading'=2;'Installing'=3;'Verifying'=4;'Restart required'=5}
        if ($entry.State -in 'Complete','Reconciled','Cancelled','Failed'){continue}
        if (!$order.ContainsKey($row.Status) -and $row.Status -cnotin 'Review','Complete','Reconciled','Cancelled','Failed'){continue}
        if ($order.ContainsKey($row.Status) -and $order.ContainsKey($entry.State) -and $order[$row.Status] -lt $order[$entry.State]){continue}
        $entry.State=$row.Status;$entry.Detail=$parts[3];$changed=$true
    }
    if ($changed){Save-ServiceLedger4}
}
function Test-QualifiedPilot4($Row,$Group){
    $token=if ($Row.Name -eq 'Cached driver'){($Row.Detail -split ' ')[0]}else{$Row.Status}
    $action=if ($Row.Name -eq 'Cached driver'){'InstallDriver'}else{'InstallWindows'}
    return $Group -and @($ui.Ledger|Where-Object {
        $_.Qualified -eq $true -and $_.Hardware -ceq $Group -and $_.Token -ceq $token -and $_.Action -ceq $action -and
        $_.State -in 'Complete','Reconciled' -and $_.Identity -ceq (Get-MaintenanceKey4 (Get-Seat4 $_.Seat))
    }).Count -gt 0
}
function Confirm-Pilot4($Entry){
    $seat=Get-Seat4 $Entry.Seat
    if (!$seat -or $Entry.Identity -cne (Get-MaintenanceKey4 $seat) -or $Entry.State -notin 'Complete','Reconciled'){throw 'Reconcile the pilot and verify this station identity first.'}
    $record=$ui.Servicing[$Entry.Identity]
    $hardware=Get-RolloutHardware4 $record
    $cutoff=[datetime]::SpecifyKind([datetime]::Parse($Entry.At),[DateTimeKind]::Utc)
    if (!$hardware -or $hardware -cne $Entry.Hardware -or $record.Hardware.At.ToUniversalTime() -le $cutoff -or
        !$record.ScanWindows.Ok -or $record.ScanWindows.At.ToUniversalTime() -le $cutoff -or
        $record.ScanWindows.At -gt (Get-Date) -or ((Get-Date)-$record.ScanWindows.At).TotalMinutes -gt 15 -or
        $record.ScanWindows.Rows.Name -contains 'More results' -or
        ($Entry.Action -eq 'InstallWindows' -and $record.ScanWindows.Rows.Status -contains $Entry.Token) -or
        @($record.ScanWindows.Rows|Where-Object {$_.Name -eq 'Restart' -and $_.Status -eq 'Clear'}).Count -ne 1 -or
        @($record.Hardware.Rows|Where-Object {$_.Name -eq 'Device faults' -and $_.Status -eq 'PASS'}).Count -ne 1){
        throw 'Read new hardware and scan again. Check device faults, hardware group and restart status.'
    }
    Assert-Eligible @($Entry.Seat) Message
    if (!(CheckPrompt "Qualify $($Entry.Seat)" "Confirm the approved revision, active driver, Ethernet, display refresh, audio, game launch, anti-cheat and renewed SSH access on this pilot. $($Entry.Token)")){return}
    $Entry.Qualified=$true;$Entry.Qualification=[datetime]::UtcNow.ToString('s')
    Save-ServiceLedger4
    Log-Action "Pilot $($Entry.Seat)" "Operator verified $($Entry.Token)"
    Render-Page
}
function Read-ServiceOffer4($Record,$Action,$Token,$Time){
    if ($Action -ceq 'InstallDriver'){return Assert-DriverReview4 $Record @{At=$Time;Token=$Token}}
    if ($Action -ceq 'InstallWindows'){return Assert-MaintenanceReview4 $Record $Token $Time}
    throw 'Invalid install request.'
}
function Start-ServiceBatch4($Request,[switch]$Pilot) {
    $names=@($ui.Selected)
    if (!$ui.Server -or !$names.Count -or $ui.Rollout -or $ui.PendingAction -or (Busy4)){throw 'Select matching idle stations after finishing current work.'}
    $action=if ($Request.Action -eq 'InstallDriver' -or $Request.Type -eq 'InstallDriver'){'InstallDriver'}else{'InstallWindows'}
    $spec=New-RecipientRequest4 $action $Request.Token
    $items=@(foreach ($n in $names){
        $seat=Get-Seat4 $n
        $key=Get-MaintenanceKey4 $seat
        $record=$ui.Servicing[$key]
        $time=if ($action -eq 'InstallDriver'){$record.Hardware.At}else{$record.ScanWindows.At}
        $row=Read-ServiceOffer4 $record $action $Request.Token $time
        $group=Get-RolloutHardware4 $record
        if (!$group){throw "$n needs a fresh, complete hardware inventory."}
        if ($Pilot){
            if ($names.Count -ne 1 -or $Request.Key -cne $key -or $Request.At -ne $time){throw 'Pilot selection or offer changed.'}
        } elseif (!(Test-QualifiedPilot4 $row $group)){throw "$n needs an approved pilot for this hardware and revision."}
        @{Key=$key;Name=$n;Time=$time;Group=$group;Boot=$spec.Boots[$n];Client=$spec.Clients[$n];Detail=$row.Detail;Checked=$false;Sent=$false}
    })
    if (!$Pilot){
        $summary=($items|ForEach-Object {"$($_.Name)    $($_.Detail)"}) -join [Environment]::NewLine
        $question="Install $($Request.Token) sequentially on $($names -join ', ')? Check power, recovery media and saved work. A failure, lost contact, expired reading, restart or changed approval stops remaining work. Windows can enforce its own deadlines."
        if (!(CheckPrompt 'Roll out approved update' ($question+[Environment]::NewLine+$summary))){return}
    }
    Assert-CurrentRecipients4 $spec
    $ui.Rollout=@{Id=$spec.Id;Action=$action;Pilot=[bool]$Pilot;Items=$items;Token=$Request.Token;Names=$names;Stamp=$spec.Stamp;LastRefresh=Get-Date}
    Step-ServiceBatch4
}
function Complete-RolloutCheck4($Options,$Reading){
    $queue=$ui.Rollout
    if (!$queue -or !$Options.RolloutId -or $Options.RolloutId -cne $queue.Id){return}
    $name=$Options.Seat.Host
    $item=$queue.Items|Where-Object Name -ceq $name|Select-Object -First 1
    if (!$item){return}
    if (!$Reading.Ok -or $Reading.Host -cne $name -or $Reading.BootId -cne $item.Boot -or [string]$Reading.ClientBuild -cne $item.Client -or
        $Reading.Games -or $Reading.ServiceState -cne 'Idle' -or !$ui.Idle[$name]){
        $ui.Rollout=$null
        Notice "Rollout paused. Check $name and confirm idle status again." $bad
        Log-Action 'Rollout interrupted' "$name lost verified idle status."
        return
    }
    if ($Options.BeforeInstall){$item.Checked=$true}
}
function Step-ServiceBatch4 {
    $queue=$ui.Rollout
    if (!$queue -or (Busy4)){return}
    try {
        if (!$queue.Items.Count){$ui.Rollout=$null;Notice 'Installation finished. Rescan and verify each station.' $good;return}
        if (!$ui.Event.KeyLoaded -or ($ui.Selected -join ',') -cne ($queue.Names -join ',') -or
            (Get-RecipientStamp4 $queue.Names) -cne $queue.Stamp){throw 'Rollout recipients changed.'}
        $item=$queue.Items[0];$n=$item.Name;$record=$ui.Servicing[$item.Key]
        Assert-Eligible @($n) $queue.Action
        if ($item.Client -cne [string]$ui.Status[$n].ClientBuild){throw "$n client package changed. Verify this station."}
        if ($item.Boot -cne $ui.Status[$n].BootId){throw "$n restarted. Check this station."}
        $row=Read-ServiceOffer4 $record $queue.Action $queue.Token $item.Time
        if ($row.Detail -cne $item.Detail -or (Get-RolloutHardware4 $record) -cne $item.Group -or
            (!$queue.Pilot -and !(Test-QualifiedPilot4 $row $item.Group))){throw "$n hardware or pilot approval changed."}
        if (!$item.Sent){
            $item.Sent=$true
            Run-Job4 Query @{Seat=Get-Seat4 $n;Action='Status';RolloutId=$queue.Id;BeforeInstall=$true}
            Notice "Rechecking $n before installation." $accent
            $ui.Dirty=$true
            return
        }
        if (!$item.Checked){throw "No verified preflight response from $n."}
        $data=@{Seat=Get-Seat4 $n;Action=$queue.Action;Message=$queue.Token}
        Register-ServiceRecord4 $data $row $item.Time
        $queue.Items=@($queue.Items|Select-Object -Skip 1)
        $ui.Idle.Remove($n)
        $record.Remove('ScanWindows')
        $ui.Reports.Remove($n)
        Run-Job4 Query $data
        Log-Action "$n Approved $($data.Message)" $row.Detail
        $ui.Dirty=$true
    } catch {
        if ($n){Stop-Approval4 $n}
        $ui.Rollout=$null
        Notice "Rollout paused. $($_.Exception.Message)" $bad
        Log-Action 'Rollout interrupted' $_.Exception.Message
        $ui.Dirty=$true
    }
}
function Watch-Service4($now){
    if ($ui.Demo){return}
    if ($ui.Rollout -and !(Busy4)){Step-ServiceBatch4}
    # Installers may run longer than the 120 second status window. Keep
    # waiting seats fresh. Each installation still needs a separate final probe.
    if ($ui.Rollout -and ($now-$ui.Rollout.LastRefresh).TotalSeconds -ge 35 -and
        !@($ui.Jobs|Where-Object {$_.O.RolloutId}).Count){
        $ui.Rollout.LastRefresh=$now
        foreach ($pending in $ui.Rollout.Items){
            Run-Job4 Query @{Seat=Get-Seat4 $pending.Name;Action='Status';RolloutId=$ui.Rollout.Id}
        }
    }
    if ($ui.LastProgress -and ($now-$ui.LastProgress).TotalSeconds -lt 8){return}
    $ui.LastProgress=$now
    foreach($job in @($ui.Jobs|Where-Object {$_.O.JobId})){
        if (@($ui.Jobs|Where-Object {$_.O.ProgressPoll}).Count){return}
        Run-Job4 $job.Kind @{Seat=$job.O.Seat;Action='ServiceHistory';ProgressPoll=$true}
    }
}
function Invoke-ServicingDesk4($arg){
    if ($ui.Demo){Notice 'Isolated preview. No job started.' $accent;return}
    if (!$ui.Server -and !$ui.Admin){throw 'Administrator tools required.'}
    if ($arg.Action -eq 'Pause'){
        $ui.Rollout=$null
        Cancel-Recipients4
        Log-Action 'Rollout paused' 'Remaining approvals revoked. Recheck active work before proceeding.'
        Render-Page;return
    }
    if ((Busy4) -or $ui.Rollout){throw 'Finish or pause current work first.'}
    switch ($arg.Action) {
        CloseFailed {
            if ($ui.Server -or !$ui.Admin -or $arg.Id -cnotmatch '^[a-f0-9]{32}\z'){throw 'Use Administrator tools at the physical station.'}
            $name=$ui.Focus
            $question="Review $($arg.Id) on $name in Windows Update history and Device Manager. Confirm the installer stopped, previous drivers are recovered if needed and no restart is pending. This records a failure and allows a new review. It cannot certify or undo the install."
            if (CheckPrompt 'Close unresolved job as failed' $question){
                Run-Job4 Local @{Seat=Get-Seat4 $name;Action='CloseFailed';ReviewId=$arg.Id}
            }
        }
        Qualify {Confirm-Pilot4 $arg.Entry}
        Rollout {Start-ServiceBatch4 $arg}
        {$_ -in 'Hardware','ScanWindows','ServiceHistory','Reconcile'} {
            if (!$ui.Server){$names=@($ui.Focus)}else{$names=@($ui.Selected)}
            if (!$names.Count){throw 'Select at least one station.'}
            if ($ui.Server -and !$ui.Event.KeyLoaded){throw 'Load the event key.'}
            $ui.ServiceView=switch($arg.Action){Hardware{'Inventory'} ScanWindows{'Updates'} default{'History'}}
            foreach ($n in $names){
                Run-Job4 $(if($ui.Server){'Query'}else{'Local'}) @{Seat=Get-Seat4 $n;Action=$arg.Action}
            }
            Notice "$($arg.Action) requested for $($names -join ', ')."
            Render-Page
        }
    }
}
function Draw-ServiceDesk4($parent){
    if (!$ui.Server -and !$ui.Admin){return}
    $bar=Panel $parent wrap '0,1,0,6'
    foreach ($section in $serviceViews4.Keys){
        Btn $bar $serviceViews4[$section] serviceView $section $(if($ui.ServiceView -eq $section){'selected'}else{'ghost'})
    }
    $p=Card $parent 'Maintenance window' 'Read hardware first. Review each offer and qualify a pilot for each hardware group. Windows may enforce its own restart deadlines.'
    $r=Panel $p wrap
    Btn $r 'Hardware inventory' jobs4 @{Action='Hardware'}
    Btn $r 'Scan Windows Update' jobs4 @{Action='ScanWindows'} primary
    Btn $r 'Read job history' jobs4 @{Action='ServiceHistory'}
    Btn $r 'Reconcile' jobs4 @{Action='Reconcile'}
    Btn $r 'Export inventory' exportInventory
    if ($ui.ExpiredService -and $ui.ExpiredService.Count){
        Txt $p 'Expired checks are available for CSV export only. Read hardware and scan again before reviewing an install. A new check replaces the expired record for that station.' 13 $accent
    }
    if ($ui.Rollout){
        Btn $r 'Pause rollout' jobs4 @{Action='Pause'} danger
        $waiting=@($ui.Rollout.Items | ForEach-Object Name)
        $description=if ($waiting.Count){"Waiting for approval checks on $($waiting -join ', ')."}else{'Waiting for the current result.'}
        Txt $p "$($ui.Rollout.Action)    $description Pausing cancels remaining work. Windows finishes any installation already in progress." 13 $accent
    }
    if ($ui.Server -and $ui.ServiceView -eq 'Updates') {
        $r=Panel $p wrap
        Btn $r 'Exclude drivers temporarily' send PolicyOn
        Btn $r 'Restore driver policy' send PolicyOff
        foreach($n in $ui.Selected){
            $entry=$ui.Servicing[(Get-MaintenanceKey4 (Get-Seat4 $n))]
            $scan=if($entry.ScanWindows){"$($entry.ScanWindows.At.ToString('HH:mm'))   $($entry.ScanWindows.Text)"}else{'Scan pending'}
            $hw=Get-RolloutHardware4 $entry
            $bucket=if($hw){$hw.Substring(0,8)}else{'No group'}
            $row=Panel $p dock '0,4,0,0'
            Btn $row "$n    /    $bucket" details $n $(if ($n -eq $ui.Focus){'selected'}else{'tiny'})
            Txt $row $scan 13 $(if ($entry.ScanWindows.Ok){$good}elseif($entry.ScanWindows){$bad}else{$muted})
        }
    }
    if ($ui.Server -and $ui.ServiceView -ne 'Updates' -and $ui.Selected.Count -gt 1){
        $r=Panel $p wrap '0,6,0,0'
        Txt $r 'Show details for' 13 $muted SemiBold '0,0,9,8'
        foreach($n in $ui.Selected){Btn $r $n details $n $(if ($n -eq $ui.Focus){'selected'}else{'tiny'})}
    }
    if ($ui.ServiceView -eq 'Updates'){Draw-Maintenance4 $parent;return}
    if ($ui.ServiceView -eq 'History' -and $ui.Ledger.Count){
        $p=Card $parent 'Recent jobs' 'After a disconnection, read the station journal and reconcile the existing job. Restarts require separate approval under Management.'
        foreach($row in @($ui.Ledger|Select-Object -First 12)){
            Pair $p "$($row.Seat)    $($row.Action)    $($row.At) UTC" $row.State $(if($row.State -in 'Complete','Reconciled'){$good}else{$accent})
            Txt $p "$($row.Token)    /    $($row.Id)" 12 $dim Normal '0,2' $true
            Txt $p $row.Detail 13 $muted Normal '0,3,0,9'
            if($row.Qualified){Txt $p 'Pilot verified by operator' 13 $good}
            elseif ($ui.Server -and $row.Hardware -and $row.State -in 'Complete','Reconciled'){Btn (Panel $p wrap) 'Confirm physical pilot checks' jobs4 @{Action='Qualify';Entry=$row}}
        }
    }
    if (!$ui.Focus){Txt $p 'Select a station to see details.' 13 $accent;return}
    $rec=$ui.Servicing[(Get-MaintenanceKey4 (Get-Seat4 $ui.Focus))]
    if ($ui.ServiceView -eq 'Inventory'){Draw-Inventory4 $parent $rec;return}
    if ($ui.ServiceView -eq 'Drivers'){Draw-DriverDesk4 $parent $rec;return}
    if ($ui.ServiceView -eq 'History' -and !$rec.Journal){Txt $p 'Read job history to retrieve the station journal.' 13 $muted;return}
    if ($ui.ServiceView -eq 'History'){
        $p=Card $parent "$($ui.Focus)   /   Station history" $rec.Journal.Text
        foreach($j in $rec.Journal.Rows){
            Pair $p $j.Name $j.Status $accent;Txt $p $j.Detail 13 $muted
            if (!$ui.Server -and $ui.Admin -and $j.Status -in 'Review','Restart required','Installing','Verifying'){
                $id=($j.Detail -split '   /   ',4)[1]
                if ($id -cmatch '^[a-f0-9]{32}\z'){
                    Btn (Panel $p wrap) 'Close as failed after local review' jobs4 @{Action='CloseFailed';Id=$id} danger
                }
            }
        }
        return
    }
    $p=Card $parent 'Frame capture' 'Automatic capture starts at User sign-in and keeps the two latest local files. Start resumes a paused station. Manual stations need the cached Intel console and use ten-minute captures.'
    $r=Panel $p wrap
    if ($ui.Server){Btn $r 'Cache PresentMon' distribute CacheSensor}
    $path=if ($ui.Server){'send'}else{'local'}
    Btn $r 'Start capture' $path StartCapture
    Btn $r 'Stop capture' $path StopCapture
    foreach($n in $ui.Selected){Pair $p $n (ShowValue $ui.Status[$n].FrameCapture)}
    Btn (Panel $p wrap '0,8,0,0') 'Sensor setup' sensorGuide
}
