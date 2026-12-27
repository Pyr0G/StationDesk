# Fresh accounts can reach the menu and exit without ever saving a video file.
# Build a local video.cfg only for a complete quality preset. Never borrow a
# player's profile or ship another PC's graphics device or monitor settings.
function Get-FirstVideoBytes4($Approved) {
    if (!$Approved -or $Approved.Count -ne 13 -or $Approved.Contains('defaultres')){
        throw 'A new CS2 profile requires the complete tournament quality preset.'
    }
    $lines=foreach($key in $Approved.Keys){
        '    "setting.'+$key+'" "'+$Approved[$key]+'"'
    }
    $nl=[Environment]::NewLine
    $quality=Get-StudioVideoFields ([Text.Encoding]::ASCII.GetBytes(($lines -join $nl))) -QualityOnly
    if ($quality.Count -ne 13){throw 'Check the tournament video fields.'}
    $display=@(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object {
        $_.CurrentHorizontalResolution -and $_.CurrentVerticalResolution
    })
    if ($display.Count -ne 1 -or $display[0].PNPDeviceID -notmatch '^PCI\\VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})(?:&|\\|$)'){
        throw 'Cannot identify one active graphics adapter. Save video settings in CS2 first.'
    }
    $vendor=[Convert]::ToInt32($Matches[1],16)
    $device=[Convert]::ToInt32($Matches[2],16)
    $width=[int]$display[0].CurrentHorizontalResolution
    $height=[int]$display[0].CurrentVerticalResolution
    if (!$vendor -or !$device -or $width -lt 800 -or $height -lt 600 -or $width -gt 16384 -or $height -gt 16384){
        throw 'Check the local graphics adapter and desktop size.'
    }
    # Valve video.cfg v17 as emitted on the pilot. Borderless desktop uses
    # the current desktop size and refresh. Leave capability levels, latency,
    # monitor selection and aspect ratio to the game.
    $values=[ordered]@{
        Version=17;VendorID=$vendor;DeviceID=$device;Autoconfig=2
        'setting.defaultres'=$width;'setting.defaultresheight'=$height
        'setting.refreshrate_numerator'=0;'setting.refreshrate_denominator'=0
        'setting.fullscreen'=0;'setting.coop_fullscreen'=1;'setting.nowindowborder'=1
    }
    $body=foreach($key in $values.Keys){'    "'+$key+'" "'+$values[$key]+'"'}
    $file=@('"video.cfg"','{')+$body+$lines+@('}','')
    $bytes=[Text.Encoding]::ASCII.GetBytes(($file -join $nl))
    $check=Get-StudioVideoPatch $bytes $Approved
    if ($check.Found -ne 13 -or $check.Changed){throw 'New CS2 video file failed quality verification.'}
    return ,$bytes
}

function Get-MissingVideoStatus4([string]$Path,[string]$State) {
    if ([IO.File]::Exists("$State\manual.txt")){return 'Restored / automatic video off'}
    # Missing after an earlier apply, a Valve backup or a previous interrupted
    # transaction is not evidence of a fresh profile.
    if ([IO.Directory]::Exists($State) -or [IO.File]::Exists($State) -or
        [IO.File]::Exists("$Path.bak") -or [IO.Directory]::Exists($Path)){return 'Missing video / review'}
    return 'New profile / video pending'
}

function Initialize-VideoFolder4($Layout,[string]$Path) {
    $base="$($Layout.Steam)\userdata"
    if (!$Path.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase) -or
        $Path.Substring($base.Length) -cnotmatch '^\\([1-9][0-9]{0,9})\\730\\local\\cfg\\cs2_video\.txt\z'){
        throw 'Invalid Steam video path.'
    }
    $folder=$base+'\'+$Matches[1]
    # Steam owns the account root. Create only the three CS2 subfolders.
    Assert-StudioGamePath $folder -Folder
    foreach($part in '730','local','cfg'){
        $folder=[IO.Path]::Combine($folder,$part)
        Assert-StudioGamePath $folder -Folder -MissingOK
        if (![IO.Directory]::Exists($folder)){$null=[IO.Directory]::CreateDirectory($folder)}
        Assert-StudioGamePath $folder -Folder
    }
}

function Assert-VideoIdentity4($Layout,$Target) {
    $now=Get-StudioVideoTarget $Layout
    if ($now.Path -cne $Target.Path -or
        ($Target.PSObject.Properties['SteamPid'] -and $now.SteamPid -ne $Target.SteamPid)){
        throw 'Active profile changed. Retry locally.'
    }
}
