#Requires -Version 5.1
# Offline servicing of a disposable copy of the sealed reference, never a running PC.
. "$PSScriptRoot\Chrome18.ps1"

function Assert-Mount18([string]$Mount,[string]$Image,[switch]$ReadOnly) {
    $ErrorActionPreference='Stop'
    foreach ($path in $Mount,$Image) {
        if ($path -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($path) -ine $path) {throw 'Expected canonical local image paths.'}
        $part=$path
        while ($part) {
            if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected link above the image.'}
            $part=[IO.Path]::GetDirectoryName($part)
        }
    }
    $parent=[IO.Path]::GetDirectoryName($Image)
    if ($parent.Length -le 3 -or $Image -ine "$parent\Windows18.wim" -or $Mount -ine "$parent\mounted") {throw 'Use a private working folder with Windows18.wim and mounted.'}
    $list=@(Get-WindowsImage -Mounted | Where-Object {$_.Path.TrimEnd('\') -ieq $Mount})
    $mode=if ($ReadOnly) {'ReadOnly'} else {'ReadWrite'}
    if ($list.Count -ne 1 -or $list[0].ImagePath -ine $Image -or $list[0].ImageIndex -ne 1 -or
        $list[0].MountStatus -ne 'Ok' -or $list[0].MountMode -ne $mode) {
        throw "Unexpected DISM mount. Count $($list.Count), mode $($list[0].MountMode), status $($list[0].MountStatus)."
    }
}

function Assert-Directory18([string]$Mount,[string]$Relative) {
    $part=$Mount
    foreach ($leaf in $Relative.Split('\')) {
        if (!$leaf -or $leaf -in '.','..' -or $leaf.Contains(':')) {throw 'Invalid image directory.'}
        $part=Join-Path $part $leaf
        if (![IO.Directory]::Exists($part) -or ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Missing or redirected image folder $Relative."
        }
    }
}

function Test-Reference18([string]$Mount) {
    $ErrorActionPreference='Stop'
    foreach ($path in 'Windows\System32\config','Program Files\Station Maintenance','Users\User',
                      'ProgramData\Microsoft\Windows\Start Menu\Programs','Program Files (x86)\Steam','Riot Games\Riot Client') {
        Assert-Directory18 $Mount $path
    }
    $base="$Mount\Program Files\Station Maintenance"
    $entries=Get-Content -LiteralPath "$PSScriptRoot\..\13-PreCapture\Reference.sha256"
    if ($entries.Count -ne 8) {throw 'Unexpected reference manifest.'}
    foreach ($line in $entries) {
        if ($line -cnotmatch '^([a-zA-Z0-9.-]+) ([A-F0-9]{64})$') {throw 'Unexpected reference record.'}
        $name=$Matches[1];$hash=$Matches[2]
        if ((Get-FileHash -LiteralPath "$base\$name").Hash -cne $hash) {throw "Reference differs for $name"}
    }
    foreach ($path in 'Program Files (x86)\Steam\steam.exe','Riot Games\Riot Client\RiotClientServices.exe',
        'Users\User\AppData\Local\Epic Games\Launcher\EpicGamesLauncher.exe') {
        if (![IO.File]::Exists("$Mount\$path")) {throw "Missing launcher $path"}
    }
    foreach ($path in 'Program Files\Station Maintenance\ManagementState.json','Program Files\Station Maintenance\StationIdentity.json',
             'Program Files (x86)\Steam\config\loginusers.vdf','Windows\Setup\StationProvision.xml','ProgramData\ssh\administrators_authorized_keys') {
        if (Test-Path -LiteralPath "$Mount\$path") {throw "Unexpected staged account or enrollment marker $path"}
    }
    foreach ($user in 'User','Administrator','Default') {
        foreach ($marker in '.ssh','AppData\Local\StationDesk\Event','AppData\Local\Riot Games\Riot Client\Data\RiotClientPrivateSettings.yaml',
                             'AppData\Local\EpicGamesLauncher\Saved\Config\Windows\GameUserSettings.ini') {
            if (Test-Path -LiteralPath "$Mount\Users\$user\$marker") {throw "Review account marker $marker in $user."}
        }
    }
    $steam="$Mount\Program Files (x86)\Steam\userdata"
    if ((Test-Path -LiteralPath $steam) -and @(Get-ChildItem -LiteralPath $steam -Force -Directory | Where-Object Name -Match '^[1-9]\d+$').Count) {throw 'Steam player data found.'}
    if ((Test-Path -LiteralPath "$Mount\ProgramData\ssh") -and @(Get-ChildItem -LiteralPath "$Mount\ProgramData\ssh" -Force -Filter 'ssh_host_*').Count) {throw 'Host keys must be generated on each seat.'}
}

function Get-Payload18([string]$Kit,[string]$KitHash) {
    $ErrorActionPreference='Stop'
    $manifest="$Kit\SHA256SUMS.txt"
    if ($KitHash -notmatch '^[0-9a-f]{64}$' -or (Get-FileHash -LiteralPath $manifest).Hash -ine $KitHash) {throw 'Field manifest mismatch.'}
    $lines=Get-Content -LiteralPath $manifest
    $payload=[ordered]@{}
    foreach ($name in 'Field/Chrome.ps1','Field/Diagnostics.ps1','Field/Notifications.ps1','Field/PlayerTools.ps1',
            'Field/RemoteDesktop.ps1','Field/Player.cmd','Field/Station.cmd','Field/Station.ps1','Field/StationDesk.ps1',
            'Field/View.xaml','Station/12-Management.ps1','Station/Set-StationSshStartup.ps1') {
        $file=Join-Path $Kit $name
        $hash=(Get-FileHash -LiteralPath $file).Hash.ToLowerInvariant()
        if ($lines -cnotcontains "$hash  $name") {throw "Invalid Field kit file $name."}
        $payload["Program Files\StationDesk Field\"+$name.Replace('/','\')]=[IO.File]::ReadAllBytes($file)
    }
    $checker="$PSScriptRoot\..\16-DeploymentMedia\Test-StationBoot.ps1"
    if ((Get-FileHash -LiteralPath $checker).Hash -cne 'E4772D5326F972FF56356CFDFC161A6AD55949491CB61A19E39FE2831B82E68E') {throw 'Unexpected checker.'}
    $payload['Program Files\Station Maintenance\Test-StationBoot.ps1']=[IO.File]::ReadAllBytes($checker)
    foreach ($name in 'Games.ps1','Games.cmd') {
        $payload["Program Files\StationDesk Field\SeatGames\$name"]=[IO.File]::ReadAllBytes("$PSScriptRoot\SeatGames\$name")
    }
    $links=[ordered]@{'Station Setup'='Field\Station.cmd';'Player Checks'='Field\Player.cmd';'Game Sign-in'='SeatGames\Games.cmd'}
    foreach ($key in $links.Keys) {
        $lines=@('@echo off',('call "C:\Program Files\StationDesk Field\'+$links[$key]+'"'),'')
        $payload["ProgramData\Microsoft\Windows\Start Menu\Programs\StationDesk\$key.cmd"]=[Text.Encoding]::ASCII.GetBytes(($lines -join [Environment]::NewLine))
    }
    return $payload
}

# Only the game release starts Steam. The original verified Windows-only pilot
# shipped an earlier sign-in guide. Accept exactly that revision for migration.
$pilotGuideHash18='D2162C223D7030C3F92D575DD5A612630C99BBCFD9276C6033C861416E8A374B'
$guidePath18='Program Files\StationDesk Field\SeatGames\Games.ps1'
$steamStart18='Users\User\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\StationDesk Steam.cmd'

function Get-SteamStartBytes18 {
    $cmd='@echo off' + "`r`n" +
         '"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk Field\SeatGames\Games.ps1" -StartSteam' + "`r`n"
    return ,([Text.Encoding]::ASCII.GetBytes($cmd))
}

function Install-GameSession18([string]$Mount,[string]$Image,$Payload) {
    $ErrorActionPreference='Stop'
    Assert-Mount18 $Mount $Image
    Assert-Directory18 $Mount ([IO.Path]::GetDirectoryName($guidePath18))
    $guide="$Mount\$guidePath18"
    if (!(Test-WimLeaf18 $guide)) {throw 'Missing or redirected game guide.'}
    $old=(Get-FileHash -LiteralPath $guide).Hash
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$new=[BitConverter]::ToString($sha.ComputeHash([byte[]]$Payload[$guidePath18])).Replace('-','')}
    finally {$sha.Dispose()}
    if ($old -cne $new -and $old -cne $pilotGuideHash18) {throw 'Unrecognized game guide.'}
    Assert-Directory18 $Mount 'Users\User'
    $dir=$Mount
    foreach ($leaf in ([IO.Path]::GetDirectoryName($steamStart18)).Split('\')) {
        $dir=Join-Path $dir $leaf
        if (!(Test-Path -LiteralPath $dir)) {$null=New-Item -ItemType Directory -Path $dir}
        if (![IO.Directory]::Exists($dir) -or ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Invalid or redirected User startup folder.'
        }
    }
    $bytes=Get-SteamStartBytes18
    $file=[IO.File]::Open("$Mount\$steamStart18",'CreateNew','Write','None')
    try {$file.Write($bytes,0,$bytes.Length)} finally {$file.Dispose()}
    if ($old -cne $new) {[IO.File]::WriteAllBytes($guide,$Payload[$guidePath18])}
}

function Test-Payload18([string]$Mount,$Payload,[switch]$GameRelease,[switch]$AllowPilotGuide,[switch]$Studio) {
    $ErrorActionPreference='Stop'
    if ($GameRelease -and $AllowPilotGuide) {throw 'The game release requires the current guide.'}
    $expected=[ordered]@{}
    foreach ($name in $Payload.Keys) {
        if ($Studio -and $name -in (Get-LegacyMenu18)){
            if (Test-Path -LiteralPath "$Mount\$name"){throw 'Obsolete Field shortcut is still installed.'}
            continue
        }
        $expected[$name]=$Payload[$name]
    }
    if ($Studio -and !$GameRelease){throw 'Studio requires the game release.'}
    if ($Studio) {$expected[$steamStart18]=Get-StartupCommandBytes4}
    elseif ($GameRelease) {$expected[$steamStart18]=Get-SteamStartBytes18}
    elseif (Test-Path -LiteralPath "$Mount\$steamStart18") {throw 'Unexpected Steam startup in the Windows-only base.'}
    $sha=[Security.Cryptography.SHA256]::Create()
    try {
        foreach ($name in $expected.Keys) {
            Assert-Directory18 $Mount ([IO.Path]::GetDirectoryName($name))
            $hash=[BitConverter]::ToString($sha.ComputeHash([byte[]]$expected[$name])).Replace('-','')
            if (!(Test-WimLeaf18 "$Mount\$name")) {throw "Missing or redirected payload at $name."}
            $actual=(Get-FileHash -LiteralPath "$Mount\$name").Hash
            if ($AllowPilotGuide -and $name -eq $guidePath18 -and $actual -ceq $pilotGuideHash18) {continue}
            if ($actual -cne $hash) {throw "Installed payload differs at $name."}
        }
    } finally {$sha.Dispose()}
    $null=Test-ImageChrome18 -Mount $Mount
}

function Install-Base18 {
    [CmdletBinding()]
    param([string]$Mount,[string]$Image,[string]$Kit,[string]$KitHash,[switch]$ResetImagePlayerChrome)
    $ErrorActionPreference='Stop'
    Assert-Mount18 $Mount $Image
    if ((Get-FileHash -LiteralPath $Image).Hash -cne 'C6F41BFDA6DF5F0985D55CB29E8F9E062ED1634CEE9F6C9305D8383BFE6AFE3A') {throw 'Rebuild from the approved sealed Windows 14 reference copy.'}
    Test-Reference18 $Mount
    $payload=Get-Payload18 $Kit $KitHash
    foreach ($folder in 'Program Files\StationDesk Field','ProgramData\Microsoft\Windows\Start Menu\Programs\StationDesk') {
        if (Test-Path -LiteralPath "$Mount\$folder") {throw "Existing station setup folder $folder"}
    }
    foreach ($path in $payload.Keys) {
        if (Test-Path -LiteralPath "$Mount\$path") {throw "Refusing to overwrite $path"}
    }
    $profile='Users\User\AppData\Local\Google\Chrome\User Data'
    if (Test-Path -LiteralPath "$Mount\$profile") {
        if (!$ResetImagePlayerChrome) {throw 'The sealed test profile prevents Chrome first-run. Explicitly reset it on the offline copy.'}
        Assert-Directory18 $Mount $profile
        $target=[IO.Path]::GetFullPath("$Mount\$profile")
        if ($target -ine "$Mount\Users\User\AppData\Local\Google\Chrome\User Data") {throw 'Unexpected offline Chrome folder.'}
        # Only the sealed lab User profile on the disposable DISM mount. Never traverse a junction.
        $queue=[Collections.Generic.Queue[string]]::new()
        $queue.Enqueue($target)
        while ($queue.Count) {
            foreach ($child in [IO.Directory]::EnumerateDirectories($queue.Dequeue())) {
                if ([IO.File]::GetAttributes($child) -band [IO.FileAttributes]::ReparsePoint) {throw 'Redirected folder in the lab profile.'}
                $queue.Enqueue($child)
            }
        }
        Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
    }
    $null=Set-ImageChrome18 -Mount $Mount
    foreach ($name in $payload.Keys) {
        $dest="$Mount\$name"
        $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
        $stream=[IO.File]::Open($dest,'CreateNew','Write','None')
        try {$stream.Write($payload[$name],0,$payload[$name].Length)} finally {$stream.Dispose()}
    }
    Test-Payload18 $Mount $payload
    "PASS $($payload.Count) station files and Chrome initial preferences. Windows base only."
}
