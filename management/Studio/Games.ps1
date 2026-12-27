#Requires -Version 5.1
# Dot-source only. No launcher credentials, sign-in automation or privileged player processes.
# The client dispatches strictly enumerated launcher requests in the player session.
. "$PSScriptRoot\FirstVideo.ps1"

function Get-StudioFortniteExecutable([string]$Primary='C:\Users\User\Epic Games\Fortnite',
                                      [string]$Alternate='C:\Program Files\Epic Games\Fortnite') {
    $leaf='FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
    if (![IO.File]::Exists("$Primary\$leaf") -and [IO.File]::Exists("$Alternate\$leaf")) {return "$Alternate\$leaf"}
    return "$Primary\$leaf"
}

function Get-StudioGameLayout {
    $steam='C:\Program Files (x86)\Steam'
    $game="$steam\steamapps\common\Counter-Strike Global Offensive\game"
    [pscustomobject]@{
        Steam=$steam
        Game=$game
        Cfg="$game\csgo\cfg\event.cfg"
        Bundle=if ([IO.Directory]::Exists("C:\Program Files\StationDesk Data\Games\CurrentPreset")) {"C:\Program Files\StationDesk Data\Games\CurrentPreset"} else {"$PSScriptRoot\Preset"}
        Backup="C:\Program Files\StationDesk Data\Games"
        Fortnite=Get-StudioFortniteExecutable
        EpicCatalog='C:\ProgramData\Epic\UnrealEngineLauncher\LauncherInstalled.dat'
        EpicJournal='C:\Users\User\AppData\Local\com.epicgames.eglv2\installations.jsonl'
        RiotProduct='C:\ProgramData\Riot Games\Metadata\valorant.live\valorant.live.product_settings.yaml'
        Valorant='C:\Riot Games\VALORANT\live\ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe'
    }
}

