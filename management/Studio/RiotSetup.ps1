#Requires -Version 5.1
# Explicit local provisioning only. Never called by startup, diagnostics or launch.
function Assert-RiotClosed4 {
    if (Get-Process -Name 'Riot*','VALORANT*','consent' -ErrorAction SilentlyContinue) {
        throw 'Exit Riot Client from the tray, close VALORANT and finish any approval prompts first.'
    }
}

function Assert-RiotReady4([switch]$Undo) {
    Assert-StudioGameActor -Player
    if (![Environment]::Is64BitProcess) {throw 'Use the 64-bit StationDesk Client.'}
    Assert-RiotClosed4
    . "$PSScriptRoot\..\SeatGames\Games.ps1"
    $null=Assert-SeatGamesUser
    $client=Get-SeatGamesClient Riot
    if ($client.FilePath -ine 'C:\Riot Games\Riot Client\RiotClientServices.exe' -or
        [Diagnostics.FileVersionInfo]::GetVersionInfo($client.FilePath).FileVersion -cne '144.0.4.5436') {
        throw 'This Riot Client build differs from the pilot. Review it before changing registration.'
    }
    # Undo still requires the known signed launcher and unchanged registration,
    # but a failed Vanguard restart must not prevent restoring the old values.
    if ($Undo) {return}
    $layout=Get-StudioGameLayout
    $install=Read-RiotInstall4 $layout ''
    if ($install.Status -cne 'INSTALLED' -or $install.Detail -cnotmatch '^Release [0-9A-F]{16}\.' -or
        !(Test-SeatGamesPath $layout.Valorant)) {
        throw 'Finish the official VALORANT installation and verify the game in Riot Client first.'
    }
    $driver=Get-CimInstance Win32_SystemDriver -Filter "Name='vgk'" -ErrorAction Stop
    if ($driver.State -ne 'Running' -or !(Get-Service -Name vgc -ErrorAction SilentlyContinue)) {
        throw 'Finish Vanguard setup through Riot and restart Windows before preparing this station.'
    }
}

function Test-RiotPromptHistory4([string]$Folder) {
    # Two distinct launcher starts, including the latest. Never return or store log contents.
    Assert-StudioGamePath $Folder -Folder
    $since=[DateTime]::UtcNow.AddDays(-7)
    $logs=@(Get-ChildItem -LiteralPath $Folder -File -ErrorAction Stop |
        Where-Object {$_.Extension -in '.log','.txt' -and $_.CreationTimeUtc -ge $since} |
        Sort-Object CreationTimeUtc -Descending | Select-Object -First 8)
    $last=$null
    foreach ($log in $logs) {
        $text=Get-LauncherText4 $log.FullName 524288
        if ($text.Contains('No XBGP registry key found, writing key.') -and
            $text -cmatch 'InstallRemotingServer: (Successfully elevated|Failed elevating) installer agent') {
            if ($null -ne $last -and $log.CreationTimeUtc -lt $last) {return $true}
            $last=$log.CreationTimeUtc
        } elseif ($null -eq $last) {return $false}
    }
    return $false
}

function Get-RiotStartup4($Run,[string]$Command) {
    if (!$Run) {throw 'The expected Windows startup key is unavailable.'}
    if ($Run.GetValueNames() -notcontains 'RiotClient') {return 0}
    if ($Run.GetValueKind('RiotClient') -ne [Microsoft.Win32.RegistryValueKind]::String -or
        $Run.GetValue('RiotClient') -cne $Command) {
        throw 'Unexpected Riot startup command. Review it locally.'
    }
    return 1
}

function Get-RiotState4($Key) {
    if (!$Key -or $Key.ValueCount -ne 4 -or $Key.SubKeyCount -ne 0 -or
        $Key.GetValueKind('Name') -ne 'String' -or $Key.GetValue('Name') -cne 'XBGP RIOT' -or
        $Key.GetValueKind('Version') -ne 'String' -or $Key.GetValue('Version') -cne '1.1.2212036' -or
        $Key.GetValueKind('ExtensionType') -ne 'DWord' -or $Key.GetValue('ExtensionType') -ne 0 -or
        $Key.GetValueKind('State') -ne 'DWord') {
        throw 'Missing or unfamiliar Riot Xbox extension. Review the official installation.'
    }
    $state=$Key.GetValue('State')
    if ($state -notin 1,3) {throw 'Unrecognized Riot Xbox extension state. Review it locally.'}
    return $state
}

