function Set-RailSpacing4 {
    foreach ($b in $ui.Navigation.Children){
        $b.Padding=if ($ui.CompactRail){'11,7'}else{'13,12'}
        $b.Margin=if ($ui.CompactRail){'0,0,0,3'}else{'0,0,0,6'}
    }
}
function Render-Rail {
    $ui.Navigation.Children.Clear()
    $icons=@(0xE80F,0xE90F,0xE7FC,0xE9D9,0xE9CE,0xE895,0xE896,0xE81C)
    $i=0
    foreach($page in $ui.Pages){
        if ($page -eq 'Servicing' -and !$ui.Admin -and !$ui.Server){$i++;continue}
        $active=$ui.Page -eq $page
        $b=CommandButton $page 'page' $page ghost
        $b.HorizontalContentAlignment='Left'
        $fg=if($active){$accent}else{$muted}
        if ($active){$b.Background='#372321';$b.BorderBrush='#624030'}
        $p=Panel $null line
        Txt $p ([string][char]$icons[$i]) 16 $fg Normal '0,1,13,0'
        $p.Children[0].FontFamily='Segoe MDL2 Assets'
        Txt $p $page 14 $fg SemiBold
        $b.Content=$p;Put $ui.Navigation $b;$i++
    }
    Set-RailSpacing4
}
function Render-Connection {
    $p=$ui.RailBottom;$p.Children.Clear()
    $tag=if($ui.Server){'Management link'}else{'Station role'}
    Txt $p $tag 12 $dim SemiBold '9,0,0,6'
    if ($ui.Server) {
        $route=if($ui.Route){$ui.Route}else{'No active route'}
        $fg=if($ui.Route){$good}else{$accent}
        Txt $p $route 15 $fg SemiBold '9,0,0,4'
        Txt $p (ShowValue $ui.Source) 13 $muted Normal '9,0,0,4' $true
        Txt $p $(if ($ui.Event.KeyLoaded){'Event key loaded'}else{'Event key unavailable'}) 12 $muted Normal '9,0,0,0'
    } else {
        Txt $p $(if($ui.Admin){'Administrator'}else{'Standard user'}) 14 $accent SemiBold '9,0,0,4'
        Txt $p (ShowValue $ui.Local.Address) 13 $muted Normal '9,0,0,4' $true
        if($ui.Demo){Btn $p $(if ($ui.Admin){'Preview User'}else{'Preview admin'}) rolePreview}
        elseif(!$ui.Admin){Btn $p 'Administrator tools' elevate}
    }
    Rule $p
    Txt $p $(if($ui.Demo){'Preview   /   isolated'}elseif($ui.Build){Format-StationDeskBuild4 $ui.Build}else{'StationDesk   v4.1'}) 12 $dim Normal '9,0,0,0' $true
}
function Render-Header {
    $ui.Heading.Text=$ui.Page
    $ui.Subheading.Text=switch($ui.Page){
        'Overview' {if($ui.Server){'Live station status and match protection'}else{'Local performance and session health'}}
        'Management' {if($ui.Server){'Manage selected seats and send player notices'}else{'Verify access and manage the local Windows session'}}
        'Games' {'Game files, launcher status and tournament settings'}
        'Monitoring' {'Rolling measurements and active alerts'}
        'Diagnostics' {'Hardware, Windows updates, drivers and game readiness'}
        'Servicing' {'Windows Update, drivers and installation history'}
        'Deployment' {if($ui.Server){'Windows deployment, event identity and station trust'}else{'Prepare Windows and enroll this wired station'}}
        'Activity' {'Actions and health changes during this session'}
    }
    $p=$ui.HeadButtons;$p.Children.Clear()
    if($ui.Server -and $ui.Page -notin 'Deployment','Activity'){Btn $p $(if($ui.Auto){'Auto  /  30 s'}else{'Auto paused'}) toggleAuto}
    if($ui.Page -eq 'Activity'){Btn $p 'Export activity' exportLog}
    elseif ($ui.Server -and $ui.Page -eq 'Deployment' -and $ui.DeploymentView -eq 'StationNet') {
        $ui.Subheading.Text='Send Windows over Ethernet to PCs running WinPE'
    }
    else {Btn $p 'Refresh' refresh}
    if($ui.Page -in 'Overview','Diagnostics'){Btn $p $(if($ui.Server){'Check event readiness'}else{'Run diagnostics'}) readiness $null primary}
    if($ui.Page -eq 'Monitoring'){Btn $p 'Export CSV' exportCsv $null primary}
    $p=$ui.Tools;$p.Children.Clear()
    if ($ui.Server -and $ui.Page -eq 'Deployment') {
        $tabs=Panel $p wrap '0,0,0,7'
        Btn $tabs 'Event and enrollment' deploymentView Event $(if ($ui.DeploymentView -eq 'Event') {'selected'} else {'ghost'})
        Btn $tabs 'StationNet' deploymentView StationNet $(if ($ui.DeploymentView -eq 'StationNet') {'selected'} else {'ghost'})
    }
    if ($ui.Server -and $ui.Page -in 'Management','Games','Monitoring','Diagnostics','Overview','Servicing' -and $ui.Seats.Count) {
        $bar=Panel $p wrap '0,0,0,9'
        if($ui.Page -notin 'Monitoring','Diagnostics'){
            Btn $bar 'All seats' group All;Btn $bar 'Team A' group A;Btn $bar 'Team B' group B
            if($ui.Seats.Group -contains 'Extra'){Btn $bar 'Extra' group Extra}
            Btn $bar 'Clear' group None ghost
            Txt $bar "$($ui.Selected.Count) selected" 13 $accent SemiBold '6,0,14,7'
            if($ui.Page -eq 'Overview'){Btn $bar 'Manage selection' page Management}
        }
        if ($ui.Page -ne 'Overview'){
            $row=Panel $p wrap '0,0,0,6'
            foreach($seat in $ui.Seats){
                $n=$seat.Host;$yes=if ($ui.Page -in 'Monitoring','Diagnostics'){$n -eq $ui.Focus}else{$n -in $ui.Selected}
                $b=CommandButton $n seat $n $(if($yes){'selected'}else{'tiny'})
                $b.Padding='10,6';$b.FontSize=12;$b.ToolTip="$($seat.Address) / $(Get-State $n)";Put $row $b
            }
        }
    }
}
function Draw-Kpi($parent,$label,$value,$hint,$tone) {
    $p=Box $parent '17,13'
    Txt $p $label 13 $muted SemiBold
    Txt $p $value 29 $tone SemiBold '0,2,0,1'
    Txt $p $hint 12 $dim
}
function Draw-Alerts($parent){
    $issues=@(foreach($seat in $ui.Seats){
        $n=$seat.Host;$s=Get-State $n
        if($s -in 'Review','Offline','Stale'){
            $reason=if ($s -eq 'Stale'){'No fresh reading in 120 seconds.'}else{$ui.Warnings[$n]}
            [pscustomobject]@{Name=$n;Reason=$reason;State=$s}
        }
    })
    if ($issues.Count) {
        $p=Card $parent 'Active alerts'
        foreach($issue in $issues){
            $r=Panel $p dock '0,3'
            if ($ui.Server){
                $b=CommandButton $issue.Name inspect $issue.Name tiny
                $b.Foreground=Get-Tone $issue.State;$b.Margin='0,0,13,0'
                $b.ToolTip='Inspect diagnostics without changing recipients'
                Put $r $b
            } else {Txt $r $issue.Name 13 (Get-Tone $issue.State) SemiBold '0,0,18,0' $true}
            Txt $r $issue.Reason 13 $muted
        }
    }
}
function Draw-Overview($parent) {
    if(!$ui.Server){Draw-Station $parent;Draw-Alerts $parent;return}
    $live=@($ui.Seats|Where-Object {(Get-State $_.Host) -in 'Online','Review'})
    $games=@($live|Where-Object {$ui.Status[$_.Host].Games})
    $review=@($ui.Seats|Where-Object {(Get-State $_.Host) -in 'Offline','Review','Stale'})
    $k=Tiles $parent 4
    Draw-Kpi $k 'Online' "$($live.Count) / $($ui.Seats.Count)" 'Authenticated seats' $good
    Draw-Kpi $k 'In game' $games.Count 'Active processes' $white
    Draw-Kpi $k 'Protected' ($ui.Seats.Count-$ui.Idle.Count) 'Match guard' $violet
    Draw-Kpi $k 'Attention' $review.Count 'Check these seats' $(if($review.Count){$accent}else{$good})
    foreach($group in 'A','B','Extra'){
        $seats=@($ui.Seats|Where-Object Group -eq $group)
        if(!$seats.Count){continue}
        $label=if ($group -eq 'Extra'){'Extra stations'}else{"Team $group"}
        $countLabel=if ($seats.Count -eq 1){'1 seat'}else{"$($seats.Count) seats"}
        Pair $parent $label $countLabel $dim 14 '1,8,2,10'
        $t=Tiles $parent ([Math]::Min([int]$ui.Cols,[int]$seats.Count))
        foreach($seat in $seats) {
            $n=$seat.Host;$s=$ui.Status[$n];$state=Get-State $n;$tone=Get-Tone $state
            $b=CommandButton $n seat $n
            $b.Margin='0,0,12,12';$b.Padding='14,12';$b.HorizontalContentAlignment='Stretch';$b.VerticalContentAlignment='Stretch'
            $b.Background='#EB191620';$b.BorderBrush='#393341'
            if($n -in $ui.Selected){$b.Background='#38221E';$b.BorderBrush='#FB994D'}
            $p=Panel $null
            $r=Panel $p dock
            Txt $r $state 12 $tone SemiBold '2,0,0,0'
            [Windows.Controls.DockPanel]::SetDock($r.Children[0],'Right')
            Txt $r $n 17 $white SemiBold
            $last=if ($ui.SuccessAt[$n]){$ui.SuccessAt[$n].ToString('HH:mm:ss')}else{'--'}
            Pair $p $seat.Address $last $dim 11 '0,3,0,8'
            if ($state -in 'Online','Review') {
                $game=if($s.Games){ShowValue $s.Games}else{'Desktop'}
                $mode=if($ui.Idle[$n]){'Idle'}else{'Protected'}
                Pair $p $game $mode $(if($ui.Idle[$n]){$accent}else{$violet}) 12
                $samples=@(Get-History $n Cpu 34)
                if(@($samples|Where-Object {$null -ne $_}).Count){Chart $p $samples $tone 28 $n Cpu}
                else{Txt $p 'Gathering CPU trend' 11 $dim Normal '0,6'}
                Pair $p "CPU $(ShowValue $s.Cpu '%')" "GPU $(ShowValue $s.Gpu '%')" $white 12
            } else {
                Txt $p $(if($state -eq 'Offline'){'No response'}else{'Awaiting status'}) 13 $tone SemiBold '0,12,0,13'
                Txt $p 'Protected' 12 $muted
            }
            $b.Content=$p;$b.ToolTip="$n / $state   $($s.Detail)";Put $t $b
        }
    }
    if ($ui.Seats.Count -le 3){
        $p=Card $parent 'Pilot checks' 'Verify the actual station before adding the next group. Select a label to review diagnostics.'
        foreach($seat in $ui.Seats){
            $n=$seat.Host;$s=$ui.Status[$n]
            if ((Get-State $n) -notin 'Online','Review'){$s=$null}
            $r=Panel $p dock '0,6'
            Btn $r $n inspect $n tiny
            $checks=@(Get-Checks $n)
            $state=Readiness $n $checks
            $label=if ($checks.Suppressed -contains $true) {"$state *"} else {$state}
            Txt $r $label 13 (Get-Tone $state) SemiBold '0,0,12,8'
            Txt $r "$(ShowValue $s.GpuName)    /    $(ShowValue $s.RefreshHz ' Hz')    /    $(ShowValue $s.Session)    /    $(Show-SteamSeat4 $s)" 13 $muted Normal '0,0,0,8'
        }
        $r=Panel $p wrap
        Btn $r 'Check drivers' page Servicing;Btn $r 'Game readiness' page Games
    }
    Draw-Alerts $parent
}
function Draw-Station($parent) {
    $n=$ui.Focus;$s=$ui.Status[$n]
    $state=Get-State $n
    if ($state -notin 'Online','Review'){$s=$null}
    $k=Tiles $parent 4
    Draw-Kpi $k 'Station' $n $state (Get-Tone $state)
    Draw-Kpi $k 'Frame rate' (ShowValue $s.Fps) 'FPS' $white
    Draw-Kpi $k 'Frame time' (ShowValue $s.FrameMs ' ms') 'Mean interval' $violet
    Draw-Kpi $k 'Free space' (ShowValue $s.FreeDiskGB ' GB') 'Windows drive' $accent
    $grid=Tiles $parent 2
    foreach($key in 'Cpu','Gpu'){
        $p=Box $grid
        $color=if($key -eq 'Cpu'){$good}else{$violet}
        $temp=if($key -eq 'Cpu'){$s.CpuTempC}else{$s.TempC}
        Pair $p $metrics[$key][0] (ShowValue $s.$key '%') $color 18
        $series=@(Get-History $n $key 50)
        if(@($series|Where-Object {$null -ne $_}).Count){Chart $p $series $color 68 $n $key ($null -ne $s)}
        else{Txt $p 'Waiting for samples' 13 $muted Normal '0,18'}
        Pair $p 'Temperature' (ShowValue $temp ' C') $muted
    }
    $p=Card $parent 'Windows station'
    Pair $p 'Player session' (ShowValue $s.Session)
    Pair $p 'Running games' (ShowValue $s.Games)
    Pair $p 'Launchers' (ShowValue $s.Launchers)
    Pair $p 'Network' (ShowValue $ui.Local.Address)
    Pair $p 'Deployment image' (ShowValue $s.ImageVersion)
    Pair $p 'Client package' (Format-StationDeskBuild4 $s.ClientBuild)
    Pair $p 'GPU' (ShowValue $s.GpuName)
    Pair $p 'Display' (ShowValue $s.RefreshHz ' Hz')
    Pair $p 'Steam' (ShowValue $s.SteamState)
    Pair $p "Steam seat $n" "$(Show-SteamSeat4 $s)    /    $(ShowValue $s.MapVersion)"
    Pair $p 'Vanguard' (ShowValue $s.VanguardState) (Get-Tone $s.VanguardState)
    if ($ui.Admin){Pair $p 'Enrollment' $(if($ui.Local.Enrolled){'Registered'}else{'Verify locally'})}
    $r=Panel $p wrap '0,14,0,0'
    Btn $r 'Game center' page Games primary;Btn $r 'Performance' page Monitoring;Btn $r 'Station setup' page Deployment
}
function Draw-Manage($parent) {
    if (!$ui.Server){Draw-LocalManage $parent;return}
    $p=Card $parent 'Match protection' 'Protected seats allow messages and read-only checks. Administrative sessions are independent of this guard.'
    $r=Panel $p wrap
    Btn $r 'Protect' protect;Btn $r 'Set idle' idle;Btn $r '60 s break' send Pause
    Txt $p "Idle seats    $(if ($ui.Idle.Count){($ui.Idle.Keys|Sort-Object) -join ', '}else{'None'})" 12 $accent
    $p=Card $parent 'Player announcement'
    Entry $p msg 'Message to selected stations' $ui.Draft 0 500
    $ui.Fields.msg.Add_TextChanged({$ui.Draft=$ui.Fields.msg.Text})
    Btn $p 'Send message' send Message primary
    $p=Card $parent 'Desktop wallpaper' 'Preview a JPG or PNG for the selected idle PCs. The station retains the original desktop. Lock screen settings stay unchanged.'
    $r=Panel $p wrap;Btn $r 'Choose picture' distribute SetWallpaper;Btn $r 'Restore original' send RestoreWallpaper
    foreach($n in $ui.Selected){if($ui.Status[$n].DesktopHash){Pair $p $n $ui.Status[$n].DesktopHash $muted 12}}
    $p=Card $parent 'Chrome Home and startup' "Close Chrome on the selected PCs. Reopen normally and test $(Get-EventHome4) and Alt+Home after applying."
    $r=Panel $p wrap;Btn $r 'Apply User policy' send RepairChrome;Btn $r 'Restore previous' send RestoreChrome
    $p=Card $parent 'Remote access' 'Select one station. Remote Desktop can interrupt the player. Verify the certificate before accepting a connection.'
    $r=Panel $p wrap
    Btn $r 'PowerShell via SSH' connect SSH;Btn $r 'SFTP transfer' connect SFTP;Btn $r 'Remote Desktop' connect RDP
    $p=Card $parent 'Power' 'Save work before continuing. Windows may block shutdown if a program is still open.'
    $r=Panel $p wrap;Btn $r 'Restart' send Restart danger;Btn $r 'Shut down' send Shutdown danger
}
function Draw-Monitor($parent) {
    $name=$ui.Focus;$s=$ui.Status[$name];$state=Get-State $name
    Pair $parent "$name   /   $state" 'Last 60 samples' $accent 14 '0,2,0,12'
    if($state -notin 'Online','Review'){$s=$null}
    $p=Card $parent 'Session'
    Pair $p 'Uptime' $(if ($null -ne $s.UptimeSec){[timespan]::FromSeconds($s.UptimeSec).ToString('d\.hh\:mm\:ss')}else{'--'})
    Pair $p 'Signed in' (ShowValue $s.Session)
    Pair $p 'Running games' (ShowValue $s.Games)
    Pair $p 'Launchers' (ShowValue $s.Launchers)
    if ($ui.Server){Pair $p 'Connection' "$(ShowValue $s.ConnectionType)     $(ShowValue $s.SourceIP)"}
    else {
        $r=Panel $p wrap '0,9,0,0'
        Btn $r 'Open HWiNFO64' openHwInfo
        Btn $r 'Copy log path' copyHwInfoPath
        Txt $p 'In HWiNFO64 choose Sensors-only, then Start Logging. Paste the copied path and minimize Sensors. Automatic capture cleans up completed HWiNFO logs older than seven days.' 13 $muted Normal '0,4,0,0'
    }
    $grid=Tiles $parent $(if($ui.Cols -ge 4){3}else{2})
    foreach ($key in $metrics.Keys){
        if(!$ui.Server -and $key -in 'PingMs','LossPct'){continue}
        $p=Box $grid
        $color=if($key -in 'Cpu','CpuTempC','FrameP99Ms','PingMs'){$accent}elseif($key -in 'Gpu','TempC','FrameMs','LossPct'){$violet}else{$good}
        Txt $p $metrics[$key][0] 13 $muted SemiBold
        $value=ShowValue $s.$key $metrics[$key][1]
        if ($key -eq 'PingMs' -and $null -ne $s.PingMs -and $s.PingMs -eq 0) {$value='<1 ms'}
        $lossHint=$null
        if ($key -eq 'LossPct' -and ($s.LatencySource -cne 'ICMP' -or $null -eq $s.PingMs -or $null -eq $s.LossPct)) {
            $value='--'
            $lossHint=if (!$s) {"$state / no current reading"}
                elseif ($s.LatencySource -eq 'TCP 22') {'No ICMP reply. TCP latency only.'}
                elseif ($s.LatencySource -eq 'ICMP') {'Incomplete ping sample'}
                else {'No ICMP reading'}
        }
        Txt $p $value 24 $white SemiBold '0,3,0,7'
        $values=@(Get-History $name $key);$valid=@($values|Where-Object {$null -ne $_})
        if ($valid.Count) {Chart $p $values $color 52 $name $key ($null -ne $s)}
        if ($lossHint) {
            Txt $p $lossHint 12 $muted Normal '0,3'
        } elseif (!$valid.Count){
            $hint=if ($key -eq 'CpuTempC') {'Check CPU sensor feed'}
                elseif ($key -eq 'PingMs') {'No probe response'}
                else {'No provider data'}
            Txt $p $hint 12 $dim Normal '0,3'
        } elseif (!$s) {
            Txt $p "$state / history only" 12 $muted Normal '0,3'
        }
    }
    Draw-Alerts $parent
    $p=Card $parent 'Measurement sources'
    Pair $p 'GPU' (ShowValue $s.GpuName)
    Pair $p 'GPU load' (ShowValue $s.GpuSource)
    Pair $p 'GPU temperature' (ShowValue $s.TempSource)
    Pair $p 'CPU temperature' (ShowValue $s.CpuTempSource)
    if ($s -and $null -eq $s.CpuTempC) {
        Txt $p 'For CPU temperature, enable HWiNFO shared memory or CSV logging, or run a supported hardware monitor. See Sensor setup.' 13 $muted Normal '0,4,0,6'
    }
    if ($ui.Server) {
        $method=switch ($s.LatencySource) {
            'TCP 22' {'TCP connect to SSH (port 22)'}
            'ICMP' {'ICMP round trip'}
            default {'Unavailable'}
        }
        Pair $p 'Management latency' $method
        Txt $p 'The server sends three pings to this station per check. ICMP loss shows the share of missed replies. A gap means no reliable loss sample. TCP measures latency only.' 13 $muted Normal '0,4,0,6'
    }
    Pair $p 'PresentMon' "$(ShowValue $s.FrameGame)   /   $(ShowValue $s.FrameSamples) samples"
    Pair $p 'StationDesk capture' (ShowValue $s.FrameCapture)
    Pair $p 'Windows restart' (ShowValue $s.RestartState)
    Pair $p 'Servicing' (ShowValue $s.ServiceState)
    Btn $p 'Sensor setup' sensorGuide
}
function Draw-Checks($container,$checks,$prefs=$null) {
    foreach ($row in $checks) {
        $r=Panel $container dock '0,6'
        if ($row.Suppressed){Txt $r 'SUPPRESSED' 12 $muted Bold '0,0,12,0' $true}
        else {Txt $r $row.Status 12 (Get-Tone $row.Status) Bold '0,0,12,0' $true}
        $r.Children[0].Width=86
        Txt $r $(if($row.Name){$row.Name}else{$row.Check}) 13 $white SemiBold '0,0,12,0'
        $r.Children[1].Width=180
        if ($prefs -and !$prefs.Problem -and $row.Advisory) {
            $label=if ($row.Suppressed){'Restore'}else{'Suppress'}
            $choice=@{Scope=$prefs.Scope;Check=$row.Name;Restore=$row.Suppressed;Token=$row.Advisory}
            $button=CommandButton $label diagnosticPreference $choice tiny
            $button.ToolTip="$label $($row.Name) for $($ui.Focus) in this profile"
            [Windows.Automation.AutomationProperties]::SetName($button,$button.ToolTip)
            [Windows.Controls.DockPanel]::SetDock($button,'Right')
            Put $r $button
        }
        Txt $r $row.Detail 13 $muted
    }
}
function Draw-Diagnostics($parent){
    $p=Card $parent 'Event readiness' 'Checks cover registered stations. Verify actual gameplay, sign-in, peripherals and two cold starts in person.'
    $r=Panel $p wrap
    foreach ($seat in $ui.Seats){
        $n=$seat.Host;$checks=@(Get-Checks $n);$state=Readiness $n $checks
        $count=@($checks|Where-Object Suppressed).Count
        $suffix=if ($count) {"   /   $count suppressed"}else{''}
        $b=CommandButton "$n   $state$suffix" seat $n tiny;$b.Foreground=Get-Tone $state;Put $r $b
    }
    $r=Panel $p wrap '0,6,0,0'
    Btn $r "Recheck $($ui.Focus)" oneCheck;Btn $r 'Export report' exportReport
    if ($ui.Server -or $ui.Admin){Btn $r 'Windows and drivers' page Servicing}
    $name=$ui.Focus;$s=$ui.Status[$name]
    $p=Card $parent "$name   /   System checks"
    Pair $p 'Last report' $(if($ui.Reports[$name]){$ui.Reports[$name].Time.ToString('HH:mm:ss')}else{'No report'})
    Pair $p 'Image version' (ShowValue $s.ImageVersion)
    Pair $p 'Client package' (Format-StationDeskBuild4 $s.ClientBuild)
    Pair $p 'GPU / driver' "$(ShowValue $s.GpuName)   $(ShowValue $s.Driver)"
    Pair $p 'Display / refresh' (ShowValue $s.RefreshHz ' Hz')
    Rule $p
    $prefs=Get-DiagnosticPreferences4 $name
    $checks=@(Get-Checks $name)
    if ($prefs.Problem) {
        Txt $p 'Saved preferences could not be read. Every check counts until the preferences are repaired.' 13 $accent
    } else {
        Txt $p "Suppress excludes a review from readiness for $name in this Windows profile only. Checks still run and appear in reports. Failures always count." 13 $muted
        $inactive=@($prefs.Items.Keys | Where-Object {$_ -notin @($checks|Where-Object Suppressed|ForEach-Object Name)})
        if ($inactive.Count) {
            Txt $p 'Saved suppressions that do not match a current review' 13 $muted SemiBold '0,6,0,3'
            $r=Panel $p wrap
            foreach ($key in $inactive|Sort-Object) {
                Btn $r "Restore $key" diagnosticPreference @{Scope=$prefs.Scope;Check=$key;Restore=$true;Token=$prefs.Items[$key]} tiny
            }
        }
    }
    Draw-Checks $p $checks $prefs
}
function Draw-SteamPlan4($parent) {
    $panel=Card $parent 'Steam accounts by PC' 'Draft for PC-01 to PC-10. These choices do not change the recipients. PC-11 to PC-15 use player sign-in.'
    $count=$ui.PlayerSeats.Count
    $flex=$ui.FlexibleSeats.Count
    Pair $panel 'Playing seats' "$flex Flexible   /   $(10-$count-$flex) Event only   /   $count Player only" $accent
    $r=Panel $panel wrap '0,6,0,0'
    Btn $r 'Reset draft to all Flexible' steamChoice Reset
    Btn $r 'Set all to Event only' steamChoice Strict
    Txt $panel 'Flexible needs all ten profiles to block event accounts assigned elsewhere. Player only removes a profile. To switch between these two options, set all seats to Event only first.' 13 $muted
    $teams=Tiles $panel 2 '0,0,0,4'
    foreach($team in 'A','B') {
        $group=Panel $teams
        Txt $group "Team $team" 13 $muted SemiBold '0,9,0,6'
        $ids=if($team -eq 'A'){1..5}else{6..10}
        foreach($i in $ids){
            $pc='PC-{0:00}' -f $i
            $current=if ($pc -cin $ui.FlexibleSeats){'Flexible'}elseif ($pc -cin $ui.PlayerSeats){'Player only'}else{'Event only'}
            $buttons=Panel $group line
            Txt $buttons $pc 13 $white SemiBold '0,0,9,5'
            foreach ($label in 'Flexible','Event only','Player only'){
                $active=$label -ceq $current
                $choice=if ($active){'Current'}elseif ($label -ceq 'Flexible'){"Flexible-$pc"}elseif ($label -ceq 'Event only'){"Strict-$pc"}else{$pc}
                $b=CommandButton $label steamChoice $choice $(if ($active){'selected'}else{'tiny'})
                $b.Width=84;$b.Padding='5,5';$b.FontSize=12;$b.Margin='0,0,5,5'
                $b.IsEnabled=!(($label -ceq 'Player only' -and $flex) -or ($label -ceq 'Flexible' -and $count))
                [Windows.Automation.AutomationProperties]::SetName($b,"$pc $label"+$(if($active){' selected'}))
                Put $buttons $b
            }
        }
    }
    if ($count -lt 10){Txt $panel 'Choose the original ten-account CSV next. Review each seat and the resulting list digest before confirming.' 13 $white Normal '0,0,0,8'}
    $cmd=Panel $panel wrap
    if ($flex){Btn $cmd 'Review Flexible list' distribute FlexibleSignIn primary}
    elseif ($count -eq 10){Btn $cmd 'Player sign-in for all' distribute PlayerSignIn primary}
    elseif ($count){Btn $cmd 'Review mixed list' distribute MixedSignIn primary}
    else {Btn $cmd 'Review Event only' distribute StrictSignIn primary}
    Btn $cmd 'Close draft' steamChoice Close ghost
    if ($ui.Demo){Txt $panel 'Preview only. This draft cannot open files, send assignments or sign anyone in.' 13 $accent}
}
function Draw-Games($parent) {
    if ($ui.Server -and !$ui.Selected.Count){
        $p=Card $parent 'Select stations' 'Choose PCs or a team above to see game status and send actions.'
        Btn (Panel $p wrap) 'Prepare preset' preset
        return
    }
    if ($ui.Server -and $ui.Selected.Count -gt 1){
        $r=Panel $parent wrap '0,0,0,7'
        Txt $r 'Show details for' 13 $muted SemiBold '0,0,12,8'
        foreach ($n in $ui.Selected){Btn $r $n details $n $(if ($n -eq $ui.Focus){'selected'}else{'tiny'})}
    }
    $menu=Panel $parent wrap '0,0,0,8'
    foreach ($section in $gameViews4.Keys){
        if ($section -eq 'Rehearsal' -and !$ui.Server){continue}
        Btn $menu $gameViews4[$section] gameView $section $(if($ui.GameView -eq $section){'selected'}else{'ghost'})
    }
    if ($ui.GameView -eq 'Rehearsal' -and $ui.Server){Draw-GameReview4 $parent;return}
    $name=$ui.Focus;$s=$ui.Status[$name];$info=$ui.Infos[$name]
    if ((Get-State $name) -notin 'Online','Review'){$s=$null;$info=$null}
    if ($ui.GameView -eq 'Play'){
    $p=Card $parent "$name   /   Game status" 'A running process or active Steam account signal does not confirm authentication. Complete sign-in in the official client.'
    $sign=Get-SteamSeatState4 $s
    $flex=$s.Flexible -is [bool] -and $s.Flexible -and $sign -notin 'Stale list','Invalid map'
    $mode=if ($flex){'Flexible'}elseif ($sign -eq 'Player sign-in'){'Player only'}elseif ($sign -in 'Matched','Signed out','Steam closed','Wrong account'){'Event only'}
    Pair $p "Steam seat   /   $name" "$(Show-SteamSeat4 $s)    /    $(ShowValue $s.MapVersion)" $(if($sign -in 'Matched','Player sign-in' -or ($flex -and $sign -eq 'Player account')){$good}else{$accent})
    if ($mode){Pair $p 'Sign-in mode' $mode}
    if ($flex){Txt $p 'Use the assigned event account or a personal account. StationDesk treats profiles outside the ten-account list as personal accounts and cannot verify ownership.' 13 $muted}
    if ($sign -eq 'Steam closed'){Txt $p 'Open Steam to check the saved session. A closed launcher does not prove a logout.' 13 $accent}
    elseif ($flex -and $sign -eq 'Signed out'){Txt $p 'Sign in with either allowed account in Steam at the player PC, then refresh.' 13 $accent}
    elseif ($flex -and $sign -eq 'Wrong account'){Txt $p 'This event account belongs to another PC. Switch to the assigned account or a personal account, then refresh.' 13 $accent}
    elseif ($sign -eq 'Signed out'){Txt $p 'Sign in to the assigned event account in Steam at the player PC, then refresh.' 13 $accent}
    elseif ($sign -eq 'Wrong account'){Txt $p 'Switch to the assigned event account in Steam at the player PC, then refresh.' 13 $accent}
    elseif ($flex -and $sign -eq 'Player account'){Txt $p 'Sign out of Steam at handover.' 13 $muted}
    elseif ($sign -eq 'Player sign-in'){Txt $p 'The player signs in locally and signs out at handover. No event account is expected.' 13 $muted}
    elseif ($sign -notin 'Matched','Player sign-in'){Txt $p 'Check the seat list and local Steam session. CS2 is blocked until both are verified.' 13 $accent}
    foreach ($key in 'Steam','Cs2','Valorant','Vanguard','Fortnite','Epic','Riot') {
        $value=$s.($key+'State');Pair $p $(if($key -in 'Cs2','Valorant'){$key.ToUpperInvariant()}else{$key}) (ShowValue $value) (Get-Tone $value)
    }
    if ($s.PresetDefault -ceq 'StationDesk' -and $info.Preset -ceq 'Applied' -and $info.Video){
        Pair $p 'CS2 video' $info.Video
        if ($info.Video -ceq 'New profile / video pending'){
            Txt $p 'Use StationDesk to launch or join. To start from Steam, keep the Client open as User with CS2 closed until the quality fields match.' 13 $accent
        }
    }
    $r=Panel $p wrap '0,13,0,0'
    if ($ui.Server) {
        Txt $p "Recipients   /   $($ui.Selected -join ', ')" 13 $accent SemiBold '0,5,0,0'
        Btn $r 'Open Steam' send OpenSteam;Btn $r 'Launch CS2' send Launch primary
        if ($ui.Event.ServerEndpoint){Btn $r "Join   $($ui.Event.ServerEndpoint)" send Join}
        else {Btn $r 'Set CS2 server' page Deployment}
        Rule $p
        Pair $p 'Event list version' (ShowValue $ui.MapPin.Version)
        if ($ui.MapPin.Hash){Entry $p currentMap 'Approved list SHA-256' $ui.MapPin.Hash;$ui.Fields.currentMap.IsReadOnly=$true}
        Txt $p 'New lists use the original ten-account CSV and default to Flexible on PC-01 to PC-10. Each Flexible seat accepts its event account or any profile outside the list. Ownership cannot be verified. Use matching Server and Client builds.' 13 $muted Normal '0,5,0,9'
        if ($ui.ShowSteamPlan){Draw-SteamPlan4 $parent}
        else {
            $r=Panel $p wrap
            if ($ui.FlexibleSeats.Count -eq 10){
                Btn $r 'Review Flexible for all' distribute FlexibleSignIn primary
                Btn $r 'Choose by PC' steamChoice Open
            } else {
                Btn $r 'Choose by PC' steamChoice Open primary
            }
            Btn $r 'Review Event only' distribute StrictSignIn
            Btn $r 'Player sign-in for all' distribute PlayerSignIn
            Btn $r 'Review CSV unchanged' distribute PublishMap
        }
    } elseif (!$ui.Admin){
        Btn $r 'Open Steam' local Steam;Btn $r 'Launch CS2' local StartCs primary;Btn $r 'Riot Client' local Riot;Btn $r 'Epic Games' local Epic
        Rule $p
        Pair $p 'Steam at sign-in' (ShowValue $ui.Local.SteamStartup)
        Txt $p 'Sign in using Steam or Steam Guard. If signed out, reopen Steam and authenticate again.' 13 $muted
        $r=Panel $p wrap '0,10,0,0'
        Btn $r 'Start with Windows' local SteamOn;Btn $r 'Remove startup' local SteamOff
        Rule $p
        Txt $p 'Riot startup and approval' 14 $white SemiBold '0,0,0,4'
        Txt $p 'After Vanguard setup, sign out and exit Riot from the tray. Prepare Riot checks for two matching prompts. Restart Windows and test Riot Client.' 13 $muted
        $r=Panel $p wrap '0,10,0,0'
        Btn $r 'Prepare Riot' local PrepareRiot;Btn $r 'Undo Riot setup' local UndoRiot
    } else {Txt $r 'Open launchers from the standard User desktop.' 13 $accent}
    return
    }
    if ($ui.GameView -eq 'Updates'){
    $p=Card $parent "$name   /   Game updates" 'Check CS2, Fortnite and VALORANT below. For other games, see launcher status in Play and sign-in. Use the launcher for downloads and progress. Operators handle prompts and restarts.'
    $r=Panel $p wrap
    if($ui.Server){
        Btn $r 'Check selected' send CheckUpdates;Btn $r 'Steam downloads' send UpdateCS2;Btn $r 'Prepare launcher updates' send PrepareUpdates
    } else {
        Btn $r 'Check updates' local CheckUpdates
        if (!$ui.Admin){Btn $r 'Prepare updates' local PrepareUpdates primary;Btn $r 'Steam downloads' local UpdateCS2;Btn $r 'Fortnite updates' local UpdateFortnite;Btn $r 'VALORANT updates' local UpdateValorant}
        if (!$ui.Admin){
            if ($ui.ServiceUntil){
                Btn $r 'Stop maintenance' maintenance $null danger
                Txt $p "Maintenance until $($ui.ServiceUntil.ToString('HH:mm')). Keep the client open. Confirm downloads in each launcher." 13 $accent
            }else{Btn $r 'Auto maintenance / 1 h' maintenance}
        }
    }
    Btn $r 'Export game status' exportGames
    if ($ui.GameAt[$name] -and $info){Pair $p 'Local installation check' $ui.GameAt[$name].ToString('HH:mm:ss') $muted}
    if ($ui.UpdateAt[$name] -and $info){Pair $p 'Last online check' $ui.UpdateAt[$name].ToString('HH:mm:ss') $muted}
    if ($info.Updates){Draw-Checks $p @(Get-GameRows4 $name)}
    else {Txt $p 'No current game readings. Refresh this station.' 13 $accent}
    if ($ui.Server -and $ui.Seats.Count -gt 1){
        $fleet=Card $parent 'Across stations' 'Select a seat above to inspect its details. Use Check selected to refresh version checks.'
        foreach($seat in $ui.Seats) {
            $sn=$seat.Host;$ss=$ui.Status[$sn]
            $state=Get-State $sn
            if($state -in 'Online','Review'){
                $patches=(@(Get-GameRows4 $sn|ForEach-Object {if($_){"$($_.Name)  $($_.Status)"}}) -join '    /    ')
                $stateText=Show-SteamSeat4 $ss
                Pair $fleet "$sn   /   $stateText   /   $(if($ui.UpdateAt[$sn]){$ui.UpdateAt[$sn].ToString('HH:mm:ss')}else{'Local'})" $(if($patches){$patches}else{'Updates unchecked'}) $(if ($patches -match 'PENDING|MISSING|REVIEW'){$accent}else{$muted})
            }else{Pair $fleet $sn $state (Get-Tone $state)}
        }
    }
    return
    }
    $p=Card $parent "$name   /   CS2 tournament preset" 'Close CS2 first. The managed default loads event.cfg at startup and prepares video for the active Steam account before Launch or Join. To start from Steam, keep the Client open as User until the quality fields match.'
    Pair $p 'Preset' (ShowValue $info.Preset);Pair $p 'Backup' (ShowValue $info.Backup);Pair $p 'Video' (ShowValue $info.Video)
    if ($info.Video -ceq 'Missing video / review'){
        Txt $p 'Check the approved preset, local profile and Steam Cloud before applying video again.' 13 $accent
    }
    $r=Panel $p wrap '0,12,0,0'
    if($ui.Server -or $ui.Admin) {
        $handler=if ($ui.Server){'send'}else{'local'}
        Btn $r 'Apply / reset preset' $handler Apply;Btn $r 'Restore previous' $handler Restore
        if($ui.Server){
            Pair $p 'Automatic preset' (ShowValue $s.PresetDefault)
            Btn $r 'Make default' send EnableDefault;Btn $r 'Remove default' send DisableDefault
            Btn $r 'Apply video' send ApplyVideo;Btn $r 'Restore video' send RestoreVideo
            Btn $r 'Prepare preset' preset
            Entry $p publishHash 'Approved preset manifest SHA-256' $ui.PresetHash 0 64
            $ui.Fields.publishHash.Add_TextChanged({$ui.PresetHash=FieldText publishHash})
            $dist=Panel $p wrap '0,9,0,0'
            Btn $dist 'Review and publish' distribute PublishPreset primary
            Btn $dist 'Roll back package' send RollbackPreset
            Pair $p 'Current manifest' (ShowValue $s.PresetHash) $muted 12
        }else{
            Btn $r 'Make default' local EnableDefault;Btn $r 'Remove default' local DisableDefault
            Pair $p 'Automatic preset' (ShowValue $ui.Local.PresetDefault)
        }
    }else{Btn $r 'Apply video' local ApplyVideo;Btn $r 'Restore video' local RestoreVideo}
    Btn $r 'Preset guide' gameGuide
}
function Render-Page([bool]$reset=$false,[switch]$Refresh) {
    Sync-Selection4
    $keep=$ui.Scroll.VerticalOffset
    # Keep typing and text selections during a background poll. Never carry
    # draft values across roles, station changes or a changed source value.
    $context="$($ui.Page)|$($ui.Admin)|$($ui.Event.Fingerprint)|$($ui.Focus)|$($ui.Local.Enrolled)|$($ui.GameView)|$($ui.ServiceView)|$($ui.DeploymentView)"
    $drafts=@{}
    if ($Refresh -and !$reset -and $ui.EditContext -ceq $context){
        foreach ($field in $ui.Fields.Keys){
            $box=$ui.Fields[$field]
            if ($box -is [Windows.Controls.TextBox] -and !$box.IsReadOnly){
                $drafts[$field]=@{Value=$box.Text;Initial=$box.Tag;Start=$box.SelectionStart;Length=$box.SelectionLength;Focus=$box.IsKeyboardFocusWithin}
            }
        }
    }
    $ui.EditContext=$context
    $ui.Body.Children.Clear();$ui.Fields=@{}
    Render-Rail;Render-Connection;Render-Header
    $p=$ui.Body
    if ($ui.Page -in 'Management','Activity','Games','Servicing'){Draw-Outcomes4 $p}
    if (!$ui.Seats.Count -and $ui.Page -notin 'Deployment','Activity'){
        $box=Card $p 'Connect your first station' 'Set up an event, export the public enrollment folder, then verify the station identity.'
        Btn $box 'Open deployment' page Deployment primary
    } else {
        switch($ui.Page){
            Overview {Draw-Overview $p}
            Management {Draw-Manage $p}
            Games {Draw-Games $p}
            Monitoring {Draw-Monitor $p}
            Diagnostics {Draw-Diagnostics $p}
            Servicing {Draw-ServiceDesk4 $p}
            Deployment {if($ui.Server){Draw-Deployment $p}else{Draw-Enrollment $p}}
            Activity {
                $box=Card $p 'Session activity' 'Most recent first. Messages and credentials are excluded from the activity log.'
                if (!$ui.Log.Count){Txt $box 'No actions recorded yet.' 13 $muted}
                foreach ($log in $ui.Log) {
                    $r=Panel $box dock '0,5';Txt $r $log.At 12 $dim Normal '0,0,15,0' $true
                    Txt $r $log.Task 13 $accent SemiBold '0,0,9,0';$r.Children[1].Width=147
                    Txt $r $log.Text 13 $muted
                }
            }
        }
    }
    foreach ($field in $drafts.Keys){
        $x=$ui.Fields[$field];$old=$drafts[$field]
        if ($x -isnot [Windows.Controls.TextBox] -or $x.IsReadOnly -or ($x.Tag -cne $old.Initial -and $x.Text -cne $old.Value)){continue}
        if ($x.Text -cne $old.Value){$x.Text=$old.Value}
        if ($old.Focus){$null=$x.Focus()}
        $x.Select($old.Start,$old.Length)
    }
    if ($reset){$ui.Scroll.ScrollToHome()}else{$ui.Scroll.ScrollToVerticalOffset($keep)}
}