function Assert-StudioGamePath([string]$Path,[switch]$Folder,[switch]$MissingOK) {
    if ($Path -notmatch '^[A-Za-z]:\\[^:]+$' -or $Path -ne [IO.Path]::GetFullPath($Path)) {throw 'Use an absolute local path.'}
    $part=$Path.Substring(0,3)
    foreach ($leaf in $Path.Substring(3).Split('\')) {
        if (!$leaf -or $leaf -match '[. ]$') {throw 'Invalid path component.'}
        $part=[IO.Path]::Combine($part,$leaf)
        if ($part -eq $Path -and $MissingOK -and ![IO.File]::Exists($part) -and ![IO.Directory]::Exists($part)) {return}
        $attr=[IO.File]::GetAttributes($part)
        if ($attr -band [IO.FileAttributes]::ReparsePoint) {throw 'Redirected game paths are unsupported.'}
        if (($part -ne $Path -or $Folder) -and ![IO.Directory]::Exists($part)) {throw 'Expected a game folder.'}
    }
    if (!$Folder -and ![IO.File]::Exists($Path)) {throw 'Expected a game file.'}
}

function Read-StudioGameBytes([string]$Path,[int]$Limit=65536) {
    Assert-StudioGamePath $Path
    $file=[IO.File]::Open($Path,'Open','Read','Read')
    try {
        if ($file.Length -lt 1 -or $file.Length -gt $Limit) {throw 'Invalid game metadata size.'}
        $reader=[IO.BinaryReader]::new($file)
        $bytes=$reader.ReadBytes([int]$file.Length)
        if ($bytes.Length -ne $file.Length) {throw 'File changed during inspection.'}
        return ,$bytes
    } finally {$file.Dispose()}
}

function Get-StudioGameHash([byte[]]$Bytes) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try {return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','')}
    finally {$sha.Dispose()}
}

function Write-StudioGameBytes([string]$Path,[byte[]]$Bytes,[switch]$Replace) {
    Assert-StudioGamePath $Path -MissingOK
    $temp=[IO.Path]::Combine([IO.Path]::GetDirectoryName($Path),('station-'+[guid]::NewGuid().ToString('N')+'.tmp'))
    $file=[IO.File]::Open($temp,'CreateNew','Write','None')
    try {
        try {$file.Write($Bytes,0,$Bytes.Length);$file.Flush($true)} finally {$file.Dispose()}
        if ($Replace) {[IO.File]::Replace($temp,$Path,[NullString]::Value)}
        else {[IO.File]::Move($temp,$Path)}
    } finally {
        if ([IO.File]::Exists($temp)) {
            Assert-StudioGamePath $temp
            [IO.File]::Delete($temp)
        }
    }
    if ([IO.FileInfo]::new($Path).Length -ne $Bytes.Length -or (Get-FileHash -LiteralPath $Path).Hash -cne (Get-StudioGameHash $Bytes)) {throw 'Game file verification failed.'}
}

function Assert-StudioPresetText([byte[]]$Bytes) {
    $text=[Text.UTF8Encoding]::new($false,$true).GetString($Bytes).TrimStart([char]0xfeff)
    $setting='(?:cl_(?:crosshair[a-z0-9_]*|hud_[a-z0-9_]+|radar_[a-z0-9_]+|prefer_lefthanded|showloadout|showfps|teamid_overhead_[a-z0-9_]+)|hud_scaling|hud_showtargetid|viewmodel_(?:fov|offset_[xyz]|presetpos)|sensitivity|zoom_sensitivity_ratio|safezone[xy]|volume|voice_modenable|snd_(?:[a-z0-9_]*volume|headphone_eq|spatialize_lerp|mute_losefocus)|fps_max(?:_ui)?|rate|con_enable)'
    $button='(?:[a-z0-9_]+)'
    $action='(?:[+](?:attack2?|forward|back|left|right|duck|jump|sprint|reload|use|voicerecord|showscores|lookatweapon)|slot(?:[0-9]|1[0-2])|drop|lastinv|player_ping|toggleconsole|messagemode2?|buymenu|switchhands|invprev|invnext|toggle cl_radar_scale [0-9.]+ [0-9.]+|buy [a-z0-9_]+(?:; *buy [a-z0-9_]+)?)'
    # Exact additional controls from the reviewed event profile. Never accept arbitrary console chains.
    $extra=@(
        'm_pitch','m_yaw','mouse_inverty','option_duck_method','option_speed_method','crosshair'
        'cl_ironsight_dot_scale','cl_ironsight_usecrosshaircolor','cl_grenadecrosshair_keepusercrosshair'
        'cl_teamcounter_playercount_instead_of_avatars','cl_teammate_colors_show','cl_force_spec_hud_color_to_team'
        'cl_show_equipped_character_for_player_avatars','cl_show_clan_in_death_notice','cl_allow_animated_avatars'
        'cl_hide_avatar_images','cl_show_observer_crosshair','cl_observed_bot_crosshair'
        'cl_scoreboard_survivors_always_on','cl_weapon_selection_rarity_color','cl_versus_intro','cl_disable_round_end_report'
        'cl_buywheel_donate_key','cl_buywheel_nonumberpurchasing','cl_debounce_zoom','cl_silencer_mode'
        'cl_sniper_auto_rezoom','cl_sniper_delay_unscope','cl_sniper_show_inaccuracy','cl_use_opens_buy_menu'
        'cl_weapon_stealth_reload_toggle','cl_use_last_selected_weapon_slot_position','cl_dm_buyrandomweapons'
        'cl_autohelp','cl_player_ping_mute','cl_radial_radio_tap_to_ping','cl_inventory_radial_immediate_select'
        'cl_inventory_radial_tap_to_cycle','cl_predict_body_shot_fx','cl_predict_head_shot_fx','cl_predict_kill_ragdolls'
        'r_drawtracers_firstperson','r_player_visibility_mode','r_fullscreen_gamma','r_show_build_info','cl_net_buffer_ticks'
        'snd_mute_mvp_music_live_players','snd_steamaudio_enable_perspective_correction','voice_vox','closecaption'
        'cl_mute_all_but_friends_and_party','cl_mute_enemy_team','snd_music_settings_mode'
        'cl_grenadecrosshair(?:delay)?_(?:decoy|explosive|fire|flash|smoke)','cl_buymenu_(?:ct|t)_nextround_(?:high|low)'
    )
    $setting='(?:'+$setting+'|'+($extra -join '|')+')'
    $special=@('bind "CAPSLOCK" "noclip"','bind "F3" "bot_place"','bind "F4" "say !r"',
               'bind "F5" "ent_fire smokegrenade_projectile kill"','bind "F6" "sv_rethrow_last_grenade"')
    $count=0
    $lineNumber=0
    foreach ($raw in ($text -split '\r?\n')) {
        $lineNumber++
        $line=$raw.Trim()
        if (!$line) {continue}
        if ($line -notmatch '^[ -~]{1,256}\z') {throw "Malformed preset line $lineNumber."}
        $number='(?:-?[0-9]{1,8}(?:\.[0-9]{1,9})?|true|false)'
        $cmd='^'+$setting+' +(?:'+$number+'|"'+$number+'") *;?$'
        $bind='^bind +(?:'+$button+'|"'+$button+'") +(?:"'+$action+'"|'+$action+') *;?$'
        if ($line -notmatch $cmd -and $line -notmatch $bind -and $line -cnotin $special) {throw "Unapproved command on line $lineNumber. Use only tournament settings and direct binds."}
        $count++
    }
    if (!$count) {throw 'The event preset is empty.'}
}

# Read only graphics settings. Never transfer machine IDs, device selection or a full Steam profile.
function Get-StudioVideoFields([byte[]]$Bytes,[switch]$QualityOnly,[switch]$PartialDisplay) {
    $text=[Text.UTF8Encoding]::new($false,$true).GetString($Bytes).TrimStart([char]0xfeff)
    $allowed='mat_vsync|shaderquality|r_texturefilteringquality|msaa_samples|r_csgo_cmaa_enable|videocfg_(?:shadow_quality|dynamic_shadows|texture_detail|particle_detail|ao_detail|hdr_detail|fsr_detail|parallax_detail)'
    if (!$QualityOnly) {$allowed+='|defaultres|defaultresheight|refreshrate_numerator|refreshrate_denominator|fullscreen|nowindowborder|aspectratiomode|r_low_latency'}
    $values=[ordered]@{}
    foreach ($line in ($text -split '\r?\n')) {
        if ($line -cmatch ('^\s*"setting\.('+$allowed+')"\s+"(-?\d{1,8})"\s*$')) {
            $key=$Matches[1];$value=$Matches[2]
            if ($values.Contains($key)) {throw 'Duplicate video setting.'}
            $values[$key]=$value
        } elseif ($QualityOnly -and $line.Trim()) {throw 'Expected quality settings only. Remove display, device and unsupported fields.'}
    }
    if (!$values.Count) {throw 'No recognized video settings.'}
    if ($QualityOnly -or $PartialDisplay) {return $values}
    foreach ($key in 'defaultres','defaultresheight','refreshrate_numerator','refreshrate_denominator') {
        if (!$values.Contains($key) -or [int]$values[$key] -le 0) {throw 'Expected a complete video mode.'}
    }
    return $values
}

function New-StudioPreset {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Destination)
    $ErrorActionPreference='Stop'
    Assert-StudioGamePath $Source -Folder
    Assert-StudioGamePath $Destination -Folder -MissingOK
    if (Test-Path -LiteralPath $Destination) {throw 'Choose a new preset folder.'}
    $quality=$false
    if ([IO.File]::Exists("$Source\Player\event.cfg")) {
        if ([IO.File]::Exists("$Source\event.cfg") -or [IO.File]::Exists("$Source\cs2_video.txt")) {throw 'Choose one preset source.'}
        $player=Read-StudioGameBytes "$Source\Player\event.cfg"
        $lines=[Text.UTF8Encoding]::new($false,$true).GetString($player).TrimStart([char]0xfeff) -split '\r?\n'
        $cfg=[Text.Encoding]::UTF8.GetBytes(((@($lines | Where-Object {$_.Trim() -and $_ -notmatch '^\s*//'}) -join "`r`n")+"`r`n"))
        $quality=$true
    } else {$cfg=Read-StudioGameBytes "$Source\event.cfg"}
    Assert-StudioPresetText $cfg
    $manifest=[ordered]@{Version=1;EventHash=(Get-StudioGameHash $cfg);VideoHash=''}
    if ($quality -or (Test-Path -LiteralPath "$Source\cs2_video.txt")) {
        $sourceVideo=if ($quality) {$manifest.Version=2;"$Source\Graphics\quality-only.txt"} else {"$Source\cs2_video.txt"}
        $fields=Get-StudioVideoFields (Read-StudioGameBytes $sourceVideo) -QualityOnly:$quality
        $lines=@(foreach($name in $fields.Keys) {'"setting.'+$name+'" "'+$fields[$name]+'"'})
        $video=[Text.Encoding]::ASCII.GetBytes(($lines -join [Environment]::NewLine))
        $manifest.VideoHash=Get-StudioGameHash $video
    }
    $null=New-Item -ItemType Directory -Path $Destination
    Write-StudioGameBytes "$Destination\event.cfg" $cfg
    if ($manifest.VideoHash) {Write-StudioGameBytes "$Destination\graphics.txt" $video}
    $manifestBytes=[Text.Encoding]::ASCII.GetBytes(($manifest|ConvertTo-Json -Compress))
    Write-StudioGameBytes "$Destination\manifest.json" $manifestBytes
    [pscustomobject]@{Folder=$Destination;ManifestHash=(Get-StudioGameHash $manifestBytes);Video=[bool]$manifest.VideoHash}
}

