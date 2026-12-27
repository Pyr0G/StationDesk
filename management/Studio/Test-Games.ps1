#Requires -Version 5.1
# Fixtures only. Never contacts a service, launches a client or writes a game library.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Games.ps1"
function Assert-GameCase([bool]$Pass,[string]$Case) {
    if (!$Pass) {throw "Game case failed for $Case"}
    $script:checks++
}
function Assert-GameReject([scriptblock]$Block,[string]$Pattern) {
    try {& $Block | Out-Null} catch {
        if ($_.Exception.Message -like $Pattern) {$script:checks++;return}
        throw
    }
    throw "Expected rejection matching $Pattern"
}
function Write-GameFixture([string]$Path,[string]$Text) {
    if (!$Path.StartsWith($script:root+'\',[StringComparison]::OrdinalIgnoreCase)) {throw 'Bad fixture target.'}
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllText($Path,$Text)
}
function Get-StudioGameLayout {
    [pscustomobject]@{
        Steam="$script:root\Steam";Game="$script:root\CS2"
        Bundle="$script:root\Preset";Backup="$script:root\GameState";Cfg="$script:root\CS2\csgo\cfg\event.cfg"
        Fortnite="$script:root\Epic\FortniteGame\Fortnite.exe";EpicCatalog="$script:root\catalog"
        EpicJournal="$script:root\epic.jsonl";RiotProduct="$script:root\riot.yaml"
        Valorant="$script:root\Riot\ShooterGame\VALORANT.exe"
    }
}
function Get-StudioVideoTarget($Layout) {
    [pscustomobject]@{Path="$script:root\video.txt";State="$script:root\video-backup"}
}
function Get-CimInstance($ClassName,$ErrorAction) {
    if ($ClassName -ne 'Win32_VideoController') {throw 'Unexpected hardware query.'}
    [pscustomobject]@{Name=$script:gpuName;CurrentHorizontalResolution=1920;CurrentVerticalResolution=$script:height;CurrentRefreshRate=165}
}
function Get-Process($Name,$ErrorAction) {
    if ($Name -in $script:running) {[pscustomobject]@{SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId}}
}
function Invoke-RestMethod($Uri,$Method,[switch]$UseBasicParsing,$MaximumRedirection,$TimeoutSec,$ErrorAction) {
    $script:queries++
    if ($Uri -cne 'https://api.steampowered.com/ISteamApps/UpToDateCheck/v1/?appid=730&version=1245' -or
        $Method -ne 'Get' -or $MaximumRedirection -ne 0 -or $TimeoutSec -gt 6) {throw 'Unexpected web request.'}
    [pscustomobject]@{response=[pscustomobject]@{success=$true;up_to_date=$script:current}}
}
$checks=0
$queries=0
$running=@()
$current=$true
$gpuName='Intel test'
$height=1080
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name='games4-'+[guid]::NewGuid().ToString('N')
$root=[IO.Path]::Combine($temp,$name)
$null=New-Item -ItemType Directory -Path $root
try {
    $f=Get-StudioGameLayout
    $source="$root\source"
    $noFiles=Get-StudioGames
    Assert-GameCase ($noFiles.Preset -eq 'Not supplied' -and @($noFiles.Updates|Where-Object Status -eq 'MISSING').Count -eq 3) 'clean seat'
    Assert-GameCase (!(Invoke-StudioGames Apply).Ok) 'reject unmanaged host'
    foreach ($bad in 'exec secrets','bind x "noclip"','bind "F4" "say !r; quit"','bind "F5" "ent_fire other kill"','say hello','sensitivity 2; connect localhost','cl_radar_scale 1; quit','bind SPACE "+jump;-attack"','bind e "BUY vest;exec x"','rcon_password password') {
        Assert-GameReject {Assert-StudioPresetText ([Text.Encoding]::ASCII.GetBytes($bad))} '*Unapproved command*'
    }
    $event=@'
cl_radar_scale 0.35
viewmodel_fov 68
bind "MOUSE5" "toggle cl_radar_scale 0.35 1"
bind ins "BUY ak47;BUY m4a1_silencer";
bind mwheeldown +jump
snd_menumusic_volume 0
'@
    $video=@'
"video.cfg"
{
    "setting.defaultres" "1920"
    "setting.defaultresheight" "1440"
    "setting.refreshrate_numerator" "165003"
    "setting.refreshrate_denominator" "1000"
    "setting.r_low_latency" "2"
    "setting.msaa_samples" "8"
    "DeviceID" "9999"
}
'@
    $clean=@'
// Headers removed by the builder
cl_prefer_lefthanded "0"
cl_buymenu_t_nextround_high "5000"
cl_grenadecrosshairdelay_decoy "2"
m_yaw "0.022"
snd_music_settings_mode "0"
bind "MWHEELDOWN" "invnext"
bind "MWHEELUP" "invprev"
bind "CAPSLOCK" "noclip"
bind "F3" "bot_place"
bind "F4" "say !r"
bind "F5" "ent_fire smokegrenade_projectile kill"
bind "F6" "sv_rethrow_last_grenade"
'@
    $fragment='"setting.msaa_samples" "8"'
    $prep="$root\reviewed"
    Write-GameFixture "$prep\Player\event.cfg" $clean
    Write-GameFixture "$prep\Optional-matches\practice.cfg" 'sv_cheats 1'
    foreach ($bad in '"setting.defaultres" "1920"','"setting.r_low_latency" "1"','"DeviceID" "9999"','"setting.msaa_samples" "4"') {
        Write-GameFixture "$prep\Graphics\quality-only.txt" "$fragment`r`n$bad"
        Assert-GameReject {New-StudioPreset $prep "$root\badpack"} '*setting*'
    }
    Write-GameFixture "$prep\Graphics\quality-only.txt" $fragment
    $built=New-StudioPreset $prep "$root\fresh"
    $profile=Get-StudioPreset $built.Folder
    $cfgText=[Text.Encoding]::UTF8.GetString($profile.Cfg)
    Assert-GameCase ($profile.Video.Count -eq 1 -and $profile.Video.msaa_samples -eq 8 -and $cfgText -match 'MWHEELUP' -and
        $cfgText -notmatch 'Headers|sv_cheats' -and @([IO.Directory]::EnumerateFiles($built.Folder)).Count -eq 3) 'complete clean event and isolated graphics fragment'
    $local=$video.Replace('"8"','"2"').Replace('"165003"','"0"')
    $patch=Get-StudioVideoPatch ([Text.Encoding]::UTF8.GetBytes($local)) $profile.Video
    Assert-GameCase ($patch.QualityOnly -and $patch.Found -eq 1 -and $patch.Changed -eq 1 -and
        [Text.Encoding]::UTF8.GetString($patch.Bytes) -ceq $video.Replace('"165003"','"0"')) 'keep device and refresh, including a default refresh of zero'
    Assert-GameReject {Get-StudioVideoPatch ([Text.Encoding]::UTF8.GetBytes('"setting.shaderquality" "1"')) $profile.Video} '*No matching*'
    $fullQuality=[ordered]@{mat_vsync='0';shaderquality='0';r_texturefilteringquality='0';msaa_samples='8';r_csgo_cmaa_enable='0'
        videocfg_shadow_quality='2';videocfg_dynamic_shadows='1';videocfg_texture_detail='0';videocfg_particle_detail='0';videocfg_ao_detail='0'
        videocfg_hdr_detail='-1';videocfg_fsr_detail='0';videocfg_parallax_detail='1'}
    $expanded=Get-StudioVideoPatch ([Text.Encoding]::UTF8.GetBytes($local)) $fullQuality
    $resultText=[Text.Encoding]::UTF8.GetString($expanded.Bytes)
    Assert-GameCase ($expanded.Found -eq 13 -and $resultText.Contains('"DeviceID" "9999"') -and $resultText.Contains('"setting.r_low_latency" "2"') -and
        $resultText.Contains('"setting.refreshrate_numerator" "0"') -and $resultText.Contains('"setting.defaultres" "1920"')) 'merged all thirteen fields without changing the display'
    Assert-GameCase ((Get-StudioVideoPatch $expanded.Bytes $fullQuality).Changed -eq 0) 'quality merge is idempotent'
    Assert-GameReject {Get-StudioVideoPatch ([Text.Encoding]::UTF8.GetBytes($local.Replace('}',''))) $fullQuality} '*Cannot safely add*'
    Assert-GameReject {Get-StudioVideoPatch ([Text.Encoding]::UTF8.GetBytes($local.Replace('}',('"setting.mat_vsync" "bad"'+[Environment]::NewLine+'}')))) $fullQuality} '*Unexpected quality*'
    $stage="$root\image\cfg"
    $state="$root\image\GameState"
    $null=[IO.Directory]::CreateDirectory($stage)
    $init=Initialize-StudioImagePreset $built.Folder $stage $state
    Assert-GameCase ($init.ManifestHash -ceq $built.ManifestHash -and (Get-StudioGameHash (Read-StudioGameBytes "$stage\event.cfg")) -ceq $profile.Hash -and
        [IO.File]::ReadAllText("$stage\autoexec.cfg") -ceq "// StationDesk tournament preset`r`nexec event.cfg`r`n" -and
        [IO.File]::ReadAllText("$state\original.json") -ceq '{"Hash":"","Content":""}') 'exact startup and empty baseline for a new image'
    Assert-GameReject {Initialize-StudioImagePreset $built.Folder $stage $state} '*Existing game preset*'
    Write-GameFixture "$root\prior\autoexec.cfg" 'custom'
    Assert-GameReject {Initialize-StudioImagePreset $built.Folder "$root\prior" "$root\unused"} '*Existing game preset*'
    Assert-GameCase (![IO.File]::Exists("$root\prior\event.cfg") -and [IO.File]::ReadAllText("$root\prior\autoexec.cfg") -ceq 'custom') 'preflight custom startup before seeding'
    Write-GameFixture "$source\event.cfg" $event
    Write-GameFixture "$source\cs2_video.txt" $video
    Write-GameFixture "$source\other.txt" 'not game data'
    $pack=New-StudioPreset -Source $source -Destination $f.Bundle
    Assert-GameCase ($pack.Video -and $pack.ManifestHash -match '^[A-F0-9]{64}$') 'package hash'
    Assert-GameCase (@(Get-ChildItem -LiteralPath $f.Bundle).Count -eq 3 -and [IO.File]::ReadAllText("$root\Preset\graphics.txt") -notmatch 'DeviceID') 'minimal package'
    Assert-GameReject {New-StudioPreset $source $f.Bundle} '*new preset folder*'
    Write-GameFixture "$root\Preset\event.cfg" 'sensitivity 3'
    Assert-GameCase ((Get-StudioGames).Preset -eq 'Review') 'tampered manifest content'
    $script:remote=$false
    function Assert-StudioGameActor([switch]$Player,[switch]$Local) {
        if (($Player -or $Local) -and $script:remote) {throw 'Local only.'}
    }
    Assert-GameCase (!(Invoke-StudioGames Apply).Ok) 'reject checksum mismatch'
    Write-GameFixture "$root\Preset\event.cfg" $event
    $incoming="$root\incoming"
    [IO.Directory]::Move($f.Bundle,$incoming)
    Assert-GameReject {Install-StudioPreset $incoming ('0'*64)} '*manifest hash*'
    Assert-GameCase (![IO.Directory]::Exists($f.Bundle)) 'failed pin did not install'
    Write-GameFixture "$incoming\extra.txt" 'not copied'
    $install=Install-StudioPreset $incoming $pack.ManifestHash
    Assert-GameCase ($install.Ok -and $install.Games.Preset -eq 'Ready' -and ![IO.File]::Exists("$root\Preset\extra.txt")) 'install approved package'
    Assert-GameCase ((Install-StudioPreset $incoming $pack.ManifestHash).Detail -match 'already') 'idempotent install'
    Write-GameFixture "$root\brief\event.cfg" 'sensitivity 2'
    $brief=New-StudioPreset -Source "$root\brief" -Destination "$root\plain"
    Assert-GameCase (!(Install-StudioPreset $brief.Folder $brief.ManifestHash).Games.Video.Equals('Local only')) 'preset replacement'
    Assert-GameCase ((Install-StudioPreset $incoming $pack.ManifestHash).Games.Video -eq 'Local only') 'video package reinstated'
    Assert-GameCase (!(Invoke-StudioGames PrepareUpdates).Ok) 'no games to patch'
    Write-GameFixture $f.Cfg 'sensitivity 1'
    $out=Invoke-StudioGames Apply
    Assert-GameCase ($out.Ok -and $out.Games.Preset -eq 'Applied' -and [IO.File]::ReadAllText($f.Cfg) -ceq $event) "apply $($out.Detail)"
    Write-GameFixture $f.Cfg 'sensitivity 2'
    Assert-GameCase ((Invoke-StudioGames Apply).Ok -and [IO.File]::ReadAllText("$root\GameState\before-reset.bin") -ceq 'sensitivity 2') 'backup and reset'
    Assert-GameCase ((Invoke-StudioGames Restore).Ok -and [IO.File]::ReadAllText($f.Cfg) -ceq 'sensitivity 1') 'rollback'
    Assert-GameCase ((Invoke-StudioGames Restore).Ok) 'repeat rollback'
    Set-StudioGameFile "$root\missing.cfg" "$root\emptystate" ([Text.Encoding]::ASCII.GetBytes($event)) | Out-Null
    Set-StudioGameFile "$root\missing.cfg" "$root\emptystate" -Restore | Out-Null
    Assert-GameCase (![IO.File]::Exists("$root\missing.cfg")) 'no prior file'
    $before=$video.Replace('1440','1080').Replace('9999','1111').Replace('"2"','"0"').Replace('"8"','"4"')
    Write-GameFixture "$root\video.txt" $before
    $apply=Invoke-StudioGames ApplyVideo
    $after=[IO.File]::ReadAllText("$root\video.txt")
    Assert-GameCase ($apply.Ok -and $after -ceq $before.Replace('"4"','"8"')) "keep incompatible video mode $($apply.Detail)"
    $script:gpuName='NVIDIA Test'
    $script:height=1440
    Assert-GameCase ((Invoke-StudioGames ApplyVideo).Ok -and [IO.File]::ReadAllText("$root\video.txt") -ceq $video.Replace('9999','1111')) 'matched display'
    Assert-GameCase ((Invoke-StudioGames RestoreVideo).Ok -and [IO.File]::ReadAllText("$root\video.txt") -ceq $before) 'restore user video'
    Write-GameFixture "$root\CS2\bin\win64\cs2.exe" 'dummy'
    Write-GameFixture "$root\CS2\csgo\steam.inf" "appID=730$([Environment]::NewLine)ClientVersion=1245"
    $acf="$root\Steam\steamapps\appmanifest_730.acf"
    $acfText=@'
"appid" "730"
"StateFlags" "4"
"BuildID" "761"
'@
    Write-GameFixture $acf $acfText
    $null=Get-StudioGames
    Assert-GameCase ($script:queries -eq 0) 'no background connections'
    Assert-GameCase ((Invoke-StudioGames CheckUpdates).Games.Updates[0].Status -eq 'CURRENT') 'public Steam version'
    $script:current=$false
    Assert-GameCase ((Invoke-StudioGames CheckUpdates).Games.Updates[0].Status -eq 'PENDING') 'upgrade'
    $script:current='false'
    Assert-GameCase ((Invoke-StudioGames CheckUpdates).Games.Updates[0].Status -eq 'REVIEW') 'untrusted response'
    Write-GameFixture $acf ($acfText+[Environment]::NewLine+'"BytesToDownload" "100"'+[Environment]::NewLine+'"BytesDownloaded" "27"')
    Assert-GameCase ((Get-StudioGames).Updates[0].Detail -match '27%') 'download progress'
    Write-GameFixture $acf ($acfText+[Environment]::NewLine+'"BytesToStage" "1000"'+[Environment]::NewLine+'"BytesStaged" "327"')
    Assert-GameCase ((Get-StudioGames).Updates[0].Detail -match 'Staging 32%') 'stage progress'
    Write-GameFixture $f.Fortnite 'dummy'
    Write-GameFixture $f.Valorant 'dummy'
    $epicLeaf='FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
    Write-GameFixture "$root\alternate\$epicLeaf" 'dummy'
    Assert-GameCase ((Get-StudioFortniteExecutable "$root\primary" "$root\alternate") -ceq "$root\alternate\$epicLeaf") 'Epic machine folder fallback'
    Write-GameFixture "$root\primary\$epicLeaf" 'dummy'
    Assert-GameCase ((Get-StudioFortniteExecutable "$root\primary" "$root\alternate") -ceq "$root\primary\$epicLeaf") 'Epic User folder preferred'
    Assert-GameCase ((Get-StudioGames).Updates[1].Status -eq 'REVIEW' -and (Get-StudioGames).Updates[1].Detail -match 'catalog missing') 'staged Fortnite missing catalog'
    Write-GameFixture $f.EpicCatalog (@{InstallationList=@(@{AppName='Fortnite';InstallLocation="$root\other"})} | ConvertTo-Json -Depth 4)
    Assert-GameCase ((Get-StudioGames).Updates[1].Status -eq 'REVIEW') 'Epic catalog location mismatch'
    $entry=@{AppName='Fortnite';AppVersion='v1.0';InstallLocation="$root\Epic"}
    Write-GameFixture $f.EpicCatalog (@{InstallationList=@($entry)} | ConvertTo-Json -Depth 4)
    Assert-GameCase ((Get-StudioGames).Updates[2].Status -eq 'REVIEW') 'staged VALORANT requires discovery'
    $riot='product_install_full_path: "'+"$root\Riot".Replace('\','/')+'"'
    Write-GameFixture $f.RiotProduct ($riot+[Environment]::NewLine+'patching_policy: "manual"')
    $games=Get-StudioGames
    Assert-GameCase ($games.Updates[2].Detail -like '*Manual updates*') 'Riot shows manual policy'
    Assert-GameCase ($games.Updates[1].Status -eq 'INSTALLED' -and $games.Updates[2].Status -eq 'INSTALLED') 'local vendor registrations'
    $receipt=Join-Path ([IO.Path]::GetDirectoryName($f.RiotProduct)) 'valorant.live.ok'
    Write-GameFixture $receipt ("https://valorant.secure.dyn.riotcdn.net/channels/public/releases/0123456789abcdef.manifest`r`nfixture")
    $releaseInfo=(Get-StudioGames).Updates[2].Detail
    Assert-GameCase ($releaseInfo.StartsWith('Release 0123456789ABCDEF.') -and $releaseInfo -notmatch 'https|fixture') 'public Riot release observed without source metadata'
    Write-GameFixture $receipt 'https://other.invalid/channels/public/releases/0123456789ABCDEF.manifest'
    Assert-GameCase ((Get-StudioGames).Updates[2].Detail -notmatch '0123456789|other.invalid') 'ignore other Riot URL'
    Write-GameFixture $f.RiotProduct ($riot+[Environment]::NewLine+'should_repair: true')
    Assert-GameCase ((Get-StudioGames).Updates[2].Detail -like '*repair request*') 'Riot reports repair'
    Write-GameFixture $f.RiotProduct ($riot.Replace('Riot','Elsewhere'))
    Assert-GameCase ((Get-StudioGames).Updates[2].Status -eq 'REVIEW') 'Riot changed folder'
    $release='++Fortnite+Release-44.10-CL-61568780-Windows'
    $ep=@{dir="$root\Epic";platform='Windows';artifactId='Fortnite';complete=$false;writtenAt='2025-01-02T03:04:05Z';pendingVersion=$release;launchCommand='sensitive'}
    $journal=ConvertTo-Json -InputObject $ep -Compress
    Write-GameFixture $f.EpicJournal $journal
    Assert-GameCase ((Get-StudioGames).Updates[1].Status -eq 'PENDING') 'current Epic install journal overrides legacy catalog'
    $ep.complete=$true;$ep.Remove('pendingVersion');$ep.version=$release;$ep.writtenAt='2025-01-02T03:05:05Z'
    $last=ConvertTo-Json -InputObject $ep -Compress
    Write-GameFixture $f.EpicJournal ($journal+[Environment]::NewLine+$last)
    $info=(Get-StudioGames).Updates[1]
    Assert-GameCase ($info.Status -eq 'INSTALLED' -and $info.Detail -like '*build 61568780*' -and $info.Detail -notlike '*sensitive*') 'latest Epic journal row shows public release'
    Write-GameFixture $f.EpicJournal ($last+[Environment]::NewLine+$journal)
    Assert-GameCase ((Get-StudioGames).Updates[1].Status -eq 'REVIEW') 'out of order journal'
    Write-GameFixture $f.EpicJournal ($last+[Environment]::NewLine+'{"artifactId":')
    Assert-GameCase ((Get-StudioGames).Updates[1].Status -eq 'REVIEW') 'interrupted Epic write'
    $ep.dir="$root\not-Fortnite"
    Write-GameFixture $f.EpicJournal (ConvertTo-Json -InputObject $ep -Compress)
    Assert-GameCase ((Get-StudioGames).Updates[1].Status -eq 'REVIEW') 'Epic changed folder'
    Assert-GameCase (((Invoke-StudioGames PrepareUpdates).Requests -join ',') -ceq 'Steam,Epic,Riot') 'prepare all launchers'
    $script:running=@('steam','RiotClientServices')
    Assert-GameCase (((Invoke-StudioGames PrepareUpdates).Requests -join ',') -ceq 'Epic') 'skip running launchers'
    $script:running=@('steam','RiotClientServices','EpicGamesLauncher')
    $ready=Invoke-StudioGames PrepareUpdates
    Assert-GameCase ($ready.Ok -and $ready.Requests.Count -eq 0) 'already running'
    foreach ($action in 'UpdateFortnite','UpdateValorant','UpdateCS2') {
        $result=Invoke-StudioGames $action
        $expected=@{UpdateFortnite='Epic';UpdateValorant='Riot';UpdateCS2='Steam'}
        Assert-GameCase ($result.Ok -and $result.Request -ceq $expected[$action] -and
            (($action -eq 'UpdateCS2' -and $result.Uri -eq 'steam://open/downloads') -or !$result.Uri)) 'launcher-only dispatch'
    }
    # Exercise the actual per-profile state and opt-out logic after a second sign-in.
    $null=Install-StudioPreset $built.Folder $built.ManifestHash
    $null=Invoke-StudioGames Apply
    function Get-Default4 {return 'StationDesk'}
    $script:active='One'
    $script:switchAfterRead=$false
    function Get-StudioVideoTarget($Layout) {
        $p="$script:root\$script:active"
        if ($script:switchAfterRead){$script:active='Two'}
        [pscustomobject]@{Path="$p\cs2_video.txt";State="$p\StationDesk-Video"}
    }
    foreach ($user in 'One','Two'){Write-GameFixture "$root\$user\cs2_video.txt" $local}
    $one="$root\One\cs2_video.txt";$two="$root\Two\cs2_video.txt"
    $script:switchAfterRead=$true
    Assert-GameCase (!(Invoke-StudioGames ApplyVideo -Automatic -ExpectedProfile $one).Ok -and
        [IO.File]::ReadAllText($one) -ceq $local -and [IO.File]::ReadAllText($two) -ceq $local) 'switch while reading settings'
    $script:switchAfterRead=$false
    $script:active='One'
    Assert-GameCase ((Invoke-StudioGames ApplyVideo -Automatic -ExpectedProfile $one).Ok -and
        [IO.File]::ReadAllText($one) -cne $local -and [IO.File]::ReadAllText($two) -ceq $local) 'only the active profile changes'
    $matched=[IO.File]::ReadAllText($one)
    Write-GameFixture $one $local
    Assert-GameCase (!(Invoke-StudioGames ApplyVideo -Automatic).Ok -and [IO.File]::ReadAllText($one) -ceq $local) 'hold local or Steam Cloud edits'
    Assert-GameCase ((Invoke-StudioGames ApplyVideo).Ok -and [IO.File]::ReadAllText($one) -ceq $matched) 'operator reviews a cloud conflict'
    $script:active='Two'
    Assert-GameCase ((Invoke-StudioGames ApplyVideo -Automatic).Ok -and [IO.File]::ReadAllText($two) -ceq $matched) 'second profile receives its own backup'
    $script:active='One'
    Assert-GameCase ((Invoke-StudioGames RestoreVideo).Ok -and !(Invoke-StudioGames ApplyVideo -Automatic).Ok -and
        [IO.File]::ReadAllText($one) -ceq $local -and [IO.File]::ReadAllText($two) -ceq $matched) 'restoration opts one profile out of future automatic writes'
    $script:remote=$true
    Assert-GameReject {Install-StudioPreset $incoming $pack.ManifestHash} '*Local only*'
    foreach ($action in 'ApplyVideo','RestoreVideo','UpdateFortnite','UpdateValorant','PrepareUpdates') {
        $result=Invoke-StudioGames $action
        Assert-GameCase (!$result.Ok -and !$result.Request -and !$result.Requests.Count) "no remote $action"
    }
    function Get-StudioAppMap {@{}}
    function Get-StudioSteamSeat($Apps) {[pscustomobject]@{Check=(Get-StudioUpdateRow 'Steam seat' FAIL 'Different Steam account active.')}}
    Assert-GameCase ((Get-StudioGames).Updates[3].Status -eq 'FAIL') 'Steam seat result shared through game checks'
    "PASS $checks game cases. No launcher, network or live changes."
} finally {
    $item=Get-Item -LiteralPath $root -Force
    if ($item.FullName -cne [IO.Path]::Combine($temp,$name) -or $item.Name -cnotmatch '^games4-[0-9a-f]{32}\z' -or
        ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected fixture path. Cleanup skipped.'}
    Remove-Item -LiteralPath $item.FullName -Recurse -Force
}
