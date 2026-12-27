# Fixed, non-elevated actions. No player data or file path is accepted from SSH.
[CmdletBinding()]
param([ValidateSet('Steam','Downloads','LaunchEvent','JoinEvent','ApplyVideo','RestoreVideo','PrepareUpdates','Wallpaper','VendorTool')][string]$Mode,
      [string]$Target='',[string]$Stamp='')
$ErrorActionPreference='Stop'
function Invoke-StationPlayer4([string]$Mode,[string]$Target,[string]$Stamp) {
    Assert-StudioGameActor -Player
    . "$PSScriptRoot\..\SeatGames\Games.ps1"
    $null=Assert-SeatGamesUser
    switch ($Mode){
        {$_ -in 'Steam','Downloads'} {return Start-StudioLauncher $Mode}
        Wallpaper {
            . "$PSScriptRoot\Desktop.ps1"
            return Update-PlayerDesktop4 $Target
        }
        VendorTool {
            . "$PSScriptRoot\Drivers.ps1"
            return Open-DriverTool4 $Target
        }
        PrepareUpdates {
            $r=Invoke-StudioGames PrepareUpdates
            if (!$r.Ok){throw $r.Detail}
            foreach ($launcher in $r.Requests){Assert-StudioGameActor -Player;$null=Start-StudioLauncher $launcher}
            return $r.Detail
        }
        {$_ -in 'ApplyVideo','RestoreVideo'} {
            $null=Assert-PlayerAccount4 $Stamp
            $r=Invoke-StudioGames $Mode -ExpectedMap $Stamp
            if (!$r.Ok){throw $r.Detail}
            return $r.Detail
        }
        {$_ -in 'LaunchEvent','JoinEvent'} {
            if ($Mode -eq 'JoinEvent' -and $Target -cnotmatch '^(?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.)[0-9.]+:[1-9][0-9]{0,4}\z'){throw 'Invalid CS2 server.'}
            return Start-PlayerCs4 $Target $Stamp
        }
        default {throw 'Unrecognized player action.'}
    }
}
if ($MyInvocation.InvocationName -eq '.'){return}
try {
    if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio'){throw 'Install the station client.'}
    foreach($part in 'Sensors','Games','Preferences','Launch'){. "$PSScriptRoot\$part.ps1"}
    $null=Invoke-StationPlayer4 $Mode $Target $Stamp
    exit 0
} catch {
    if ($Mode -eq 'JoinEvent'){
        switch ($_.Exception.Message){
            'Join menu timeout.' {exit 23}
            'Join unconfirmed.' {exit 24}
            'Join session changed.' {exit 25}
            'Join log changed.' {exit 26}
            'Join log too large.' {exit 26}
        }
    }
    if ($_.Exception.Message -match 'Steam|assignment'){exit 22}
    exit 21
}