function Get-StudioPreset([string]$Folder) {
    $raw=Read-StudioGameBytes "$Folder\manifest.json" 1024
    $meta=[Text.Encoding]::ASCII.GetString($raw)|ConvertFrom-Json -ErrorAction Stop
    if ($meta.Version -notin 1,2 -or ($meta.Version -eq 2 -and !$meta.VideoHash) -or $meta.EventHash -cnotmatch '^[A-F0-9]{64}\z' -or
        $meta.VideoHash -isnot [string] -or $meta.VideoHash -cnotmatch '^(?:[A-F0-9]{64})?\z') {throw 'Invalid preset manifest.'}
    $cfg=Read-StudioGameBytes "$Folder\event.cfg"
    if ((Get-StudioGameHash $cfg) -cne $meta.EventHash) {throw 'Preset checksum mismatch.'}
    Assert-StudioPresetText $cfg
    $video=$null
    $bytes=$null
    if ($meta.VideoHash) {
        $bytes=Read-StudioGameBytes "$Folder\graphics.txt"
        if ((Get-StudioGameHash $bytes) -cne $meta.VideoHash) {throw 'Video checksum mismatch.'}
        $video=Get-StudioVideoFields $bytes -QualityOnly:($meta.Version -eq 2)
    }
    [pscustomobject]@{
        Cfg=$cfg;Hash=$meta.EventHash;Video=$video;VideoBytes=$bytes
        ManifestBytes=$raw;ManifestHash=(Get-StudioGameHash $raw)
    }
}

function Assert-StudioGameActor([switch]$Player,[switch]$Local) {
    $pc=[Environment]::MachineName
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $admin=[Security.Principal.WindowsPrincipal]::new($id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($pc -notmatch '^PC-(?:0[1-9]|1[0-5])\z' -or $PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio') {
        throw 'Use the installed StationDesk client on a station.'
    }
    Assert-StudioGamePath $PSScriptRoot -Folder
    if ($Player -or $Local) {
        Add-Type -AssemblyName System.Windows.Forms
        if (![Environment]::UserInteractive -or [Windows.Forms.SystemInformation]::TerminalServerSession -or $env:SSH_CONNECTION -or $env:SSH_CLIENT) {
            throw 'Open the client at the local station.'
        }
    }
    if ($Player) {
        if ($admin -or $id.Name -ine "$pc\User") {throw 'Use the standard User desktop.'}
    } elseif (!$admin) {throw 'Administrator approval is required for the shared event preset.'}
    if (Get-Process -Name cs2,VALORANT,VALORANT-Win64-Shipping,FortniteClient-Win64-Shipping -ErrorAction SilentlyContinue) {
        throw 'Close all three games before maintenance.'
    }
}

function Install-StudioPreset {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Source,
          [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$ManifestHash,[switch]$Remote)
    $ErrorActionPreference='Stop'
    Assert-StudioGameActor -Local:(!$Remote)
    $paths=Get-StudioGameLayout
    # Keep the verified factory preset intact for the executable's startup check.
    $bundle=if ($Remote -or $paths.Bundle -ieq "$PSScriptRoot\Preset") {"$($paths.Backup)\CurrentPreset"} else {$paths.Bundle}
    Assert-StudioGamePath $bundle -Folder -MissingOK
    Assert-StudioGamePath $paths.Backup -Folder -MissingOK
    Assert-StudioGamePath $Source -Folder
    $pack=Get-StudioPreset $Source
    if ($pack.ManifestHash -ine $ManifestHash) {throw 'The recorded manifest hash does not match the selected package.'}
    $prior=[IO.Directory]::Exists($bundle)
    if ($prior) {
        foreach ($file in [IO.Directory]::EnumerateFileSystemEntries($bundle)) {
            Assert-StudioGamePath $file
            if ([IO.Path]::GetFileName($file) -notin 'manifest.json','event.cfg','graphics.txt') {throw 'Review unexpected files in the installed preset folder.'}
        }
        $existing=Get-StudioPreset $bundle
        if ($existing.ManifestHash -ceq $pack.ManifestHash) {
            return [pscustomobject]@{Ok=$true;Detail='This preset is already installed.';Games=if (!$Remote){Get-StudioGames}}
        }
    }
    # Copy the bytes already verified. External package paths are never used as target names.
    $tag=[guid]::NewGuid().ToString('N')
    if (![IO.Directory]::Exists($paths.Backup)) {$null=New-Item -ItemType Directory -Path $paths.Backup}
    $stage="$($paths.Backup)\Pending-$tag"
    $archive="$($paths.Backup)\Previous-$tag"
    $null=New-Item -ItemType Directory -Path $stage
    Write-StudioGameBytes "$stage\event.cfg" $pack.Cfg
    if ($pack.Video) {Write-StudioGameBytes "$stage\graphics.txt" $pack.VideoBytes}
    Write-StudioGameBytes "$stage\manifest.json" $pack.ManifestBytes
    if ((Get-StudioPreset $stage).ManifestHash -ine $ManifestHash) {throw 'Staged preset failed verification.'}
    if ($prior) {[IO.Directory]::Move($bundle,$archive)}
    try {
        [IO.Directory]::Move($stage,$bundle)
        if ((Get-StudioPreset $bundle).ManifestHash -ine $ManifestHash) {throw 'Installed preset failed verification.'}
    } catch {
        if (![IO.Directory]::Exists($stage) -and [IO.Directory]::Exists($bundle)) {[IO.Directory]::Move($bundle,$stage)}
        if ($prior -and ![IO.Directory]::Exists($bundle)) {[IO.Directory]::Move($archive,$bundle)}
        throw
    }
    [pscustomobject]@{Ok=$true;Detail='Preset verified and installed. Choose Apply to update the game configuration.';Games=if (!$Remote){Get-StudioGames}}
}

function Get-StudioVideoTarget($Layout) {
    $steam=Get-Process -Name steam -ErrorAction SilentlyContinue | Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId)
    if (!$steam) {throw 'Open Steam and sign in first.'}
    $registry='HKCU:\Software\Valve\Steam\ActiveProcess'
    $steamPid=Get-ItemPropertyValue -LiteralPath $registry -Name pid -ErrorAction Stop
    if ($steamPid -notin @($steam.Id)) {throw 'Check the active Steam session.'}
    $active=[long](Get-ItemPropertyValue -LiteralPath $registry -Name ActiveUser -ErrorAction Stop) -band 4294967295L
    if (!$active) {throw 'Steam has no active player.'}
    $file="$($Layout.Steam)\userdata\$active\730\local\cfg\cs2_video.txt"
    [pscustomobject]@{Path=$file;SteamPid=$steamPid;State=([IO.Path]::Combine([IO.Path]::GetDirectoryName($file),'StationDesk-Video'))}
}

