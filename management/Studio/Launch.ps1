#Requires -Version 5.1
param([ValidateSet('Steam','Downloads','Epic','Riot')][string]$Client)
function Start-StudioLauncher([string]$Kind) {
    $ErrorActionPreference='Stop'
    if ($Kind -notin 'Steam','Downloads','Epic','Riot') {throw 'Unknown launcher.'}
    $base='C:\Program Files\StationDesk'
    if ($PSScriptRoot -ine "$base\Studio" -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) {
        throw 'Open the installed client on the local User desktop.'
    }
    foreach ($path in 'C:\Program Files',$base,$PSScriptRoot,"$base\SeatGames","$base\SeatGames\Games.ps1") {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected launcher helper path.'}
    }
    . "$base\SeatGames\Games.ps1"
    $null=Assert-SeatGamesUser
    $vendor=if($Kind -eq 'Downloads'){'Steam'}else{$Kind}
    $verified=Get-SeatGamesClient $vendor
    # Only use the verified executable and its directory. In particular,
    # never forward the earlier Riot helper's product-launch arguments.
    $opts=@{FilePath=$verified.FilePath;WorkingDirectory=$verified.WorkingDirectory}
    if ($Kind -eq 'Downloads') {$opts.ArgumentList='steam://open/downloads'}
    Start-Process @opts -ErrorAction Stop
    'Launcher requested. Complete sign-in in the official client.'
}
if ($MyInvocation.InvocationName -ne '.') {
    try {$null=Start-StudioLauncher $Client; exit 0} catch {exit 21}
}
