function Route-Setup($op){
    $fp=$ui.Event.Fingerprint
    switch ($op) {
        SaveEndpoint {
            $next=FieldText endpoint
            $previous=$ui.Event.ServerEndpoint
            if ($next -ceq $previous) {Notice 'The CS2 server setting is unchanged.' $muted;return}
            if ($next -and $next -cnotmatch '^[0-9.]+:[1-9][0-9]{0,4}\z') {throw 'Use a private IPv4 address and port, or clear the field to disable Join.'}
            $detail=if ($next) {"Use $next for the next CS2 Join on updated clients."} else {'Disable Join for this event.'}
            if (CheckPrompt 'Change CS2 server' "$detail This will leave current game sessions alone.") {
                Run-Job4 Event @{Action=$op;Fingerprint=$fp;Previous=$previous;Endpoint=$next}
            }
        }
        Wifi {
            $addr=FieldText wifi
            if (CheckPrompt 'Update reservation' "Use Wi-Fi address $(ShowValue $addr) on this server. Update each enrolled station separately. An empty address removes Wi-Fi."){
                Run-Job4 Wifi @{IP=$ui.Event.OperatorIP;Fingerprint=$fp;Wifi=$addr}
            }
        }
        Export {$path=ChoosePath;if($path){Run-Job4 Export @{Path=$path;Fingerprint=$fp}}}
        {$_ -in 'Import','Folder'} {$path=ChoosePath ($op -eq 'Import');if($path){Run-Job4 Import @{Path=$path}}}
        default {
            if ($op -in 'Archive','Resume' -and !(CheckPrompt "$op event" 'Close all remote sessions first. Only proceed with the intended event.')){return}
            if ($op -eq 'Create' -and !(CheckPrompt 'New event' 'Enter a new nonempty passphrase in both OpenSSH prompts. Save it in your password manager. Load the new key after creation.')){return}
            Run-Job4 Event @{Action=$op;Fingerprint=$fp;IP=(FieldText ip);Wifi=(FieldText wifi);Endpoint=(FieldText endpoint);Archive=(FieldText archive)}
        }
    }
}
function Local-Action($op){
    $opts=@{Action=$op}
    $name=$ui.Focus
    $confirm=switch ($op) {
        StartCapture {'Resume automatic frame capture. On manual stations, replace the previous ten-minute capture.'}
        StopCapture {'Stop StationDesk frame capture. Automatic capture resumes at the next User sign-in or when you choose Start capture.'}
        SteamOn {'Open Steam when User signs in to Windows. Steam handles all saved sign-in preferences.'}
        SteamOff {'Remove only verified StationDesk Steam startup from User. Steam settings stay unchanged.'}
        PrepareRiot {'With Riot signed out and closed, remove its verified User startup entry and, for repeated Xbox registration prompts, change the matching machine extension State from 3 to 1. Save undo information on this PC. UAC and Vanguard stay enabled.'}
        UndoRiot {'With Riot signed out and closed, restore the Riot startup and Xbox extension settings previously changed on this PC. The approval prompt may return.'}
        EnableDefault {'Load the verified event.cfg at CS2 startup on this PC. An existing custom autoexec.cfg will be preserved.'}
        DisableDefault {'Remove only the unchanged StationDesk autoexec.cfg. This leaves previously applied game settings in place.'}
        Initialize {'Finish Windows setup, silence notifications for User and remove only the verified cached deployment answer.'}
        Withdraw {'Sign out of launchers and close all remote sessions and Chrome first. Disable event SSH and RDP, deactivate seat assignments, restore recorded notification settings and remove temporary policies. Confirm network closure after restart.'}
        FinishCleanup {'Retry deactivating this station list and restoring recorded User notifications, Chrome and Windows driver policies. Confirm the seat is withdrawn first.'}
        SshAuto {"Set SSH on $name to Automatic and add a local SYSTEM task for one boot retry if SSH fails before Ethernet is ready? Test a restart and a cold start. This leaves the running service alone."}
        Repair {"Set SSH on $name to Delayed automatic and remove the StationDesk boot retry task? This leaves the running service alone."}
        EnableRdp {'Enable Remote Desktop for the enrolled management addresses. Connections can interrupt the player.'}
        DisableRdp {'Disable event Remote Desktop access. Close any active sessions first.'}
        Cold {'Save all work. Shut this station down completely. Power it on manually to verify automatic sign-in.'}
        InstallPreset {
            $opts.Hash=FieldText hash
            if ($opts.Hash -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Paste the SHA-256 from the management server first.'}
            $opts.Path=ChoosePath
            "Import the approved preset from $($opts.Path) with manifest $($opts.Hash)"
        }
        ImportMap {
            $opts.Hash=(FieldText mapHash).ToUpperInvariant();$opts.Version=FieldText mapVersion
            if ($opts.Hash -cnotmatch '^[A-F0-9]{64}\z' -or $opts.Version -cnotmatch '^[1-9][0-9]{9}\z'){throw 'Enter the approved list version and digest from the dashboard.'}
            $opts.Path=Select-PublicFile4 'Public profile assignments|*.csv'
            if (!$opts.Path){return}
            $doc=Get-SeatDocument4 $opts.Path $opts.Hash
            $mode=if ($name -cin $doc.Flexible){'Flexible sign-in'}elseif ($doc.Map[$name]){'the assigned event account'}else{'player sign-in'}
            $plan=if ($doc.Flexible){
                "$($doc.Flexible.Count) Flexible seats and $(10-$doc.Flexible.Count) Event only. Flexible seats accept the assigned account or any profile outside the ten-account list. Account ownership cannot be checked."
            } else {"$($doc.Count) seats require their assigned event account. The other $(10-$doc.Count) allow player sign-in."}
            if ($doc.HasMode){$plan+=' Use matching Server and Client builds.'}
            "Install list $($opts.Version) on $name for $mode. $plan Confirm authorization and sign in through Steam."
        }
        RepairChrome {"With Chrome closed, set Home and startup to $(Get-EventHome4) for User only. Confirm the result in chrome://policy."}
        RestoreChrome {'Remove only the unchanged Home and startup policies added by StationDesk.'}
        PolicyOn {'Temporarily exclude driver-class offers from Windows quality updates. Restore after maintenance.'}
        PolicyOff {'Restore the saved driver delivery policy.'}
        Wifi {
            $opts.IP=$ui.Local.OperatorIP;$opts.Previous=$ui.Local.OperatorWifiIP;$opts.Fingerprint=$ui.Local.Fingerprint;$opts.Wifi=FieldText wifi
            "Keep Ethernet $($opts.IP). Set Wi-Fi to $(ShowValue $opts.Wifi). Blank removes wireless access. Management ping follows these addresses. Close all remote sessions first."
        }
        ExportIdentity {$opts.Path=ChoosePath}
        {$_ -in 'ApplyNotices','RestoreNotices'} {'Update notifications for User only. UAC prompts and StationDesk notices remain available.'}
        {$_ -in 'Apply','Restore','ApplyVideo','RestoreVideo'} {'Close CS2 first. This operation changes the local tournament configuration.'}
        PrepareUpdates {'Start the installed official launchers for patching. Allow downloads to finish before play.'}
    }
    if ($opts.ContainsKey('Path') -and !$opts.Path){return}
    if ($confirm -and !(CheckPrompt "$name   /   $op" $confirm)){return}
    Run-Job4 Local $opts
}
function Dispatch($key,$arg) {
    switch ($key) {
        deploymentView {
            if ($ui.Server -and $ui.Page -eq 'Deployment' -and $arg -cin 'Event','StationNet') {
                $ui.DeploymentView=$arg
                Render-Page $true
            }
            return
        }
        serviceView {
            if (($ui.Server -or $ui.Admin) -and $serviceViews4.Contains($arg)){$ui.ServiceView=$arg;Render-Page $true}
            return
        }
        gameView {
            if ($gameViews4.Contains([string]$arg) -and ($ui.Server -or $arg -ne 'Rehearsal')){$ui.GameView=$arg;Render-Page $true}
            return
        }
        steamChoice {
            if (!$ui.Server -or $ui.Page -cne 'Games' -or $ui.GameView -cne 'Play'){return}
            if ($arg -ceq 'Open'){$ui.ShowSteamPlan=$true}
            elseif ($arg -ceq 'Close'){$ui.ShowSteamPlan=$false}
            elseif ($ui.ShowSteamPlan){
                if ($arg -ceq 'Reset'){$ui.PlayerSeats=@();$ui.FlexibleSeats=Get-DefaultFlexibleSeats4}
                elseif ($arg -ceq 'Strict'){$ui.PlayerSeats=@();$ui.FlexibleSeats=@()}
                elseif ($arg -cmatch '^Strict-(PC-(?:0[1-9]|10))\z'){
                    $pc=$Matches[1]
                    $ui.FlexibleSeats=@($ui.FlexibleSeats|Where-Object {$_ -cne $pc})
                    $ui.PlayerSeats=@($ui.PlayerSeats|Where-Object {$_ -cne $pc})
                }
                elseif (!$ui.PlayerSeats -and $arg -cmatch '^Flexible-(PC-(?:0[1-9]|10))\z'){
                    $pc=$Matches[1]
                    if ($pc -cin $ui.FlexibleSeats){$ui.FlexibleSeats=@($ui.FlexibleSeats|Where-Object {$_ -cne $pc})}
                    else {$ui.FlexibleSeats=@($ui.FlexibleSeats+@($pc)|Sort-Object)}
                }
                elseif (!$ui.FlexibleSeats -and $arg -cmatch '^PC-(?:0[1-9]|10)\z'){
                    if ($arg -cin $ui.PlayerSeats){$ui.PlayerSeats=@($ui.PlayerSeats|Where-Object {$_ -cne $arg})}
                    else {$ui.PlayerSeats=@($ui.PlayerSeats+@($arg)|Sort-Object)}
                }
            }
            Render-Page
            return
        }
        inventoryFilter {
            if ($arg -cin 'Overview','Issues','Graphics','Network','Storage','Audio','System','All'){
                $ui.DeviceFilter=$arg;$ui.DeviceQuery='';Render-Page
            }
            return
        }
        inventorySearch {
            $ui.DeviceQuery=if($arg -eq 'reset'){''}else{FieldText hwQuery}
            $ui.DeviceFilter=if($ui.DeviceQuery){'All'}else{'Overview'}
            Render-Page
            return
        }
        details {
            if ($ui.Server -and $arg -cin $ui.Selected){$ui.Focus=$arg;Render-Page}
            return
        }
        inspect {
            if ($ui.Server -and $arg -cin @($ui.Seats.Host)){$ui.Inspect=$arg;$ui.Page='Diagnostics';Render-Page $true}
            return
        }
        service4 {Invoke-MaintenanceUI4 $arg;return}
        jobs4 {Invoke-ServicingDesk4 $arg;return}
        rolePreview {if ($ui.Demo -and !$ui.Server){$ui.Admin=!$ui.Admin;if(!$ui.Admin -and $ui.Page -eq 'Servicing'){$ui.Page='Overview'};Render-Page};return}
        previewSetup {
            if ($ui.Demo -and !$ui.Server){
                $ui.Local.Enrolled=!$ui.Local.Enrolled
                $ui.Material=$ui.Event
                $ui.Adapters=@([pscustomobject]@{Label='Ethernet   /   192.0.2.101   /   02-00-00-01-00-01'})
                Render-Page
            }
            return
        }
        minimize {$w.WindowState='Minimized';return}
        maximize {$w.WindowState=if($w.WindowState -eq 'Maximized'){'Normal'}else{'Maximized'};return}
        close {$w.Close();return}
        page {if ($arg -in $ui.Pages -and ($arg -ne 'Servicing' -or $ui.Server -or $ui.Admin)){$ui.Page=$arg;Render-Page $true};return}
        seat {
            if ($arg -cnotin @($ui.Seats | ForEach-Object Host)){throw 'Refresh the roster and select a current seat.'}
            $ui.Focus=$arg
            if ($ui.Page -in 'Diagnostics','Monitoring'){$ui.Inspect=$arg}
            else {
                Stop-ChangedSelection4
                if ($arg -in $ui.Selected){$ui.Selected=@($ui.Selected|Where-Object {$_ -ne $arg})}
                else {$ui.Selected=@($ui.Selected)+$arg}
            }
            Render-Page;return
        }
        group {
            Stop-ChangedSelection4
            $ui.Selected=@($ui.Seats|Where-Object {$arg -eq 'All' -or $_.Group -eq $arg}|ForEach-Object Host)
            if ($ui.Selected.Count){$ui.Focus=$ui.Selected[0]}
            Render-Page;return
        }
        quickGuide {Show-Guide;return}
        sensorGuide {Show-Guide 'Sensors.md';return}
        linkGuide {Show-Guide 'Transport.md';return}
        gameGuide {Show-Guide 'Games.md';return}
        toggleAuto {$ui.Auto=!$ui.Auto;Render-Header;return}
        readiness {$ui.Page='Diagnostics';Render-Page $true;Read-Seats Readiness;return}
        diagnosticPreference {
            Set-DiagnosticSuppression4 $arg
            Render-Page
            $action=if ($arg.Restore){'Restored'}else{'Suppressed'}
            Notice "$action $($arg.Check) for $($ui.Focus) in this profile." $accent
            return
        }
        oneCheck {Read-Seats Diagnostics @($ui.Focus);return}
        cancelBatch {Cancel-Recipients4;Render-Page;return}
        protect {
            $ui.Rollout=$null
            Stop-ChangedSelection4
            foreach($n in $ui.Selected){Stop-Approval4 $n}
            Log-Action 'Protection' ($ui.Selected -join ', ')
            Render-Page;Notice 'Protection enabled. Already dispatched actions may still finish.' $good;return
        }
    }
    if ($ui.Demo){Notice 'Isolated preview. Live actions and exports are disabled.' $accent;return}
    if (!$ui.Server -and $key -eq 'copyHwInfoPath'){
        [Windows.Clipboard]::SetText('C:\ProgramData\StationDesk\Sensors\HWiNFO.csv')
        Notice 'Copied the HWiNFO log path. Paste it into the Start Logging file dialog.' $good
        return
    }
    if (!$ui.Server -and $key -eq 'openHwInfo'){
        Notice (Open-StudioHwInfo4) $good
        return
    }
    if ($key -in 'exportCsv','exportReport','exportLog','exportInventory','exportGames','exportRehearsal'){Save-Report4 $key;return}
    if (Busy4){throw 'Wait for pending checks to finish.'}
    if ($key -eq 'vendorPackage'){Request-VendorPackage4 $arg;return}
    if ($key -eq 'driverRecovery'){Request-DriverRecovery4 $arg;return}
    if ($key -eq 'recordGame'){Show-GameReview4 $arg;return}
    if ($key -eq 'refresh'){
        if ($ui.Server){Read-Roster4;Notice 'Reading the event roster...' -Reading Roster}
        else {$ui.PendingLocal=$true;Read-Seats;Notice 'Reading local station status...' -Reading Status}
        return
    }
    if ($key -eq 'elevate' -and !$ui.Server) {
        $base='C:\Program Files\StationDesk'
        if ($PSScriptRoot -ine "$base\Studio"){throw 'Install the station client before opening administrator tools.'}
        Start-Process -FilePath "$base\StationDesk.Client.exe" -Verb RunAs -WindowStyle Hidden
        return
    }
    if ($key -eq 'deviceManager' -and !$ui.Server -and $ui.Admin) {
        Start-Process -FilePath "$env:SystemRoot\System32\mmc.exe" -ArgumentList "$env:SystemRoot\System32\devmgmt.msc" -WindowStyle Normal
        return
    }
    if ($key -eq 'copyChrome' -and !$ui.Server -and !$ui.Admin){
        $url=Get-EventHome4
        [Windows.Clipboard]::SetText($url);Notice "Copied $url" $good;return
    }
    $targets=@($ui.Selected);$labels=$targets -join ', '
    if (!$ui.Server){
        switch ($key){
            maintenance {
                if ($ui.Admin){throw 'Use the standard User desktop.'}
                if ($ui.ServiceUntil){
                    $ui.ServiceUntil=$null;Notice 'Automatic maintenance ended. Check launcher queues before play.';Render-Page;return
                }
                if((Get-State $ui.Focus) -notin 'Online','Review' -or $ui.Local.Session -ne 'User' -or $ui.Local.Games){throw 'Refresh this station and close games before maintenance.'}
                if(CheckPrompt 'One hour of maintenance' 'While this app stays open, check for updates and open missing official launchers every ten minutes. Their auto-update settings control downloads. A running game ends the maintenance window. Closing StationDesk leaves any launcher downloads running.'){
                    $ui.ServiceUntil=(Get-Date).AddHours(1)
                    $ui.NextPatch=Get-Date
                    Render-Page
                }
            }
            material {$path=ChoosePath;if($path){Run-Job4 Material @{Path=$path}}}
            enroll {
                $m=$ui.Material;$name=$ui.Focus
                if (!$ui.Admin -or !$m){throw 'Review the event folder with administrator access.'}
                $prompt="Verify the physical label $name and wired adapter $($arg.Address) / $($arg.Mac). Compare the full management key $($m.Fingerprint) and addresses $($m.OperatorIP) / $(ShowValue $m.OperatorWifiIP). Finish Windows setup, silence User notifications, clean up the verified answer file, enable automatic SSH with a local SYSTEM task for one boot retry, enable Remote Desktop and export the public identity into $($m.Folder)."
                $prompt+=' Allow IPv4 ping on Ethernet from the reserved management addresses.'
                if ([IO.Directory]::Exists("$PSScriptRoot\PresentMon")){$prompt+=' Start PresentMon at User sign-in with a SYSTEM task for the three supported games. Automatically remove completed HWiNFO recordings older than seven days.'}
                if(CheckPrompt 'Enroll station' $prompt){
                    Run-Job4 Enroll @{Enrollment=@{Seat=$name;Alias=$arg.Alias;Address=$arg.Address;Mac=$arg.Mac;Folder=$m.Folder;ExpectedFingerprint=$m.Fingerprint;OperatorIP=$m.OperatorIP;OperatorWifiIP=$m.OperatorWifiIP;ServerEndpoint=$m.ServerEndpoint;AutomaticSsh=$true}}
                }
            }
            local {Local-Action $arg}
            default {throw 'Unavailable on this client.'}
        }
        return
    }
    switch ($key) {
        idle {
            $request=New-RecipientRequest4 SetIdle
            if(CheckPrompt 'Set idle' "Confirm all players have finished on $labels. This allows power, game and Remote Desktop actions."){
                Start-RecipientCheck4 $request
            }
        }
        distribute {Request-Distribution4 $arg}
        makeDriver {Request-DriverBuild4 $arg}
        copyDevice {
            if ($arg -cnotmatch '^(?:PCI|USB|HDAUDIO|INTELAUDIO|ACPI)\\[A-Z0-9_&.-]{4,190}\z'){throw 'Invalid hardware ID.'}
            [Windows.Clipboard]::SetText($arg)
            Notice 'Copied the hardware ID.' $good
        }
        vendor4 {
            if ($targets.Count -ne 1 -or $arg -cnotin 'NVIDIA','AMD','Intel'){throw 'Select one compatible idle station.'}
            $request=New-RecipientRequest4 VendorTool $arg
            if (CheckPrompt 'Open vendor tool' "Open the installed $arg application on $labels. Complete the vendor review locally. Do not start a competing Windows installation."){
                Start-RecipientCheck4 $request
            }
        }
        send {
            Assert-Eligible $targets $arg
            $msg='';$explain="Send $arg to $labels"
            if($arg -eq 'Message'){
                $msg=FieldText msg
                if (!$msg){throw 'Enter the announcement first.'}
                $explain="Send to $labels   /   $msg"
            }
            if($arg -in 'Restart','Shutdown'){$explain+=". Confirm work has been saved on every selected station."}
            if($arg -eq 'Join') {
                if(!$ui.Event.ServerEndpoint){throw 'The event has no CS2 server address.'}
                $msg=$ui.Event.ServerEndpoint
                $explain="Launch CS2 on $labels and join $msg. Allow up to two minutes for the Client to confirm the connection. Approve any Steam prompt on the station."
            }
            if($arg -eq 'Pause'){$explain="Show a 60-second break on $labels."}
            if($arg -eq 'StartCapture'){$explain="Resume automatic frame capture on $labels. On manual stations, replace the previous ten-minute capture. Start the game afterwards."}
            if($arg -eq 'StopCapture'){$explain="Stop frame capture on $labels. Automatic capture resumes at the next User sign-in or when you choose Start capture."}
            if($arg -eq 'PolicyOn'){$explain="Exclude drivers from routine quality updates on $labels until restoration or withdrawal. Keep Windows servicing and restart schedules active."}
            if($arg -eq 'PolicyOff'){$explain="Restore the previous driver policy on $labels. Externally managed values are preserved."}
            $request=New-RecipientRequest4 $arg $msg
            if($arg -ne 'CheckUpdates' -and !(CheckPrompt 'Confirm station action' $explain)){Log-Action "$arg cancelled" $labels;return}
            Start-RecipientCheck4 $request
        }
        connect {
            if (@($ui.Jobs|Where-Object Kind -eq 'Terminal').Count) {throw 'Close the previous terminal before opening another session.'}
            if($targets.Count -ne 1){throw 'Select exactly one station.'}
            $n=$targets[0];$seat=Get-Seat4 $n;Assert-Eligible $targets $arg
            $request=New-RecipientRequest4 $arg "$arg $n"
            if ($arg -eq 'RDP'){Run-Job4 Rdp @{Seat=$seat;Request=$request};return}
            if(CheckPrompt "$arg   /   $n" "Full administrator access at $($seat.Address). Match protection cannot restrict terminal commands or file transfers. Check $($seat.Fingerprint)."){
                Start-RecipientCheck4 $request
            }
        }
        preset {
            if(!(CheckPrompt 'Prepare preset' 'Choose the reviewed CS2 folder with Player and Graphics, or a folder with event.cfg and optional cs2_video.txt. Then choose the parent folder for a new package.')){return}
            $src=ChoosePath;if(!$src){return};$dest=ChoosePath;if(!$dest){return}
            Run-Job4 Preset @{Path=$src;Destination=(Join-Path $dest "StationDesk-Preset-$(Get-Date -Format yyyyMMdd-HHmmss)")}
        }
        setup {
            if ($arg -in 'Unload','Archive','Resume','Wifi' -and @($ui.Jobs|Where-Object Kind -eq 'Terminal').Count){throw 'Close the current administrator terminal first.'}
            Route-Setup $arg
        }
        trust {
            if(CheckPrompt 'Trust physical station' "Compare $($arg.Host)  /  $($arg.Address)  /  $($arg.Mac) and this entire key with the client   $($arg.Fingerprint)"){
                Run-Job4 Trust @{Seat=$arg;Confirmation=$arg.Host}
            }
        }
        retire {
            if (@($ui.Jobs|Where-Object Kind -eq 'Terminal').Count){throw 'Close the active terminal first.'}
            if(CheckPrompt "Retire $($arg.Host)" 'Withdraw locally first. This removes only the trusted identity from the management server.'){
                Run-Job4 Retire @{Seat=$arg;Confirmation="RETIRE $($arg.Host)"}
            }
        }
        default {throw 'Unknown command.'}
    }
}