function Get-StudioVideoPatch([byte[]]$Original,$Approved) {
    $quality=!$Approved.Contains('defaultres')
    $current=Get-StudioVideoFields $Original -PartialDisplay:$quality
    $mode=@('defaultres','defaultresheight','refreshrate_numerator','refreshrate_denominator','fullscreen','nowindowborder','aspectratiomode')
    $match=$false
    if (!$quality) {
        $gpu=@(Get-CimInstance Win32_VideoController -ErrorAction Stop | Where-Object {$_.CurrentHorizontalResolution -and $_.CurrentVerticalResolution})
        $hz=[double]$Approved.refreshrate_numerator/[double]$Approved.refreshrate_denominator
        $match=($gpu.Count -eq 1 -and $gpu[0].CurrentHorizontalResolution -eq [int]$Approved.defaultres -and
            $gpu[0].CurrentVerticalResolution -eq [int]$Approved.defaultresheight -and [math]::Abs($gpu[0].CurrentRefreshRate-$hz) -le 1)
    }
    $text=[Text.UTF8Encoding]::new($false,$true).GetString($Original)
    $changed=0
    $found=0
    foreach ($key in $Approved.Keys) {
        if (!$current.Contains($key)) {continue}
        $found++
        if ($current[$key] -ceq $Approved[$key]) {continue}
        if ($key -in $mode -and !$match) {continue}
        if ($key -eq 'r_low_latency' -and ($gpu.Count -ne 1 -or $gpu[0].Name -notmatch 'NVIDIA')) {continue}
        $pattern='(?m)^(\uFEFF?[ \t]*"setting\.'+[regex]::Escape($key)+'"[ \t]+")-?\d{1,8}("[ \t]*\r?)$'
        $patched=[regex]::Replace($text,$pattern,('$'+'{1}'+$Approved[$key]+'$'+'{2}'))
        if ($patched -ceq $text) {throw 'Cannot safely edit this video format.'}
        $text=$patched
        $changed++
    }
    if ($quality -and $found -lt $Approved.Count) {
        # Only extend a single, complete Valve video block. Keep all original lines and mode values.
        if ($text -cnotmatch '(?is)\A\uFEFF?\s*"(?:video.cfg|VideoConfig|cs2_video.txt)"\s*\{[^{}]*\r?\n[ \t]*\}\s*\z' -or
            !$current.Contains('defaultres') -or !$current.Contains('defaultresheight')){
            if (!$found){throw 'No matching video settings in this profile.'}
            throw 'Cannot safely add missing quality fields. Check the original video configuration.'
        }
        $nl=if ($text.Contains("`r`n")){"`r`n"}else{"`n"}
        $extra=foreach($key in $Approved.Keys){
            if ($current.Contains($key)){continue}
            if ($text -match ('"setting\.'+[regex]::Escape($key)+'"')){throw 'Unexpected quality value. Check the original video configuration.'}
            $changed++;$found++
            '    "setting.'+$key+'" "'+$Approved[$key]+'"'
        }
        $offset=$text.LastIndexOf("`n",$text.LastIndexOf('}'))+1
        $text=$text.Insert($offset,($extra -join $nl)+$nl)
    }
    if (!$found) {throw 'No matching video settings in this profile.'}
    $bytes=[Text.Encoding]::UTF8.GetBytes($text)
    if ($bytes.Length -gt 65536){throw 'Video file would exceed the supported profile size.'}
    if ($quality){
        $result=Get-StudioVideoFields $bytes -PartialDisplay
        foreach ($k in $Approved.Keys){if ($result[$k] -cne $Approved[$k]){throw 'Incomplete video merge. Original file preserved.'}}
        foreach ($k in $current.Keys){if (!$Approved.Contains($k) -and $result[$k] -cne $current[$k]){throw 'Video mode changed during merge.'}}
    }
    [pscustomobject]@{Bytes=$bytes;MatchedMode=$match;Changed=$changed;Found=$found;QualityOnly=$quality}
}

function Set-StudioGameFile([string]$Path,[string]$State,[byte[]]$Bytes,[switch]$Restore,[string]$ExpectedHash,[switch]$ExpectedMissing) {
    $ErrorActionPreference='Stop'
    Assert-StudioGamePath $Path -MissingOK
    Assert-StudioGamePath $State -Folder -MissingOK
    $saved="$State\original.json"
    $exists=[IO.File]::Exists($Path)
    if ($ExpectedMissing -and ($exists -or [IO.File]::Exists("$Path.bak"))){
        throw 'CS2 or Steam created a profile. Refresh before retrying.'
    }
    $previous=''
    if ($exists) {
        $old=Read-StudioGameBytes $Path
        $previous=Get-StudioGameHash $old
    }
    if ($ExpectedHash -and $previous -cne $ExpectedHash) {throw 'The game changed its settings. Close it and retry.'}
    if (![IO.File]::Exists($saved)) {
        if ($Restore) {throw 'No original settings are available.'}
        if (![IO.Directory]::Exists($State)) {$null=New-Item -ItemType Directory -Path $State}
        $first=[ordered]@{Hash=$previous;Content=''}
        if ($ExpectedMissing){$first.CreatedHash=Get-StudioGameHash $Bytes}
        if ($exists) {$first.Content=[Convert]::ToBase64String($old)}
        Write-StudioGameBytes $saved ([Text.Encoding]::ASCII.GetBytes(($first|ConvertTo-Json -Compress)))
    }
    $first=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $saved 131072))|ConvertFrom-Json
    if ($first.Hash -isnot [string] -or $first.Content -isnot [string]) {throw 'Invalid original settings.'}
    if ($first.Hash) {
        $original=[Convert]::FromBase64String($first.Content)
        if (!$original.Length -or $original.Length -gt 65536 -or (Get-StudioGameHash $original) -cne $first.Hash) {throw 'Backup verification failed.'}
    } elseif ($first.Content) {throw 'Invalid backup marker.'}
    if ($Restore) {
        if (!$first.Hash -and [IO.Path]::GetFileName($Path) -ieq 'cs2_video.txt' -and
            (!$first.PSObject.Properties['CreatedHash'] -or !$exists -or $previous -cne $first.CreatedHash)){
            throw 'The first video file has changed. Kept the current settings for local review.'
        }
        if ($previous -ceq $first.Hash) {return 'Original settings already in place.'}
        if ($first.Hash) {$Bytes=$original}
        else {$Bytes=$null}
    }
    if ($exists -and $Bytes -and $previous -ceq (Get-StudioGameHash $Bytes)) {return 'Settings already match.'}
    # Keep one copy of any differing pre-reset content in addition to the immutable original.
    if ($exists -and $previous -cne $first.Hash) {
        Write-StudioGameBytes "$State\before-reset.bin" $old -Replace:([IO.File]::Exists("$State\before-reset.bin"))
    }
    if ($exists -and (Get-StudioGameHash (Read-StudioGameBytes $Path)) -cne $previous) {throw 'Settings changed during maintenance.'}
    if ($Bytes) {Write-StudioGameBytes $Path $Bytes -Replace:$exists}
    elseif ($Restore -and $exists -and !$first.Hash) {
        # The preset did not previously exist. Keep the saved copy and remove only this exact leaf.
        Assert-StudioGamePath $Path
        [IO.File]::Delete($Path)
        if ([IO.File]::Exists($Path)) {throw 'The event preset is still present.'}
    } else {throw 'Missing game settings.'}
    if ($Restore) {return 'Original settings restored.'}
    return 'Preset applied and verified.'
}

