#Requires -Version 5.1
$ErrorActionPreference='Stop'
. "$PSScriptRoot\App.ps1" -Role Server -Preview
function Check-DeskGame4($ok,$why){if (!$ok){throw $why}}
function Reject-GameNote4([scriptblock]$body,$why){
    try {& $body|Out-Null}catch{return}
    throw "Accepted an invalid $why."
}
$base=Join-Path ([IO.Path]::GetTempPath()) ('StationDesk.Games.'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($base)
function DataDir {return $base}
try {
    $pilot='PC-01'
    Reject-GameNote4 {Get-GameContext4 $pilot CS2} 'preview observation'
    $ui.Demo=$false;$ui.Auto=$false
    $ui.Times[$pilot]=Get-Date
    $ui.GameAt[$pilot]=Get-Date
    $context=Get-GameContext4 $pilot CS2
    Check-DeskGame4 ($context.Build -ceq '27459479') 'Missing CS2 build'
    $riot=Get-GameContext4 $pilot VALORANT
    Check-DeskGame4 ($riot.Build -ceq '1234567890ABCDEF') 'Missing Riot public release'
    $epic=Get-GameContext4 $pilot Fortnite
    Check-DeskGame4 ($epic.Build -ceq '44.10 build 61568780') 'Missing Fortnite build'
    Reject-GameNote4 {Add-GameEvidence4 $context Reboot Observed Launcher '' ''} 'post-restart record'
    Reject-GameNote4 {Add-GameEvidence4 $context Patch Observed Launcher '' ''} 'untimed patch'
    Reject-GameNote4 {Add-GameEvidence4 $context Discovery Observed 'Full download' '80000' '300'} 'preload'
    Reject-GameNote4 {Add-GameEvidence4 $context Patch Failed Launcher 'x' ''} 'free text'
    Add-GameEvidence4 $context Discovery Observed Launcher '100' '8'
    Add-GameEvidence4 $context Patch Blocked Launcher '' ''
    Add-GameEvidence4 $context Play Observed Launcher '' ''
    $ui.GameLedger=@(Get-GameLedger4)
    Check-DeskGame4 ($ui.GameLedger.Count -eq 3 -and $ui.GameLedger[0].Step -ceq 'Play') 'Saved game record missing'
    Reject-GameNote4 {Add-GameEvidence4 $context Reboot Observed Launcher '' ''} 'same boot'
    $ui.Status[$pilot].BootId='1798123000'
    Reject-GameNote4 {Add-GameEvidence4 $context Patch Observed Launcher '200' '4'} 'changed boot'
    $again=Get-GameContext4 $pilot CS2
    $ui.Status[$pilot].ClientBuild='C'*64
    Reject-GameNote4 {Add-GameEvidence4 $again Reboot Observed Launcher '' ''} 'changed Client while recording'
    Reject-GameNote4 {Add-GameEvidence4 (Get-GameContext4 $pilot CS2) Reboot Observed Launcher '' ''} 'earlier gameplay on a replaced Client'
    $ui.Status[$pilot].ClientBuild=''
    Reject-GameNote4 {Add-GameEvidence4 (Get-GameContext4 $pilot CS2) Play Observed Launcher '' ''} 'unknown Client'
    $ui.Status[$pilot].ClientBuild=$again.ClientBuild
    Add-GameEvidence4 $again Reboot Observed Launcher '0' '1'
    $ui.Seats[0].Fingerprint='Other lab identity'
    Reject-GameNote4 {Add-GameEvidence4 $again Play Observed Launcher '' ''} 'changed station'
    Reject-GameNote4 {Add-GameEvidence4 (Get-GameContext4 $pilot CS2) Reboot Observed Launcher '' ''} 'unrelated gameplay record'
    $ui.Seats[0].Fingerprint='Preview identity'
    $ui.Selected=@('PC-02')
    Reject-GameNote4 {Get-GameContext4 $pilot CS2} 'deselected seat'
    $ui.Selected=@($pilot)
    $ui.GameAt[$pilot]=(Get-Date).AddSeconds(-130)
    Reject-GameNote4 {Get-GameContext4 $pilot CS2} 'stale game data'
    $ui.GameAt[$pilot]=Get-Date
    $ui.Page='Games';$ui.GameView='Rehearsal'
    Render-Page
    $rows=@(Get-ReportRows4 exportRehearsal)
    Check-DeskGame4 ($rows.Count -eq 4 -and $rows[0].OperatorResult -ceq 'Observed' -and !$rows[0].Identity -and $rows[0].ClientManifestSHA256 -ceq $again.ClientBuild) 'Rehearsal export'
    Write-Report4 "$base\observations.csv" $rows
    Check-DeskGame4 (@(Import-Csv -LiteralPath "$base\observations.csv" -UseCulture).Count -eq 4) 'Observation table'
    'PASS operator observations, reboot evidence, identity, selection, stale data and isolated game exports'
    function Info4([string]$build,[string]$status,[string]$detail){
        return @{Updates=@((Get-StudioUpdateRow CS2 $status "Build $build. $detail"))}
    }
    Set-GameReading4 $pilot (Info4 '100' CURRENT 'Valve reports this client version is current.') -Online
    Set-GameReading4 $pilot (Info4 '100' INSTALLED 'Check version.')
    Check-DeskGame4 ((Get-GameRows4 $pilot).Status -eq 'CURRENT') 'Recent version check lost'
    $ui.UpdateAt[$pilot]=(Get-Date).AddMinutes(-11)
    Check-DeskGame4 ((Get-GameRows4 $pilot).Status -eq 'REVIEW') 'Expired Valve check'
    Set-GameReading4 $pilot (Info4 '100' CURRENT 'Valve reports this client version is current.') -Online
    Set-GameReading4 $pilot (Info4 '101' INSTALLED 'Check version.')
    Check-DeskGame4 ((Get-GameRows4 $pilot).Status -eq 'INSTALLED' -and !$ui.UpdateAt[$pilot]) 'Version confirmation survived a new build'
    Set-GameReading4 $pilot (Info4 '101' PENDING 'Download 3% recorded.') -Online
    Set-GameReading4 $pilot (Info4 '101' PENDING 'Download 66% recorded.')
    Check-DeskGame4 ((Get-GameRows4 $pilot).Detail -like '*66%*') 'Download counter frozen'
    Set-GameReading4 $pilot (Info4 '101' INSTALLED 'Check version.')
    Check-DeskGame4 ((Get-GameRows4 $pilot).Status -eq 'INSTALLED') 'Stale Steam progress'
    $ui.Times[$pilot]=(Get-Date).AddMinutes(-3)
    Check-DeskGame4 (!(Get-GameRows4 $pilot)) 'Stale game installation'
    $gameRows=@(Get-ReportRows4 exportGames)
    Check-DeskGame4 (@($gameRows|Where-Object {$_.Seat -eq $pilot -and $_.Status -eq 'Stale'}).Count -eq 1) 'Stale export'
    $ui.Event.Fingerprint='New lab event'
    Check-DeskGame4 (!(Get-GameLedger4)) 'Cross-event record leak'
    'PASS download changes, Steam build and ten-minute expiry, stale game export and event isolation'
} finally {
    $w.Close()
    if ([IO.Path]::GetDirectoryName($base) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($base) -cnotmatch '^StationDesk\.Games\.[a-f0-9]{32}\z' -or
        ([IO.File]::GetAttributes($base) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid game fixture path.'}
    Remove-Item -LiteralPath $base -Recurse -Force
}
