# Local game observations and operator-confirmed rehearsal results are kept
# separately. They do not grant any station permissions or sign-in access.
$gameViews4=[ordered]@{Play='Play and sign-in';Updates='Game updates';Preset='CS2 preset';Rehearsal='Rehearsal'}
$pilotSteps4=[ordered]@{Discovery='Files recognized';Patch='Update completed';Play='Reached gameplay';Reboot='Works after restart'}
function Set-GameReading4([string]$Name,$Info,[switch]$Online){
    $now=Get-Date
    if (!$Info -or !$Info.Updates){
        $ui.UpdateAt.Remove($Name);$ui.Infos.Remove($Name)
        return
    }
    # Keep a recent Valve answer only for the same installed build. An older
    # progress counter or newly installed build can never be marked current.
    if (!$Online -and $ui.UpdateAt[$Name]){
        $age=($now-$ui.UpdateAt[$Name]).TotalSeconds
        $prev=@($ui.Infos[$Name].Updates|Where-Object Name -ceq 'CS2')
        $fresh=@($Info.Updates|Where-Object Name -ceq 'CS2')
        if ($age -lt 0 -or $age -ge 600 -or $prev.Count -ne 1 -or $fresh.Count -ne 1){
            $ui.UpdateAt.Remove($Name)
        } elseif ($prev[0].Detail -match '^Build ([0-9]+)\.'){
            $build=$Matches[1]
            if ($fresh[0].Detail -notmatch "^Build $build\."){
                $ui.UpdateAt.Remove($Name)
            } elseif ($prev[0].Status -in 'CURRENT','PENDING' -and $prev[0].Detail -like '*Valve reports*' -and
                      $fresh[0].Status -eq 'INSTALLED' -and $Info.Updates[0].Name -ceq 'CS2'){
                $Info.Updates[0]=$prev[0]
            }
        }
    }
    if ($Online){$ui.UpdateAt[$Name]=$now}
    $ui.Infos[$Name]=$Info
    if ($ui.GameAt){$ui.GameAt[$Name]=$now}
}
function Get-GameRows4([string]$Name){
    if ((Get-State $Name) -notin 'Online','Review'){return}
    $checked=$ui.UpdateAt[$Name]
    $now=Get-Date
    foreach ($row in $ui.Infos[$Name].Updates){
        if (!$row){continue}
        if ($row.Name -ceq 'CS2' -and $row.Detail -like '*Valve reports*' -and
            (!$checked -or ($now-$checked).TotalSeconds -ge 600 -or $now -lt $checked)){
            Get-StudioUpdateRow CS2 REVIEW 'Online version check expired. Check updates again.'
        } else {$row}
    }
}
function Get-GameBuild4($Row){
    if (!$Row){return ''}
    if ($Row.Name -eq 'CS2' -and $Row.Detail -match '^Build ([0-9]{1,18})\.'){return $Matches[1]}
    if ($Row.Name -eq 'Fortnite' -and $Row.Detail -match '^Epic ([0-9.]+ build [0-9]{1,14}|[a-zA-Z0-9._+-]{1,70})\.? '){return $Matches[1].TrimEnd('.')}
    if ($Row.Name -eq 'VALORANT' -and $Row.Detail -cmatch '^Release ([0-9A-F]{16})\. '){return $Matches[1]}
    if ($Row.Name -eq 'VALORANT' -and $Row.Detail -match '^Version ([0-9][0-9., -]{0,40})\. '){return $Matches[1]}
    return ''
}
function Get-GameIdentity4($Seat){
    if (!$ui.Event.Fingerprint -or !$Seat.Fingerprint -or $Seat.EventFingerprint -cne $ui.Event.Fingerprint){throw 'Check the current station identity.'}
    return Get-StudioGameHash ([Text.Encoding]::UTF8.GetBytes((Get-MaintenanceKey4 $Seat)+'|'+$Seat.Mac))
}
function Get-GameLedger4 {
    if (!$ui.Server -or $ui.Demo -or !$ui.Event.Fingerprint){return}
    $path=Get-EventDataPath4 pilots
    if (![IO.File]::Exists($path)){return}
    Assert-StudioGamePath $path
    $items=ConvertFrom-Json -InputObject (Get-LauncherText4 $path 8388608)
    foreach ($row in $items){
        if ($row.Id -cnotmatch '^[a-f0-9]{32}\z' -or $row.Identity -cnotmatch '^[A-F0-9]{64}\z' -or
            $row.Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or $row.Title -cnotin 'CS2','Fortnite','VALORANT' -or
            !$pilotSteps4.Contains([string]$row.Step) -or $row.Result -cnotin 'Observed','Failed','Blocked' -or
            ([string]$row.ClientBuild -and $row.ClientBuild -cnotmatch '^[A-F0-9]{64}\z') -or
            $row.BootId -cnotmatch '^[1-9][0-9]{9}\z' -or $row.AtUTC -cnotmatch '^[0-9T:.-]{19,28}Z\z' -or
            [string]$row.DownloadMiB -cnotmatch '^\d{0,7}\z' -or [string]$row.Minutes -cnotmatch '^\d{0,5}\z' -or
            [string]$row.Build -cnotmatch '^[a-zA-Z0-9.,+_ -]{0,72}\z' -or $row.Method -cnotin 'Launcher','Dashboard-assisted','Local repair','Full download'){
            throw 'Invalid game rehearsal history. Review the event record.'
        }
        $row
    }
}
function Get-GameContext4([string]$Name,[string]$Title) {
    if (!$ui.Server -or $ui.Demo -or !$ui.Event.KeyLoaded -or $Name -cne $ui.Focus -or $Name -cnotin $ui.Selected -or
        $Title -cnotin 'CS2','Fortnite','VALORANT' -or (Get-State $Name) -notin 'Online','Review'){
        throw 'Select the station you checked and refresh its status.'
    }
    $station=Get-Seat4 $Name
    $status=$ui.Status[$Name]
    if ($status.Host -cne $Name -or $status.BootId -cnotmatch '^[1-9][0-9]{9}\z'){throw 'Read a current station boot time first.'}
    $checks=@(Get-GameRows4 $Name|Where-Object Name -ceq $Title)
    if ($checks.Count -ne 1 -or !$ui.GameAt[$Name] -or $ui.GameAt[$Name] -gt (Get-Date) -or ((Get-Date)-$ui.GameAt[$Name]).TotalSeconds -gt 120){
        throw 'Refresh the game information before recording a result.'
    }
    return @{Seat=$Name;Title=$Title;Identity=Get-GameIdentity4 $station;Image=$status.ImageVersion;ClientBuild=[string]$status.ClientBuild;BootId=$status.BootId
        Build=Get-GameBuild4 $checks[0];State=$checks[0].Status}
}
function Add-GameEvidence4($Snapshot,[string]$Step,[string]$Result,[string]$Method,[string]$Download,[string]$Minutes){
    $now=Get-GameContext4 $Snapshot.Seat $Snapshot.Title
    foreach ($key in 'Identity','BootId','Image','ClientBuild','Build','State'){
        if ($now[$key] -cne $Snapshot[$key]){throw 'The game or station changed. Review it again.'}
    }
    if (!$pilotSteps4.Contains($Step) -or $Result -cnotin 'Observed','Failed','Blocked' -or
        $Method -cnotin 'Launcher','Dashboard-assisted','Local repair','Full download' -or
        $Download -cnotmatch '^[0-9]{0,7}\z' -or $Minutes -cnotmatch '^[0-9]{0,5}\z'){
        throw 'Choose the result and enter whole MiB and minutes, or leave them blank if unknown.'
    }
    $path=Get-EventDataPath4 pilots
    $guard=[Threading.Mutex]::new($false,'Local\StationDesk-GameNotes')
    $held=$false
    try {
        try {$held=$guard.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if (!$held){throw 'Another operator is saving an observation. Try again.'}
        $previous=@(Get-GameLedger4)
        if ($Result -eq 'Observed'){
            if ($now.ClientBuild -cnotmatch '^[A-F0-9]{64}\z'){throw 'Verify the current Client package or record this observation as blocked.'}
            if ($now.State -in 'MISSING','PENDING','FAIL'){throw 'Recheck the local installation or record the unresolved result first.'}
            if ($Step -in 'Discovery','Patch' -and $Method -eq 'Full download'){throw 'Record a full download as a failed preload or patch.'}
            if ($Step -eq 'Patch' -and (!$Download -or !$Minutes)){throw 'Record patch size and elapsed time. Use Blocked when no patch was available.'}
            if ($Step -eq 'Reboot'){
                if (!$now.Build){throw 'A matching game build is required after restart. Refresh it or record Blocked.'}
                $lastPlay=$previous|Where-Object {$_.Identity -ceq $now.Identity -and $_.Title -ceq $now.Title -and $_.Step -eq 'Play'}|Select-Object -First 1
                if (!$lastPlay -or $lastPlay.Result -ne 'Observed' -or $lastPlay.Image -cne $now.Image -or $lastPlay.ClientBuild -cne $now.ClientBuild -or $lastPlay.Build -cne $now.Build -or
                    [long]$lastPlay.BootId -ge [long]$now.BootId){throw 'Record gameplay on this installation, restart it, then check the same build again.'}
            }
        }
        $record=[pscustomobject][ordered]@{Id=[guid]::NewGuid().ToString('N');AtUTC=[datetime]::UtcNow.ToString('o')
            Identity=$now.Identity;Seat=$now.Seat;Image=Protect-ReportText4 $now.Image;ClientBuild=$now.ClientBuild;BootId=$now.BootId;Title=$now.Title
            Build=$now.Build;Step=$Step;Result=$Result;Method=$Method;DownloadMiB=$Download;Minutes=$Minutes}
        $rows=@($record)+$previous
        $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $rows -Compress -Depth 4))
        if ($bytes.Length -gt 8388608){throw 'Export and archive this event history before recording more results.'}
        Write-StudioGameBytes $path $bytes -Replace:([IO.File]::Exists($path))
        $ui.GameLedger=$rows
        Log-Action "$($record.Seat) $($record.Title)" "Operator observation / $Step / $Result"
    } finally {if ($held){$guard.ReleaseMutex()};$guard.Dispose()}
}
function Show-GameReview4($Request) {
    $context=Get-GameContext4 $Request.Seat $Request.Title
    $dlg=[Windows.Window]::new();$dlg.Owner=$w;$dlg.Title='Record local observation'
    $dlg.Width=Get-DialogWidth4 536;$dlg.SizeToContent='Height';$dlg.MaxHeight=[Windows.SystemParameters]::WorkArea.Height-20
    $dlg.WindowStartupLocation='CenterOwner';$dlg.Background='#15121D';$dlg.Foreground=$white
    foreach($key in $w.Resources.Keys){$dlg.Resources[$key]=$w.Resources[$key]}
    $scroll=[Windows.Controls.ScrollViewer]::new();$scroll.VerticalScrollBarVisibility='Auto'
    $p=Panel $null stack '22';$scroll.Content=$p;$dlg.Content=$scroll
    Txt $p "$($context.Seat)    /    $($context.Title)" 20 $white SemiBold
    Txt $p "Build $(ShowValue $context.Build)    /    $($context.State)" 13 $muted Normal '0,5,0,9'
    Txt $p 'Record what you observed at this PC. Choose Blocked if a real update or local sign-in is unavailable. A full replacement download fails the preload check.' 13 $muted
    $choices=[ordered]@{Step=@($pilotSteps4.Values);Result=@('Blocked','Failed','Observed');Method=@('Launcher','Dashboard-assisted','Local repair','Full download')}
    $fields=@{}
    foreach ($key in $choices.Keys){
        Txt $p $key 13 $muted SemiBold '0,10,0,4'
        $list=[Windows.Controls.ComboBox]::new();$list.ItemsSource=$choices[$key];$list.SelectedIndex=0;$list.Padding='7'
        $list.Foreground='#211927';[Windows.Automation.AutomationProperties]::SetName($list,$key);Put $p $list
        $fields[$key]=$list
    }
    foreach ($label in 'Downloaded MiB','Elapsed minutes'){
        Txt $p $label 13 $muted SemiBold '0,10,0,4'
        $value=[Windows.Controls.TextBox]::new();$value.MaxLength=7
        [Windows.Automation.AutomationProperties]::SetName($value,$label);Put $p $value;$fields[$label]=$value
    }
    $hint=Panel $p;Txt $hint '' 13 $bad Normal '0,8,0,0'
    Add-DialogButtons4 $dlg $p 'Save observation' $fields['Downloaded MiB'] {
        try {
            $step=@($pilotSteps4.Keys)[$fields.Step.SelectedIndex]
            Add-GameEvidence4 $context $step $fields.Result.SelectedItem $fields.Method.SelectedItem $fields['Downloaded MiB'].Text.Trim() $fields['Elapsed minutes'].Text.Trim()
            $dlg.DialogResult=$true
        } catch {$hint.Children[0].Text=$_.Exception.Message}
    }
    if ($dlg.ShowDialog() -eq $true){Render-Page;Notice "Saved local observation for $($context.Seat) / $($context.Title)." $good}
}
function Draw-GameReview4($Parent){
    $n=$ui.Focus
    $p=Card $Parent "$n   /   Rehearsal log" 'Record launcher discovery, a real patch, gameplay and a second launch after reboot. Only the displayed station receives a note. These operator observations do not change readiness or run any action on the PC.'
    $r=Panel $p wrap
    Btn $r 'Export observations' exportRehearsal
    if ($ui.Server){Btn $r 'Check selected' send CheckUpdates}
    $seat=Get-Seat4 $n
    if (!$seat.Fingerprint){Txt $p 'Review station identity first.' 13 $accent;return}
    $identity=Get-GameIdentity4 $seat
    foreach ($title in 'CS2','Fortnite','VALORANT'){
        $check=Get-GameRows4 $n|Where-Object Name -ceq $title|Select-Object -First 1
        $rows=@($ui.GameLedger|Where-Object {$_.Identity -ceq $identity -and $_.Title -ceq $title})
        $panel=Card $Parent "$title    /    $(ShowValue (Get-GameBuild4 $check))" $check.Detail
        $grid=Tiles $panel $(if($ui.Cols -lt 4){2}else{4})
        foreach ($step in $pilotSteps4.Keys){
            $row=$rows|Where-Object Step -eq $step|Select-Object -First 1
            $box=Box $grid '12,10' '#221E2A'
            Txt $box $pilotSteps4[$step] 12 $muted
            $state=if (!$row){'Unrecorded'}elseif (!$check -or $row.Image -cne $ui.Status[$n].ImageVersion -or $row.ClientBuild -cne $ui.Status[$n].ClientBuild -or $row.Build -cne (Get-GameBuild4 $check)){'Earlier build'}else{$row.Result}
            Txt $box $state 14 $(if ($state -eq 'Observed'){$good}elseif($state -eq 'Failed'){$bad}else{$accent}) SemiBold '0,3,0,0'
            if ($row){Txt $box ($row.AtUTC.Substring(0,16).Replace('T',' ')+' UTC') 11 $muted Normal '0,4,0,0'}
        }
        Btn (Panel $panel wrap) "Record $title check" recordGame @{Seat=$n;Title=$title}
        foreach ($entry in @($rows|Select-Object -First 3)){
            Pair $panel "$($entry.AtUTC.Substring(0,16).Replace('T',' ')) UTC   $($entry.Step)   $($entry.Result)" "$($entry.Method)    $(ShowValue $entry.DownloadMiB ' MiB')    $(ShowValue $entry.Minutes ' min')" $muted 12
        }
    }
}