function Initialize-StudioImagePreset {
    # Build time only. Seed a fresh image staging tree, never replace pre-existing game files.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Bundle,
          [Parameter(Mandatory)][string]$CfgFolder,
          [Parameter(Mandatory)][string]$BackupFolder)
    $ErrorActionPreference='Stop'
    Assert-StudioGamePath $CfgFolder -Folder
    Assert-StudioGamePath $BackupFolder -Folder -MissingOK
    if ($CfgFolder -ieq [IO.Path]::GetDirectoryName((Get-StudioGameLayout).Cfg) -or
        $BackupFolder -ieq (Get-StudioGameLayout).Backup) {throw 'Use a separate image staging folder.'}
    $pack=Get-StudioPreset $Bundle
    $cfg="$CfgFolder\event.cfg"
    $auto="$CfgFolder\autoexec.cfg"
    foreach ($path in $cfg,$auto) {
        Assert-StudioGamePath $path -MissingOK
        if ([IO.File]::Exists($path)) {throw 'Existing game preset found. Review the clean image source.'}
    }
    if ([IO.Directory]::Exists($BackupFolder) -and @([IO.Directory]::EnumerateFileSystemEntries($BackupFolder)).Count) {
        throw 'Do not import existing game backups into an image.'
    }
    . "$PSScriptRoot\Preferences.ps1"
    $startup=Get-DefaultBytes4
    $null=Set-StudioGameFile $cfg $BackupFolder $pack.Cfg
    Write-StudioGameBytes $auto $startup
    [pscustomobject]@{ManifestHash=$pack.ManifestHash;EventHash=$pack.Hash;AutoexecHash=(Get-StudioGameHash $startup)}
}

function Get-StudioValveState([uint32]$Version) {
    # This public endpoint only receives AppID 730 and the installed client version.
    $ProgressPreference='SilentlyContinue'
    $url='https://api.steampowered.com/ISteamApps/UpToDateCheck/v1/?appid=730&version='+$Version
    $answer=(Invoke-RestMethod -Uri $url -Method Get -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 5 -ErrorAction Stop).response
    if ($answer.success -isnot [bool] -or !$answer.success -or $answer.up_to_date -isnot [bool]) {throw 'No trustworthy Steam version response.'}
    return $answer.up_to_date
}

function Get-StudioUpdateRow([string]$Name,[string]$Status,[string]$Detail) {
    [pscustomobject]@{Name=$Name;Status=$Status;Detail=$Detail}
}

function Get-StudioSteamUpdate($Layout,[switch]$Online) {
    $game=$Layout.Game
    if (![IO.File]::Exists("$game\bin\win64\cs2.exe")) {return Get-StudioUpdateRow CS2 MISSING 'No default installation. Install CS2 in Steam.'}
    $acf="$($Layout.Steam)\steamapps\appmanifest_730.acf"
    if (![IO.File]::Exists($acf)) {return Get-StudioUpdateRow CS2 REVIEW 'Files staged. Use Steam Library to discover the installation and verify it.'}
    $meta=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes $acf 1048576))
    $fields=@{}
    foreach ($line in ($meta -split '\r?\n')) {
        if ($line -match '^\s*"(appid|StateFlags|buildid|TargetBuildID|BytesToDownload|BytesDownloaded|BytesToStage|BytesStaged|AutoUpdateBehavior)"\s+"([0-9]{1,18})"\s*$') {
            $fields[$Matches[1]]=[long]$Matches[2]
        }
    }
    if ($fields['appid'] -ne 730 -or !$fields['buildid']) {throw 'CS2 registration is incomplete.'}
    $comment="Build $($fields['buildid'])."
    if ($fields['AutoUpdateBehavior'] -eq 1) {$comment+=' Review the automatic updates setting.'}
    if ($fields['BytesToDownload'] -gt 0 -and $fields['BytesToDownload'] -gt $fields['BytesDownloaded']) {
        $percent=[math]::Floor(100.0*$fields['BytesDownloaded']/$fields['BytesToDownload'])
        return Get-StudioUpdateRow CS2 PENDING "$comment Download $percent% recorded ($($fields['BytesDownloaded']) of $($fields['BytesToDownload']) bytes). Check Steam Downloads."
    }
    if ($fields['BytesToStage'] -gt 0 -and $fields['BytesToStage'] -gt $fields['BytesStaged']){
        $percent=[math]::Floor(100.0*$fields['BytesStaged']/$fields['BytesToStage'])
        return Get-StudioUpdateRow CS2 PENDING "$comment Staging $percent% recorded. Check Steam Downloads."
    }
    if ($fields['StateFlags'] -ne 4 -or ($fields['TargetBuildID'] -and $fields['TargetBuildID'] -ne $fields['buildid'])) {
        return Get-StudioUpdateRow CS2 REVIEW "$comment Steam has work pending. Review Downloads."
    }
    if (!$Online) {return Get-StudioUpdateRow CS2 INSTALLED "$comment Use Check updates to compare with Valve."}
    $data=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes "$game\csgo\steam.inf"))
    if ($data -notmatch '(?im)^appID=730\s*$' -or $data -notmatch '(?im)^ClientVersion=([0-9]{1,10})\s*$') {
        return Get-StudioUpdateRow CS2 REVIEW "$comment Confirm version in Steam."
    }
    try {
        $current=Get-StudioValveState ([uint32]$Matches[1])
        if ($current) {return Get-StudioUpdateRow CS2 CURRENT "$comment Valve reports this client version is current."}
        return Get-StudioUpdateRow CS2 PENDING "$comment Valve reports a version mismatch. Check Steam Downloads."
    } catch {return Get-StudioUpdateRow CS2 REVIEW "$comment Valve check unavailable. Confirm in Steam Downloads."}
}

