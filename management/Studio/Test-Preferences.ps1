$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Preferences.ps1"
$base=[IO.Path]::Combine([IO.Path]::GetTempPath(),('prefs-'+[guid]::NewGuid().ToString('N')))
$null=[IO.Directory]::CreateDirectory($base)
function Get-StudioGameLayout {[pscustomobject]@{Cfg="$base\event.cfg";Bundle="$base\preset"}}
function Get-StartupPath4 {return "$base\StationDesk Steam.lnk"}
function Check-Expected4($Value,$Expected){if($Value -cne $Expected){throw "Wanted $Expected, received $Value"}}
function Reject4($call){$ok=$false;try {& $call|Out-Null}catch{$ok=$true};if(!$ok){throw 'Expected refusal'}}
try {
    # Existing RC11 profiles must still recognize the exact image startup command.
    Check-Expected4 (Get-StudioGameHash (Get-StartupCommandBytes4)) '33CF91253C6F9DA823DBE1DB7E52A83670A5278495A6BED5C92497BD60ED30D1'
    $start=New-VideoWatcherStart4
    Check-Expected4 ($start -is [Diagnostics.ProcessStartInfo]) $true
    Check-Expected4 $start.FileName (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe')
    Check-Expected4 $start.Arguments '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk\Studio\SteamStartup.ps1" -VideoOnly'
    Check-Expected4 $start.WorkingDirectory ([Environment]::SystemDirectory)
    Check-Expected4 $start.WindowStyle ([Diagnostics.ProcessWindowStyle]::Hidden)
    Check-Expected4 $start.CreateNoWindow $true
    foreach ($flag in 'UseShellExecute','RedirectStandardInput','RedirectStandardOutput','RedirectStandardError') {
        Check-Expected4 $start.$flag $false
    }

    # Run the two startup roles against stubs. Replace the process boundary in the
    # disposable copy before it is ever executed, including on the Preferences import.
    $testStudio=[IO.Directory]::CreateDirectory("$base\Studio").FullName
    $null=[IO.Directory]::CreateDirectory("$base\SeatGames")
    $helper=[IO.File]::ReadAllText("$PSScriptRoot\SteamStartup.ps1")
    $launch='[Diagnostics.Process]::Start('
    if (!$helper.Contains($launch)){throw 'Update the startup process fixture before running it.'}
    $helper=$helper.Replace("'C:\Program Files\StationDesk\Studio'",'$testStudio').Replace($launch,'Start-FixtureWatcher4 (')
    [IO.File]::WriteAllText("$testStudio\SteamStartup.ps1",$helper)
    [IO.File]::WriteAllText("$base\SeatGames\Games.ps1",@'
function Assert-SeatGamesUser {$events.Add('user')}
function Test-SteamRun4 {$events.Add('run');return $steamRun}
function Start-SeatSteam {$events.Add('steam')}
'@)
    [IO.File]::WriteAllText("$testStudio\Sensors.ps1",'')
    [IO.File]::WriteAllText("$testStudio\Games.ps1",'')
    [IO.File]::WriteAllText("$testStudio\Preferences.ps1",@'
. "$PSScriptRoot\SteamStartup.ps1"
function Get-Default4 {return $preset}
function Watch-FirstVideo4 {$events.Add('watch')}
'@)
    function Start-FixtureWatcher4([Diagnostics.ProcessStartInfo]$Info) {
        Check-Expected4 $Info.Arguments $start.Arguments
        $events.Add('spawn')
        return [IO.MemoryStream]::new()
    }
    function Check-StartupDispatch4([bool]$Worker,[bool]$SteamRun,[string]$Preset,[string]$Expected) {
        $events=[Collections.Generic.List[string]]::new()
        if ($Worker) {& "$testStudio\SteamStartup.ps1" -VideoOnly}
        else {& "$testStudio\SteamStartup.ps1"}
        Check-Expected4 ($events -join ',') $Expected
    }
    Check-StartupDispatch4 $false $false StationDesk 'user,run,steam,spawn'
    Check-StartupDispatch4 $false $true  StationDesk 'user,run,spawn'
    Check-StartupDispatch4 $true  $false StationDesk 'user,watch'
    Check-StartupDispatch4 $false $false Off         'user,run,steam'
    Check-StartupDispatch4 $true  $false Off         'user'

    [IO.File]::WriteAllText("$base\event.cfg",'sensitivity 1.7')
    $null=New-StudioPreset -Source $base -Destination "$base\preset"
    Check-Expected4 (Get-Default4) 'Off'
    $null=Set-Default4 $true
    Check-Expected4 (Get-Default4) 'StationDesk'
    $null=Set-Default4 $true
    $null=Set-Default4 $false
    Check-Expected4 (Get-Default4) 'Off'
    [IO.File]::WriteAllText("$base\event.cfg",'sensitivity 1.8')
    Reject4 {Set-Default4 $true}
    [IO.File]::WriteAllText("$base\autoexec.cfg",'custom')
    Reject4 {Set-Default4 $true};Reject4 {Set-Default4 $false}
    Check-Expected4 ([IO.File]::ReadAllText("$base\autoexec.cfg")) 'custom'
    # Exercise the native reads without modifying the user's startup settings.
    $absent='StationDeskTest_'+[guid]::NewGuid().ToString('N')
    foreach ($hive in [Microsoft.Win32.Registry]::CurrentUser,[Microsoft.Win32.Registry]::LocalMachine){
        Check-Expected4 (Get-StartupValue4 $hive 'Software' $absent) $null
        Check-Expected4 (Get-StartupValue4 $hive "Software\$absent" 'Steam') $null
    }
    if (!(Get-StartupValue4 ([Microsoft.Win32.Registry]::LocalMachine) 'Software\Microsoft\Windows\CurrentVersion' 'ProgramFilesDir')){
        throw 'Missing known Windows registry value'
    }
    $readValue=(Get-Command Get-StartupValue4 -CommandType Function).ScriptBlock
    $entries=@{}
    function Get-StartupValue4($Hive,$Path,$Name) {
        Check-Expected4 $Path 'Software\Microsoft\Windows\CurrentVersion\Run'
        Check-Expected4 $Name 'Steam'
        if ($entries.ContainsKey($Hive.Name)){return $entries[$Hive.Name]}
        return & $readValue $Hive $Path $absent
    }
    Check-Expected4 (Get-SteamStartup4) 'Off'
    $cmd=[IO.Path]::ChangeExtension((Get-StartupPath4),'cmd')
    [IO.File]::WriteAllBytes($cmd,(Get-StartupCommandBytes4))
    Check-Expected4 (Get-SteamStartup4) 'Image startup'
    foreach ($name in 'HKEY_CURRENT_USER','HKEY_LOCAL_MACHINE'){
        $entries[$name]='steam.exe -silent'
        Check-Expected4 (Get-SteamStartup4) 'Steam setting / image skipped'
        $entries.Clear()
    }
    [IO.File]::AppendAllText($cmd,'changed')
    Check-Expected4 (Get-SteamStartup4) 'Review'
    [IO.File]::Delete($cmd)
    $link=(New-Object -ComObject WScript.Shell).CreateShortcut((Get-StartupPath4))
    $link.TargetPath='C:\Program Files (x86)\Steam\steam.exe';$link.Description='StationDesk Steam startup';$link.Save()
    Check-Expected4 (Get-SteamStartup4) 'Shortcut added'
    [IO.File]::WriteAllBytes($cmd,(Get-StartupCommandBytes4))
    Check-Expected4 (Get-SteamStartup4) 'Review'
    [IO.File]::Delete($cmd)
    $link.Arguments='altered';$link.Save()
    Check-Expected4 (Get-SteamStartup4) 'Review'
    'PASS Steam startup registry reads, image command, console-free watcher dispatch, vendor precedence, shortcut conflicts and CS2 presets'
} finally {
    if([IO.Path]::GetDirectoryName($base) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($base) -notmatch '^prefs-[a-f0-9]{32}$'){throw 'Invalid fixture folder'}
    Remove-Item -LiteralPath $base -Recurse -Force
}
