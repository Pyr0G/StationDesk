#Requires -Version 5.1
# Run in Windows PowerShell -STA. Fixtures only, no launcher, profile or network access.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {throw 'Use powershell.exe -STA.'}
. "$PSScriptRoot\SeatGames\Games.ps1"

function Assert-GameResult($Value, [string]$Message) {
    if (!$Value) {throw $Message}
}
function Assert-GameRefused([scriptblock]$Action, [string]$Reason) {
    try {& $Action} catch {
        if ($_.Exception.Message -like "*$Reason*") {return}
        throw
    }
    throw "Expected refusal for $Reason"
}

foreach ($n in 1..15) {
    $pc = 'PC-{0:D2}' -f $n
    Assert-GameResult (Test-SeatGamesUser $pc "$pc\User" $false $true) 'Valid user rejected.'
}
foreach ($pc in 'PC-00','PC-16','PC-1','OTHER') {
    Assert-GameResult (!(Test-SeatGamesUser $pc "$pc\User" $false $true)) 'Invalid seat accepted.'
}
Assert-GameResult (!(Test-SeatGamesUser 'PC-01' 'PC-01\Administrator' $false $true)) 'Wrong account accepted.'
Assert-GameResult (!(Test-SeatGamesUser 'PC-01' 'PC-01\User' $true $true)) 'Administrator accepted.'
Assert-GameResult (!(Test-SeatGamesUser 'PC-01' 'PC-01\User' $false $false)) 'Remote session accepted.'
Assert-GameResult (!(Test-SeatGamesPath 'C:\Windows\..\other.exe')) 'Relative path accepted.'
Assert-GameResult (!(Test-SeatGamesPath '\\server\share\x.exe')) 'UNC path accepted.'

# Intercept every external action before exercising the window and button handlers.
function Start-Process($FilePath,$ArgumentList,$WorkingDirectory,$ErrorAction) {
    $script:requests.Add([pscustomobject]@{Path=$FilePath; Args=$ArgumentList; Directory=$WorkingDirectory})
}
$script:localPlayer=$true
function Assert-SeatGamesUser {
    if (!$script:localPlayer) {throw 'Local player required'}
    return 'PC-01'
}
$script:steamSession=$null
function Get-Process($Name,$ErrorAction) {
    Assert-GameResult ($Name -eq 'steam') 'Unexpected process check.'
    if ($null -ne $script:steamSession) {[pscustomobject]@{SessionId=$script:steamSession}}
}
function Get-SeatGamesConfigFolder {return $script:configFolder}
function Test-SeatGamesPath($Path) {return $Path -eq $script:fixturePath}
function Get-AuthenticodeSignature($LiteralPath,$ErrorAction) {
    Assert-GameResult ($LiteralPath -eq $script:fixturePath) 'Signature checked for wrong file.'
    $cert = [pscustomobject]@{Name=$script:publisher}
    $cert | Add-Member -MemberType ScriptMethod -Name GetNameInfo -Value {return $this.Name}
    [pscustomobject]@{Status=$script:validity; SignerCertificate=$cert}
}

$script:requests = [Collections.Generic.List[object]]::new()
$script:configFolder = $null
$script:fixturePath = ''
$script:validity = 'Valid'
$script:publisher = 'Unrelated vendor'
$first = New-SeatGamesWindow
Assert-GameResult (!$first.FindName('Configs').IsEnabled) 'Absent config enabled.'
$first.Close()
Assert-GameRefused {Open-SeatGamesItem Configs} 'No CS2 config'
Assert-GameRefused {Open-SeatGamesItem Steam} 'unavailable'
Assert-GameRefused {Open-SeatGamesItem 'C:\other.exe'} 'Unknown game'
$script:fixturePath = 'C:\Program Files (x86)\Steam\steam.exe'
Assert-GameRefused {Open-SeatGamesItem Steam} 'publisher verification'
$script:publisher = 'Valve Corp.'
$script:validity = 'NotSigned'
Assert-GameRefused {Open-SeatGamesItem Steam} 'publisher verification'
Assert-GameRefused {Start-SeatSteam} 'publisher verification'
Assert-GameResult ($script:requests.Count -eq 0) 'An unsafe or missing item was launched.'
$script:validity = 'Valid'
$script:localPlayer=$false
Assert-GameRefused {Start-SeatSteam} 'Local player required'
$script:localPlayer=$true
$script:steamSession=[Diagnostics.Process]::GetCurrentProcess().SessionId
Start-SeatSteam
Assert-GameResult ($script:requests.Count -eq 0) 'Steam already running or wrong session.'
$script:steamSession=$null
Start-SeatSteam
Assert-GameResult ($script:requests.Count -eq 1 -and $script:requests[0].Path -eq $script:fixturePath -and
    !$script:requests[0].Args) 'Startup must open only Steam without arguments.'
$script:steamSession=[Diagnostics.Process]::GetCurrentProcess().SessionId+1
Start-SeatSteam
Assert-GameResult ($script:requests.Count -eq 2) 'Another session blocked the local launch.'
$script:configFolder = 'C:\Program Files\StationDesk Field\CS2'
$window = New-SeatGamesWindow
try {
    Assert-GameResult ($window.FindName('Configs').IsEnabled) 'Provided configs disabled.'
    Assert-GameResult ($window.Title -match 'PC-01') 'Seat missing from title.'
    Assert-GameResult ($window.FindName('SignInGuide').Text -match 'Sign out of each launcher') 'Missing session handover guidance.'
    foreach ($case in @(
        @{Button='Steam'; Path='C:\Program Files (x86)\Steam\steam.exe'; Publisher='Valve Corp.'}
        @{Button='Riot'; Path='C:\Riot Games\Riot Client\RiotClientServices.exe'; Publisher='Riot Games, Inc.'}
        @{Button='Epic'; Path='C:\Users\User\AppData\Local\Epic Games\Launcher\EpicGamesLauncher.exe'; Publisher='Epic Games, Inc.'}
        @{Button='Epic'; Path='C:\Program Files (x86)\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe'; Publisher='Epic Games, Inc.'}
        @{Button='Configs'; Path='C:\Windows\explorer.exe'; Publisher=''}
    )) {
        $script:fixturePath = $case.Path
        $script:publisher = $case.Publisher
        $count = $script:requests.Count
        $window.FindName($case.Button).RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        Assert-GameResult ($script:requests.Count -eq $count+1) "$($case.Button) click failed. $($window.FindName('Status').Text)"
        $call = $script:requests[$count]
        Assert-GameResult ($call.Path -eq $case.Path) 'Unexpected command path.'
        if ($case.Button -ne 'Configs') {
            Assert-GameResult ($call.Directory -eq [IO.Path]::GetDirectoryName($case.Path)) 'Wrong working directory.'
        }
        $expected = switch ($case.Button) {
            'Riot' {'--launch-product=valorant --launch-patchline=live'}
            'Configs' {'"C:\Program Files\StationDesk Field\CS2"'}
            default {$null}
        }
        Assert-GameResult ($expected -eq $call.Args) 'Unexpected command arguments.'
    }
} finally {$window.Close()}
'PASS SeatGames local User checks, Steam startup, launcher signatures, command arguments, configuration states and WPF buttons. No launches performed.'