function Get-LauncherText4([string]$Path,[int]$Limit=2097152){
    return [Text.UTF8Encoding]::new($false,$true).GetString((Read-StudioGameBytes $Path $Limit)).TrimStart([char]0xfeff)
}
function Read-EpicInstall4($Layout){
    # Newer per-user launchers append a record on each state change. Parse the
    # last Fortnite record only. Do not copy launch arguments, tags or IDs.
    $item=$Layout.PSObject.Properties['EpicJournal']
    if (!$item -or ![IO.File]::Exists($item.Value)){return}
    $latest=$null
    $time=[datetime]::MinValue
    $lines=(Get-LauncherText4 $item.Value 8388608) -split '\r?\n'
    if ($lines.Count -gt 8192){throw 'Epic catalog too large.'}
    foreach($line in $lines){
        if (![string]::IsNullOrWhiteSpace($line)){
            if ($line.Length -gt 262144 -or !$line.TrimStart().StartsWith('{')){throw 'Unexpected launcher record.'}
            $entry=ConvertFrom-Json -InputObject $line -ErrorAction Stop
            $properties=$entry.PSObject.Properties
            if (!$properties['artifactId'] -or $entry.artifactId -cne 'Fortnite'){continue}
            if (!$properties['platform'] -or $entry.platform -cne 'Windows'){continue}
            if (!$properties['writtenAt']){throw 'Missing launcher time.'}
            $written=[datetime]::Parse([string]$entry.writtenAt,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
            if ($written -lt $time -or $written.ToUniversalTime() -gt [datetime]::UtcNow.AddMinutes(5)){throw 'Invalid launcher time.'}
            $time=$written
            $latest=$entry
        }
    }
    if (!$latest){return Get-StudioUpdateRow Fortnite REVIEW 'Needs local action. Verify file discovery in Epic Library.'}
    $p=$latest.PSObject.Properties
    if (!$p['dir'] -or $latest.dir -isnot [string] -or !$p['complete'] -or $latest.complete -isnot [bool] -or
        !$Layout.Fortnite.StartsWith($latest.dir.Replace('/','\').TrimEnd('\')+'\FortniteGame\',[StringComparison]::OrdinalIgnoreCase)){
        return Get-StudioUpdateRow Fortnite REVIEW 'Needs local action. Confirm the installed folder in Epic Library.'
    }
    if (!$latest.complete -or ($p['pendingVersion'] -and $latest.pendingVersion)){
        $release=if ($p['pendingVersion'] -and $latest.pendingVersion -is [string] -and $latest.pendingVersion -cmatch '^\+\+Fortnite\+Release-([0-9.]+)-CL-([0-9]{1,14})-Windows\z'){"$($Matches[1]) build $($Matches[2]) "}else{''}
        return Get-StudioUpdateRow Fortnite PENDING "Epic recorded a pending $($release)install. Needs local action. Review Epic Downloads."
    }
    if (!$p['version'] -or $latest.version -isnot [string] -or !$latest.version){throw 'Missing Epic version.'}
    $release=if ($latest.version -cmatch '^\+\+Fortnite\+Release-([0-9.]{1,15})-CL-([0-9]{1,14})-Windows\z'){" $($Matches[1]) build $($Matches[2])"}else{''}
    return Get-StudioUpdateRow Fortnite INSTALLED "Epic$release registered. Needs local action. Confirm patches in Downloads and verify in Library."
}
function Read-RiotInstall4($Layout,[string]$Version){
    $item=$Layout.PSObject.Properties['RiotProduct']
    if (!$item -or ![IO.File]::Exists($item.Value)){
        return Get-StudioUpdateRow Valorant REVIEW "$Version Needs local action. Locate VALORANT in Riot Client and check Vanguard."
    }
    # Accept only known scalar lines. This is a read-only observation, never
    # an instruction to edit or execute the launcher's configuration.
    $lines=(Get-LauncherText4 $item.Value 65536) -split '\r?\n'
    $path=@($lines|Where-Object {$_ -cmatch '^product_install_full_path:'})
    if ($path.Count -ne 1 -or $path[0] -cnotmatch '^product_install_full_path:\s*"([^"]+)"\s*\z' -or
        !$Layout.Valorant.StartsWith($Matches[1].Replace('/','\').TrimEnd('\')+'\ShooterGame\',[StringComparison]::OrdinalIgnoreCase)){
        return Get-StudioUpdateRow Valorant REVIEW "$Version Needs local action. Confirm the game location in Riot Client."
    }
    if (@($lines -cmatch '^should_repair:\s*true\s*$').Count){
        return Get-StudioUpdateRow Valorant REVIEW "$Version Needs local action. Riot reports a repair request."
    }
    # A missing PE version is common. Keep only the public manifest ID,
    # never its URL, region, account or other launcher metadata.
    $ok=Join-Path ([IO.Path]::GetDirectoryName($item.Value)) 'valorant.live.ok'
    if ([IO.File]::Exists($ok)){
        try {
            $first=((Get-LauncherText4 $ok 2048) -split '\r?\n',2)[0]
            if ($first -cmatch '^https://valorant\.secure\.dyn\.riotcdn\.net/channels/public/releases/([0-9A-Fa-f]{16})\.manifest\z'){
                $Version="Release $($Matches[1].ToUpperInvariant())."
            }
        } catch { <# No usable release receipt. Keep the executable observation. #> }
    }
    $policy=if (@($lines -cmatch '^(auto_patching_enabled_by_player:\s*false|patching_policy:\s*"manual")\s*$').Count){'Manual updates.'}
        elseif (@($lines -cmatch '^auto_patching_enabled_by_player:\s*true\s*$').Count -eq 1){'Auto-update requested.'}else{'Check update settings.'}
    return Get-StudioUpdateRow Valorant INSTALLED "$Version Riot location registered. $policy Needs local action. Check the patch and Vanguard in Riot Client."
}
function Get-StudioNativeUpdate($Layout,[string]$Name) {
    $isEpic=$Name -eq 'Fortnite'
    $launcher=if ($isEpic) {'Epic Games Launcher'} else {'Riot Client'}
    $exe=$Layout.$Name
    if (![IO.File]::Exists($exe)) {return Get-StudioUpdateRow $Name MISSING "Install or locate the game in $launcher."}
    Assert-StudioGamePath $exe
    $ver=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
    $version=if ($ver.FileVersion -match '^[0-9][0-9., -]{0,40}\z') {"Version $($ver.FileVersion)."} else {'Files present.'}
    if ($isEpic) {
        $entry=Read-EpicInstall4 $Layout
        if ($entry){return $entry}
        if (![IO.File]::Exists($Layout.EpicCatalog)) {return Get-StudioUpdateRow $Name REVIEW "$version Epic catalog missing. Needs local action. Verify detection in Epic Library."}
        $catalog=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes $Layout.EpicCatalog 2097152))|ConvertFrom-Json
        $entries=@($catalog.InstallationList | Where-Object {$_.AppName -eq 'Fortnite'})
        if ($entries.Count -ne 1 -or !$entries[0].InstallLocation -or
            !$exe.StartsWith(([string]$entries[0].InstallLocation).TrimEnd('\')+'\FortniteGame\',[StringComparison]::OrdinalIgnoreCase)) {
            return Get-StudioUpdateRow $Name REVIEW "$version Confirm the installed folder in Epic Library."
        }
        if ($entries[0].AppVersion -match '^[a-zA-Z0-9.+_-]{1,70}\z') {$version="Epic $($entries[0].AppVersion)."}
        $process='EpicGamesLauncher'
        $settings='Library > Fortnite > Manage > Auto Update.'
    } else {
        return Read-RiotInstall4 $Layout $version
    }
    $state=if (Get-Process -Name $process -ErrorAction SilentlyContinue) {'Open.'} else {'Closed.'}
    return Get-StudioUpdateRow $Name INSTALLED "$version $launcher $state Needs local action. Verify patches locally. $settings"
}

function Get-StudioGames([switch]$Online) {
    $ErrorActionPreference='Stop'
    $paths=Get-StudioGameLayout
    $preset='Not supplied'
    $backup='None'
    $video='Not supplied'
    $detail='No event.cfg selected. Player profiles are untouched.'
    if ([IO.File]::Exists("$($paths.Backup)\original.json")) {$backup='Available'}
    if ([IO.File]::Exists("$($paths.Bundle)\manifest.json")) {
        try {
            $pack=Get-StudioPreset $paths.Bundle
            $preset='Ready'
            if ($pack.Video) {
                $video=if ($pack.Video.Contains('defaultres')) {'Local only'} else {'Quality only / active player'}
                if (!$pack.Video.Contains('defaultres') -and (Get-Command Get-VideoReview4 -CommandType Function -ErrorAction SilentlyContinue)){
                    try {$video=Get-VideoReview4 $paths $pack}catch{$video='Check the active profile locally'}
                }
            }
            if ([IO.File]::Exists($paths.Cfg)) {
                if ((Get-StudioGameHash (Read-StudioGameBytes $paths.Cfg)) -ceq $pack.Hash) {$preset='Applied'}
                else {$preset='Different'}
            }
            $detail=if ($preset -eq 'Applied') {'Confirm the startup preset in CS2. Use exec event to reload it.'} else {'Apply installs event.cfg. Restore reinstates the original.'}
        } catch {$preset='Review';$detail='Check the preset, paths and recorded checksums.'}
    }
    $updates=@(
        try {Get-StudioSteamUpdate $paths -Online:$Online}
        catch {Get-StudioUpdateRow CS2 REVIEW 'Check registration, files and updates in Steam.'}
        foreach ($name in 'Fortnite','Valorant') {
            try {Get-StudioNativeUpdate $paths $name}
            catch {Get-StudioUpdateRow $name REVIEW 'Check game files and updates locally in the official launcher.'}
        }
        # Local and SSH station readers both load Sensors.ps1. The packaging tool is standalone.
        if (Get-Command Get-StudioSteamSeat -CommandType Function -ErrorAction SilentlyContinue) {
            try {(Get-StudioSteamSeat (Get-StudioAppMap)).Check}
            catch {Get-StudioUpdateRow 'Steam seat' REVIEW 'Could not check the active Steam account.'}
        }
    )
    $updates[2].Name='VALORANT'
    [pscustomobject]@{Preset=$preset;Backup=$backup;Video=$video;Detail=$detail;Updates=$updates}
}

function Invoke-StudioGames {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('Inspect','Apply','Restore','ApplyVideo','RestoreVideo','CheckUpdates',
        'UpdateCS2','UpdateFortnite','UpdateValorant','PrepareUpdates')][string]$Action,
        [switch]$Automatic,[string]$ExpectedProfile='',[string]$ExpectedMap='')
    $ErrorActionPreference='Stop'
    $paths=Get-StudioGameLayout
    $ok=$true
    $request=''
    $requests=@()
    $uri=''
    $message=''
    $videoLock=$null
    $videoHeld=$false
    try {
        if ($Action -in 'Apply','Restore') {
            Assert-StudioGameActor
            if ($Action -eq 'Apply') {
                $pack=Get-StudioPreset $paths.Bundle
                $message=Set-StudioGameFile $paths.Cfg $paths.Backup $pack.Cfg
                $message+=' Confirm startup in CS2 or use exec event to reload.'
            } else {
                if ([IO.File]::Exists("$PSScriptRoot\Preferences.ps1")) {
                    . "$PSScriptRoot\Preferences.ps1"
                    if ((Get-Default4) -eq 'StationDesk'){throw 'Remove the station default before restoring the original.'}
                }
                $message=Set-StudioGameFile $paths.Cfg $paths.Backup -Restore
            }
        } elseif ($Action -in 'ApplyVideo','RestoreVideo') {
            # Serialize the idle check, the startup watcher and explicit launch or restore.
            $videoLock=[Threading.Mutex]::new($false,'Local\StationDesk-VideoDefault')
            try {$videoHeld=$videoLock.WaitOne(5000)}catch [Threading.AbandonedMutexException]{$videoHeld=$true}
            if (!$videoHeld){throw 'Another CS2 video check is running. Please retry.'}
            Assert-StudioGameActor -Player
            $deployed=$PSScriptRoot -ieq 'C:\Program Files\StationDesk\Studio'
            if ($deployed){$live=Assert-PlayerAccount4 $ExpectedMap;$ExpectedMap="$($live.Version).$($live.Hash)"}
            $target=Get-StudioVideoTarget $paths
            if ($ExpectedProfile -and $ExpectedProfile -cne $target.Path){throw 'Active profile changed. Retry locally.'}
            $applied="$($target.State)\applied.sha256"
            $marker="$($target.State)\manual.txt"
            if ($Action -eq 'ApplyVideo') {
                $pack=Get-StudioPreset $paths.Bundle
                if (!$pack.Video) {throw 'No approved video settings.'}
                $fresh=![IO.File]::Exists($target.Path)
                $expected=''
                if ($fresh){
                    if ((Get-MissingVideoStatus4 $target.Path $target.State) -ne 'New profile / video pending'){
                        throw 'Video settings were previously managed or restored. Review the missing file locally.'
                    }
                    if ($deployed){Assert-StudioGamePath "$($paths.Game)\bin\win64\cs2.exe"}
                    $bytes=Get-FirstVideoBytes4 $pack.Video
                    $patch=[pscustomobject]@{QualityOnly=$true;Found=$pack.Video.Count;Bytes=$bytes;Changed=$pack.Video.Count}
                }else{
                    $original=Read-StudioGameBytes $target.Path
                    $expected=Get-StudioGameHash $original
                    $patch=Get-StudioVideoPatch $original $pack.Video
                }
                if ($Automatic -or $fresh) {
                    if (!$patch.QualityOnly -or [IO.File]::Exists($marker) -or (Get-Default4) -ne 'StationDesk' -or
                        (Get-StudioGameHash (Read-StudioGameBytes $paths.Cfg)) -cne $pack.Hash){throw 'Automatic video is disabled or the default changed.'}
                    if ([IO.File]::Exists($applied) -and $patch.Changed -and
                        [Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $applied 64)) -ceq $pack.ManifestHash){
                        throw 'Video settings changed after application. Review Steam Cloud or local settings and use Apply video to confirm.'
                    }
                }
                if ($fresh){
                    Assert-VideoIdentity4 $paths $target
                    Initialize-VideoFolder4 $paths $target.Path
                    if ((Get-MissingVideoStatus4 $target.Path $target.State) -ne 'New profile / video pending'){
                        throw 'Steam video state changed. Check the station.'
                    }
                }
                Assert-StudioGameActor -Player
                if ($deployed){$null=Assert-PlayerAccount4 $ExpectedMap}
                Assert-VideoIdentity4 $paths $target
                $message=Set-StudioGameFile $target.Path $target.State $patch.Bytes -ExpectedHash $expected -ExpectedMissing:$fresh
                if ([IO.File]::Exists($marker)){Assert-StudioGamePath $marker;[IO.File]::Delete($marker)}
                if (![IO.File]::Exists($applied) -or [Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $applied 64)) -cne $pack.ManifestHash){
                    Write-StudioGameBytes $applied ([Text.Encoding]::ASCII.GetBytes($pack.ManifestHash)) -Replace:([IO.File]::Exists($applied))
                }
                if ($fresh){$message='New CS2 video profile prepared. Verified 13 quality fields at the desktop size.'}
                elseif ($patch.QualityOnly) {$message+=" Matched $($patch.Found) of $($pack.Video.Count) quality fields. Preserved display and device settings."}
                elseif (!$patch.MatchedMode) {$message+=' Preserved station display mode due to a hardware mismatch.'}
            } else {
                if ($deployed){Assert-StudioGameActor -Player;$null=Assert-PlayerAccount4 $ExpectedMap}
                Assert-VideoIdentity4 $paths $target
                $message=Set-StudioGameFile $target.Path $target.State -Restore
                Write-StudioGameBytes $marker ([Text.Encoding]::ASCII.GetBytes('Manual')) -Replace:([IO.File]::Exists($marker))
            }
        } elseif ($Action -eq 'CheckUpdates') {
            $message='Checked local installations. Steam versions use Valve when available. Confirm Epic and Riot patches in their clients.'
        } elseif ($Action -eq 'PrepareUpdates') {
            Assert-StudioGameActor -Player
            $clients=@(
                @{Name='Steam';Process='steam';Path="$($paths.Game)\bin\win64\cs2.exe"}
                @{Name='Epic';Process='EpicGamesLauncher';Path=$paths.Fortnite}
                @{Name='Riot';Process='RiotClientServices';Path=$paths.Valorant}
            )
            $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
            $installed=0
            foreach ($client in $clients) {
                if (![IO.File]::Exists($client.Path)) {continue}
                Assert-StudioGamePath $client.Path
                $installed++
                if (!(Get-Process -Name $client.Process -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session)) {
                    $requests+=$client.Name
                }
            }
            if (!$installed) {throw 'No installed game files found in the default folders.'}
            $message="$installed installations found. Keep the official launchers open. Check sign-in, auto-update settings and pending downloads locally."
        } elseif ($Action -eq 'UpdateCS2') {
            Assert-StudioGameActor -Player:(!$env:SSH_CONNECTION)
            $request='Steam'
            $uri='steam://open/downloads'
            $message='Open Steam Downloads and resume pending updates. Check CS2 Properties > Updates > High Priority.'
        } elseif ($Action -in 'UpdateFortnite','UpdateValorant') {
            Assert-StudioGameActor -Player
            if ($Action -eq 'UpdateFortnite') {
                $request='Epic'
                $message='Keep Epic open. In Library > Fortnite > Manage, enable Auto Update. Confirm progress in Downloads.'
            } else {
                $request='Riot'
                $message='Keep Riot Client open. In Profile > Settings > VALORANT, enable automatic updates. Confirm the patch locally.'
            }
        }
    } catch {
        $ok=$false
        $request=''
        $requests=@()
        $uri=''
        # Do not expose player account paths, metadata or provider errors to the remote operator.
        if ($_.Exception -is [Management.Automation.RuntimeException] -and $_.Exception.Message -match '^[a-zA-Z0-9., -]{1,140}\z') {
            $message=$_.Exception.Message
        } else {$message='Game maintenance failed. Check local installation, session, permissions and the approved preset.'}
    } finally {
        if ($videoLock){
            if ($videoHeld){$videoLock.ReleaseMutex()}
            $videoLock.Dispose()
        }
    }
    $games=Get-StudioGames -Online:($Action -eq 'CheckUpdates')
    if (!$message) {$message=$games.Detail}
    [pscustomobject]@{Ok=$ok;Detail=$message;Request=$request;Requests=$requests;Uri=$uri;Games=$games}
}
