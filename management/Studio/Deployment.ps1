function Draw-Deployment($parent) {
    if ($ui.DeploymentView -eq 'StationNet') {
        # Body is cleared during a redraw. Reattach the same controls and sender.
        if (!$ui.NetworkDesk) {$ui.NetworkDesk=New-NetworkDesk4}
        Put $parent $ui.NetworkDesk.Root
        return
    }
    $eventInfo=$ui.Event
    if (!$eventInfo.Exists){
        $p=Card $parent 'Create event' 'Reserve both addresses on your network. Generate the private event key using the OpenSSH passphrase prompt. Only public setup files go on the USB drive.'
        Entry $p ip 'Ethernet IPv4' $ui.WiredIP
        Entry $p wifi 'Wi-Fi IPv4 (optional)' $ui.WifiIP
        Entry $p endpoint 'CS2 IPv4 and port (optional)' ''
        $r=Panel $p wrap;Btn $r 'Create event' setup Create primary;Btn $r 'Check prerequisites' setup Preflight
        $p=Card $parent 'Resume interrupted event' 'Use only a trusted archive from this management server. Verify the roster before loading its key.'
        Entry $p archive 'Archive folder name' ''
        Btn $p 'Restore archive' setup Resume
        Draw-DriverRecovery4 (Card $parent 'Offline drivers' 'Prepare signed recovery files before enrollment or a network connection.')
        return
    }
    $p=Card $parent 'Event workspace'
    Pair $p 'Ethernet' $eventInfo.OperatorIP
    Pair $p 'Wi-Fi' (ShowValue $eventInfo.OperatorWifiIP)
    Pair $p 'CS2 server' (ShowValue $eventInfo.ServerEndpoint)
    Txt $p $eventInfo.Fingerprint 14 $accent SemiBold '0,9,0,10' $true
    $r=Panel $p wrap
    if ($eventInfo.KeyLoaded){Btn $r 'Unload key' setup Unload}else{Btn $r 'Load event key' setup Load primary}
    Btn $r 'Export public USB folder' setup Export primary;Btn $r 'Check prerequisites' setup Preflight
    Btn $r 'Network guide' linkGuide
    Entry $p wifi 'Reserved Wi-Fi IPv4' $eventInfo.OperatorWifiIP
    Btn $p 'Update Wi-Fi reservation' setup Wifi
    Txt $p 'Switching is automatic for registered addresses. A new reservation also needs local approval on every enrolled station.' 13 $muted
    Rule $p
    Entry $p endpoint 'CS2 server for Join (private IPv4 and port)' $eventInfo.ServerEndpoint
    Btn $p 'Save CS2 server' setup SaveEndpoint
    Txt $p 'Example 10.1.1.10:27015. Clear the field and save to disable Join. The next Join uses this address with updated clients. Export a fresh setup folder for new stations.' 13 $muted
    $p=Card $parent 'Trust stations' 'Compare the whole fingerprint, seat label, IP and MAC with the physical station before accepting a new identity.'
    $r=Panel $p wrap;Btn $r 'Select identity' setup Import;Btn $r 'Inspect folder' setup Folder
    foreach($q in $ui.Candidates){
        Rule $p
        Txt $p "$($q.Host)     $($q.Address)     $($q.Mac)" 14 $white SemiBold
        if($q.Problem){Txt $p $q.Problem 13 $bad;continue}
        Txt $p $q.Fingerprint 13 $accent SemiBold '0,7' $true
        if(!$q.AlreadyTrusted){Btn $p "Trust $($q.Host)" trust $q primary}else{Txt $p 'Already trusted' 13 $good}
    }
    $p=Card $parent 'Game files' 'Build a portable, verified CS2 settings package for installation on event stations.'
    $r=Panel $p wrap;Btn $r 'Prepare preset' preset;Btn $r 'Preset guide' gameGuide
    if ($ui.PresetHash){Entry $p digest 'Manifest SHA-256' $ui.PresetHash;$ui.Fields.digest.IsReadOnly=$true}
    Draw-DriverRecovery4 (Card $parent 'Offline drivers' 'Prepare signed recovery files for a station that cannot connect yet.')
    $p=Card $parent 'Registered stations' 'Withdrawing access on the client must come before retiring its identity here.'
    foreach ($s in $ui.Seats){
        $r=Panel $p dock '0,5';Btn $r 'Retire' retire $s danger;[Windows.Controls.DockPanel]::SetDock($r.Children[0],'Right')
        $c=Panel $r;Txt $c "$($s.Host)     $($s.Address)     $($s.Mac)     /     $($s.Group)" 14 $white SemiBold
        Txt $c $s.Fingerprint 13 $muted Normal '0,4' $true
    }
    Btn $p 'Archive event' setup Archive danger
}
function Draw-Enrollment($parent) {
    if (!$ui.Admin){
        $p=Card $parent 'Local setup' 'Administrator approval is required for enrollment and access changes. Keep the User desktop signed in.'
        Btn $p 'Open administrator tools' elevate $null primary
        return
    }
    $name=$ui.Focus
    $p=Card $parent "Windows setup   /   $name" 'Check the physical seat label and connect Ethernet. Only verified deployment files are eligible for cleanup.'
    $r=Panel $p wrap;Btn $r 'Finish Windows setup' local Initialize;Btn $r 'Run diagnostics' readiness
    if ($ui.Demo){Btn $r $(if ($ui.Local.Enrolled){'Preview new enrollment'}else{'Preview enrolled station'}) previewSetup}
    if(!$ui.Local.Enrolled){
        $p=Card $parent 'Enroll station' 'Choose the current public USB folder and check the management fingerprint on both screens.'
        Btn $p 'Review public folder' material $null primary
        if ($ui.Local.Enrolled -eq $false){
            Btn (Panel $p wrap) 'Retry previous event cleanup' local FinishCleanup ghost
        }
        if($ui.Material) {
            $m=$ui.Material;Txt $p $m.Fingerprint 14 $accent SemiBold '0,8' $true
            Pair $p 'Ethernet' $m.OperatorIP;Pair $p 'Wi-Fi' (ShowValue $m.OperatorWifiIP)
            Pair $p 'CS2 server' (ShowValue $m.ServerEndpoint)
            foreach($adapter in $ui.Adapters){
                Rule $p;Txt $p $adapter.Label 14 $white SemiBold '0,0,0,10'
                Btn $p 'Set up, enroll and verify' enroll $adapter primary
            }
            if (!$ui.Adapters.Count){Txt $p 'No eligible wired adapter. Check the Ethernet connection.' 13 $bad}
        }
    } else {
        $p=Card $parent 'Station identity' 'Check this public fingerprint against the management server.'
        Pair $p 'Ethernet' "$($ui.Local.Address)   /   $($ui.Local.Mac)"
        Txt $p $ui.Local.Fingerprint 14 $accent SemiBold '0,9' $true
        $r=Panel $p wrap
        Btn $r 'Verify station' local Verify primary;Btn $r 'Verify and export' local ExportIdentity
        $p=Card $parent 'SSH startup' 'Automatic starts SSH during boot. If the first start fails, StationDesk waits up to two minutes for the enrolled Ethernet address and retries once. Delayed automatic leaves timing to Windows.'
        Pair $p 'Configured mode' (ShowValue $ui.Local.SshStartup)
        $r=Panel $p wrap
        Btn $r 'Use automatic startup' local SshAuto
        Btn $r 'Use delayed startup' local Repair
        $p=Card $parent 'Management addresses' 'Keep the wired reservation. Close SSH and RDP sessions before changing access.'
        Pair $p 'Primary' $ui.Local.OperatorIP
        Entry $p wifi 'Wi-Fi IPv4 (blank removes wireless access)' $ui.Local.OperatorWifiIP
        Btn $p 'Update access' local Wifi
        $p=Card $parent 'End of event' 'Sign out of all game accounts. Withdraw server access here, then retire this station on the server.'
        Btn $p 'Withdraw access' local Withdraw danger
    }
    if($ui.Message){$p=Card $parent 'Latest result';Txt $p $ui.Message 13 $muted}
}
function Draw-LocalManage($parent){
    if($ui.Admin) {
        $p=Card $parent 'Management access' 'Only enrolled addresses are permitted. Ensure the player is idle before opening an RDP session.'
        $r=Panel $p wrap;Btn $r 'Verify SSH' local Verify;Btn $r 'Test RDP' local CheckRdp;Btn $r 'Enable RDP' local EnableRdp;Btn $r 'Disable RDP' local DisableRdp danger
        $p=Card $parent 'Windows notifications' 'Applies to User only. Organizer messages and UAC remain available.'
        $r=Panel $p wrap;Btn $r 'Verify' local CheckNotices;Btn $r 'Silence notifications' local ApplyNotices;Btn $r 'Restore' local RestoreNotices
        $p=Card $parent 'Install approved preset' 'Check the SHA-256 from the management server before selecting the preset package.'
        Entry $p hash 'Manifest SHA-256' '' 0 64
        Btn $p 'Import folder' local InstallPreset
        $p=Card $parent 'Steam seat list' 'Use public profiles only. Copy the version and SHA-256 from the dashboard. Newer lists replace older assignments.'
        Entry $p mapVersion 'Approved version' '' 0 10
        Entry $p mapHash 'Approved list SHA-256' '' 0 64
        Btn $p 'Import seat CSV' local ImportMap
        $p=Card $parent 'Chrome Home and startup' 'Close Chrome first. Check chrome://policy and verify Alt+Home and a normal restart. Use the User settings guide if policy is unavailable.'
        $r=Panel $p wrap;Btn $r 'Apply event policy' local RepairChrome;Btn $r 'Restore previous' local RestoreChrome
        $p=Card $parent 'Windows driver policy' 'Save and restore the current setting during managed maintenance. Review any external policy first.'
        $r=Panel $p wrap;Btn $r 'Exclude drivers temporarily' local PolicyOn;Btn $r 'Restore driver policy' local PolicyOff
    } else {
        $p=Card $parent 'Player checks' 'Verify automatic sign-in after two full shutdowns. Save your work and sign out of launchers first.'
        $r=Panel $p wrap;Btn $r 'Verify player' local Player;Btn $r 'Full shutdown' local Cold danger
        $p=Card $parent 'Chrome preferences' 'Check the startup page and Home button after closing Chrome.'
        $r=Panel $p wrap;Btn $r 'Verify both' local ChromeCheck;Btn $r 'Home page' local ChromeHome;Btn $r 'Startup pages' local ChromeStartup;Btn $r 'Copy event URL' copyChrome
        Txt $p "Open chrome://settings/appearance and enable Home with the custom address $(Get-EventHome4). At chrome://settings/onStartup select a specific page and use the same address." 13 $muted
    }
    if ($ui.Message){$p=Card $parent 'Latest result';Txt $p $ui.Message 13 $white}
}
