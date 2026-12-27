# Opt-in local station preferences. Use only a signed launcher in the standard player's profile.
. "$PSScriptRoot\SteamStartup.ps1"
. "$PSScriptRoot\VideoProfile.ps1"
. "$PSScriptRoot\Join.ps1"
function Get-StartupPath4 {
    $dir=[Environment]::GetFolderPath('Startup')
    if (!$dir.StartsWith('C:\Users\User\AppData\Roaming\',[StringComparison]::OrdinalIgnoreCase)){throw 'Use the local User startup folder.'}
    Assert-StudioGamePath $dir -Folder
    return "$dir\StationDesk Steam.lnk"
}
function Get-SteamStartup4 {
    $path=Get-StartupPath4
    $startup=[IO.Path]::ChangeExtension($path,'cmd')
    if ([IO.File]::Exists($startup)){
        if ((Get-StudioGameHash (Read-StudioGameBytes $startup 2048)) -cne (Get-StudioGameHash (Get-StartupCommandBytes4))){return 'Review'}
        if ([IO.File]::Exists($path)){return 'Review'}
        if (Test-SteamRun4){return 'Steam setting / image skipped'}
        return 'Image startup'
    }
    if (![IO.File]::Exists($path)) {
        if (Test-SteamRun4){return 'Steam setting'}
        return 'Off'
    }
    Assert-StudioGamePath $path
    $link=(New-Object -ComObject WScript.Shell).CreateShortcut($path)
    if ($link.TargetPath -notin 'C:\Program Files (x86)\Steam\steam.exe','C:\Program Files\Steam\steam.exe' -or
        $link.Arguments -or $link.Description -cne 'StationDesk Steam startup'){return 'Review'}
    return 'Shortcut added'
}
function Get-AutoExec4 {
    $dir=[IO.Path]::GetDirectoryName((Get-StudioGameLayout).Cfg)
    return "$dir\autoexec.cfg"
}
function Get-DefaultBytes4 {
    return ,([Text.Encoding]::ASCII.GetBytes('// StationDesk tournament preset'+[Environment]::NewLine+'exec event.cfg'+[Environment]::NewLine))
}
function Get-Default4 {
    $path=Get-AutoExec4
    if (![IO.File]::Exists($path)){return 'Off'}
    if ((Get-StudioGameHash (Read-StudioGameBytes $path)) -ceq (Get-StudioGameHash (Get-DefaultBytes4))){return 'StationDesk'}
    return 'Custom file'
}
function Set-Default4([bool]$Enable) {
    $layout=Get-StudioGameLayout
    $path=Get-AutoExec4
    $state=Get-Default4
    if ($state -eq 'Custom file'){throw 'Custom autoexec.cfg found. Review locally. No changes made.'}
    if($Enable) {
        $preset=Get-StudioPreset $layout.Bundle
        if ((Get-StudioGameHash (Read-StudioGameBytes $layout.Cfg)) -cne $preset.Hash){throw 'Apply the approved event.cfg first.'}
        if ($state -eq 'Off'){Write-StudioGameBytes $path (Get-DefaultBytes4)}
        if ((Get-Default4) -ne 'StationDesk'){throw 'Could not verify the new default.'}
        return 'Event preset will be requested at CS2 startup. Verify in the game.'
    }
    if ($state -eq 'StationDesk'){
        Assert-StudioGamePath $path
        if ((Get-Default4) -ne 'StationDesk'){throw 'The startup configuration changed.'}
        [IO.File]::Delete($path)
    }
    return 'Automatic preset disabled. Settings already used by the game may persist.'
}
function Start-PlayerCs4([string]$Endpoint='',[string]$Stamp='') {
    Assert-StudioGameActor -Player
    $account=Assert-PlayerAccount4 $Stamp
    $opts=Get-SeatGamesClient Steam
    $opts.ArgumentList='-applaunch 730'
    if ($Endpoint) {
        $server=$null
        if ($Endpoint -cnotmatch '^((?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.)[0-9.]+):([1-9][0-9]{0,4})\z' -or
            [int]$Matches[2] -gt 65535 -or ![Net.IPAddress]::TryParse($Matches[1],[ref]$server) -or $server.ToString() -cne $Matches[1]){
            throw 'Invalid server address.'
        }
    }
    $video='Check video after first launch.'
    $profile=$null
    $layout=Get-StudioGameLayout
    if ((Get-Default4) -eq 'StationDesk'){
        $preset=Get-StudioPreset $layout.Bundle
        if ((Get-StudioGameHash (Read-StudioGameBytes $layout.Cfg)) -cne $preset.Hash){throw 'Preset differs from the approved version. Ask an administrator to reset it.'}
        if ($preset.Video -and !$preset.Video.Contains('defaultres')){
            $profile=Get-StudioVideoTarget $layout
            if (![IO.File]::Exists("$($profile.State)\manual.txt")){
                $r=Invoke-StudioGames ApplyVideo -Automatic -ExpectedProfile $profile.Path -ExpectedMap "$($account.Version).$($account.Hash)"
                if (!$r.Ok){throw $r.Detail}
                $video=$r.Detail
            }
        }
    }
    Assert-StudioGameActor -Player
    $null=Assert-PlayerAccount4 "$($account.Version).$($account.Hash)"
    if ($profile){Assert-VideoIdentity4 $layout $profile}
    if ($Endpoint){return Start-PlayerJoin4 $opts $layout $Endpoint "$($account.Version).$($account.Hash)"}
    Start-Process @opts -ErrorAction Stop
    return "CS2 requested through Steam. $video"
}
function Invoke-Preference4([string]$Mode) {
    $ErrorActionPreference='Stop'
    if ($Mode -in 'EnableDefault','DisableDefault'){
        Assert-StudioGameActor -Local
        return Set-Default4 ($Mode -eq 'EnableDefault')
    }
    Assert-StudioGameActor -Player
    . "$PSScriptRoot\..\SeatGames\Games.ps1"
    if($Mode -eq 'StartCs'){
        $null=Assert-SeatGamesUser
        return Start-PlayerCs4
    }
    $path=Get-StartupPath4
    $state=Get-SteamStartup4
    if ($state -eq 'Review'){throw 'Unexpected shortcut. Review startup apps locally.'}
    if ($Mode -eq 'SteamOff'){
        if ($state -eq 'Steam setting'){throw 'Turn off startup in Steam settings.'}
        if ($state -in 'Image startup','Steam setting / image skipped'){
            [IO.File]::Delete([IO.Path]::ChangeExtension($path,'cmd'))
            if (Test-SteamRun4){return 'Removed image startup. Turn off startup in Steam settings as well.'}
            return 'StationDesk startup removed.'
        }
        if ($state -eq 'Shortcut added'){[IO.File]::Delete($path)}
        return 'StationDesk Steam startup shortcut removed.'
    }
    if ($Mode -ne 'SteamOn'){throw 'Unsupported preference.'}
    if ($state -ne 'Off'){return 'Startup is already configured. Confirm Windows allows it in Startup Apps.'}
    $null=Get-SeatGamesClient Steam
    Write-StudioGameBytes ([IO.Path]::ChangeExtension($path,'cmd')) (Get-StartupCommandBytes4)
    if((Get-SteamStartup4) -ne 'Image startup'){throw 'Startup verification failed.'}
    return 'Steam startup configured for User. Check sign-in after the next full startup.'
}