function Assert-RiotRegistration4($Machine,$Player,$Paths) {
    $playerKey=$Player.OpenSubKey($Paths.Xbox)
    if ($playerKey) {
        $playerKey.Dispose()
        throw 'A player Xbox extension already exists. Review this station separately.'
    }
    $server=$Machine.OpenSubKey('SOFTWARE\Classes\CLSID\{05516190-a2c3-4596-9505-66d0e7913e44}\LocalServer32')
    try {
        if (!$server -or $server.GetValueKind('') -ne 'String' -or
            $server.GetValue('').Replace('/','\') -ine $Paths.Command) {
            throw 'The Xbox extension does not point to the verified Riot client.'
        }
    } finally {if ($server) {$server.Dispose()}}
    $systemRun=$Machine.OpenSubKey($Paths.Run)
    try {
        if (!$systemRun -or $systemRun.GetValueNames() -contains 'RiotClient') {
            throw 'Review machine-wide Riot startup before proceeding.'
        }
    } finally {if ($systemRun) {$systemRun.Dispose()}}
}

function Invoke-RiotRegistration4($Machine,$Player,[string]$Local,[string]$Seat,[switch]$Undo) {
    $ErrorActionPreference='Stop'
    $paths=@{
        Xbox='SOFTWARE\Microsoft\Xbox\GamingApp\Extensions\Data\XPFFB9H1STN0JF'
        Run='SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        Command='"C:\Riot Games\Riot Client\RiotClientServices.exe" --launch-background-mode'
    }
    # The receipt encodes only the two allowed previous settings. Never restore a command from a file.
    $record="$Local\StationDesk-RiotSetup-v1.txt"
    $prefix="RiotSetup-v1 $Seat "
    Assert-StudioGamePath $record -MissingOK
    Assert-RiotRegistration4 $Machine $Player $paths
    $key=$Machine.OpenSubKey($paths.Xbox)
    $run=$Player.OpenSubKey($paths.Run)
    try {
        $state=Get-RiotState4 $key
        $startup=Get-RiotStartup4 $run $paths.Command
        $saved=$null
        if ([IO.File]::Exists($record)) {
            $saved=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $record 128))
            if ($saved -cnotin ($prefix+'3 1'),($prefix+'3 0'),($prefix+'1 1')) {
                throw 'Invalid Riot undo record for this PC. Review it locally.'
            }
            if ($state -ne 1 -or $startup -ne 0) {
                throw 'Riot settings changed after preparation. Keep the undo record and review the station.'
            }
        }
        if ($Undo) {
            if (!$saved) {throw 'No Riot setup changes recorded on this PC.'}
            $targetState=[int]$saved.Substring($prefix.Length,1)
            $targetStartup=[int]$saved.Substring($prefix.Length+2,1)
        } else {
            if ($state -eq 1 -and $startup -eq 0) {
                return 'Riot already matches the pilot. Restart and check the first launch as User.'
            }
            if ($state -eq 3 -and !(Test-RiotPromptHistory4 "$Local\Riot Games\Riot Client\Logs\Launcher")) {
                throw 'No matching repeat prompt in recent launcher logs. Leave registration unchanged and test the normal Riot launch.'
            }
            $targetState=1
            $targetStartup=0
        }

        # Preflight existing keys with the player's own access. Do not create keys, change ACLs or elevate.
        if ($state -ne $targetState) {
            $key.Dispose()
            $key=$Machine.OpenSubKey($paths.Xbox,$true)
        }
        if ($startup -ne $targetStartup) {
            $run.Dispose()
            $run=$Player.OpenSubKey($paths.Run,$true)
        }
        Assert-RiotClosed4
        Assert-RiotRegistration4 $Machine $Player $paths
        if ((Get-RiotState4 $key) -ne $state -or (Get-RiotStartup4 $run $paths.Command) -ne $startup) {
            throw 'Riot settings changed during preparation. Retry after checking the PC.'
        }
        if (!$Undo) {
            $saved=$prefix+"$state $startup"
            Write-StudioGameBytes $record ([Text.Encoding]::ASCII.GetBytes($saved))
        }
        $changedState=$false
        $changedStartup=$false
        try {
            if ([Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $record 128)) -cne $saved) {
                throw 'Riot undo record changed.'
            }
            if ($state -ne $targetState) {
                $key.SetValue('State',$targetState,[Microsoft.Win32.RegistryValueKind]::DWord)
                $changedState=$true
            }
            if ($startup -ne $targetStartup) {
                if ((Get-RiotStartup4 $run $paths.Command) -ne $startup) {throw 'Riot startup changed.'}
                if ($targetStartup) {$run.SetValue('RiotClient',$paths.Command,[Microsoft.Win32.RegistryValueKind]::String)}
                else {$run.DeleteValue('RiotClient',$true)}
                $changedStartup=$true
            }
            if ((Get-RiotState4 $key) -ne $targetState -or (Get-RiotStartup4 $run $paths.Command) -ne $targetStartup) {
                throw 'Riot settings did not pass verification.'
            }
            if ($Undo) {
                Remove-RiotRecord4 $record $saved
                return 'Restored the original Riot settings. Test the next Windows sign-in.'
            }
            return 'Riot prepared. Restart Windows and open Riot Client through StationDesk to verify.'
        } catch {
            $failure=$_
            try {
                if ($changedStartup -and (Get-RiotStartup4 $run $paths.Command) -eq $targetStartup) {
                    if ($startup) {$run.SetValue('RiotClient',$paths.Command,[Microsoft.Win32.RegistryValueKind]::String)}
                    else {$run.DeleteValue('RiotClient',$true)}
                }
                if ($changedState -and (Get-RiotState4 $key) -eq $targetState) {
                    $key.SetValue('State',$state,[Microsoft.Win32.RegistryValueKind]::DWord)
                }
                if ((Get-RiotState4 $key) -ne $state -or (Get-RiotStartup4 $run $paths.Command) -ne $startup) {
                    throw 'Conflicting changes.'
                }
                if (!$Undo) {Remove-RiotRecord4 $record $saved}
            } catch {throw "Check Riot settings manually. Preserve the undo record at $record."}
            throw $failure
        }
    } finally {
        if ($run) {$run.Dispose()}
        if ($key) {$key.Dispose()}
    }
}

function Remove-RiotRecord4([string]$Path,[string]$Expected) {
    if ([Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $Path 128)) -cne $Expected) {
        throw 'Riot undo record changed. Review it locally.'
    }
    [IO.File]::Delete($Path)
}

function Invoke-RiotSetup4([switch]$Undo) {
    $ErrorActionPreference='Stop'
    Assert-RiotReady4 -Undo:$Undo
    $local=[Environment]::GetFolderPath('LocalApplicationData')
    if ($local -ine 'C:\Users\User\AppData\Local') {throw 'Use the standard local player profile.'}
    Invoke-RiotRegistration4 ([Microsoft.Win32.Registry]::LocalMachine) ([Microsoft.Win32.Registry]::CurrentUser) $local ([Environment]::MachineName) -Undo:$Undo
}
