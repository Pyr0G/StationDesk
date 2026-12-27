#Requires -Version 5.1
# Offline servicing fixtures only. No real mount, user profile or Steam process.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Image18.ps1"
function Assert-Mount18([string]$Mount,[string]$Image) {
    if ($Mount -cne $script:fixture -or $Image -cne 'mock') {throw 'Expected the test directory.'}
}
function Test-ImageChrome18([string]$Mount) {Assert-Mount18 $Mount 'mock'}
function Assert-Rejection18([scriptblock]$Action,[string]$Expected) {
    try {& $Action} catch {
        if ($_.Exception.Message -like $Expected) {return}
        throw
    }
    throw "Expected rejection matching $Expected"
}
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$leaf='seat18-'+[guid]::NewGuid().ToString('N')
$fixture=[IO.Path]::Combine($temp,$leaf)
$null=New-Item -ItemType Directory -Path $fixture
try {
    $startup="$fixture\$steamStart18"
    $guide="$fixture\$guidePath18"
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($guide))
    $null=[IO.Directory]::CreateDirectory("$fixture\Users\User")
    $payload=[ordered]@{}
    $payload[$guidePath18]=[IO.File]::ReadAllBytes("$PSScriptRoot\SeatGames\Games.ps1")
    [IO.File]::WriteAllText($guide,'unexpected')
    Assert-Rejection18 {Test-Payload18 $fixture $payload -AllowPilotGuide} '*differs*'
    Assert-Rejection18 {Install-GameSession18 $fixture 'mock' $payload} '*Unrecognized*'
    if (Test-Path -LiteralPath $startup) {throw 'Unexpected startup after refusal.'}
    # Pin a known dummy guide only in this test process.
    [IO.File]::WriteAllText($guide,'legacy fixture')
    $pilotGuideHash18=(Get-FileHash -LiteralPath $guide).Hash
    Test-Payload18 $fixture $payload -AllowPilotGuide
    Assert-Rejection18 {Test-Payload18 $fixture $payload -GameRelease} '*differs*'
    Install-GameSession18 $fixture 'mock' $payload
    Test-Payload18 $fixture $payload -GameRelease
    Assert-Rejection18 {Test-Payload18 $fixture $payload} '*Unexpected Steam startup*'
    $starts=@(Get-ChildItem -LiteralPath $fixture -Recurse -File -Filter '*.cmd')
    $target="$fixture\Users\User\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\StationDesk Steam.cmd"
    if ($starts.Count -ne 1 -or $starts[0].FullName -cne $target) {throw 'Wrong Steam startup scope.'}
    $lines=[IO.File]::ReadAllLines($target)
    if ($lines.Count -ne 2 -or $lines[0] -cne '@echo off' -or
        $lines[1] -cne '"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk Field\SeatGames\Games.ps1" -StartSteam') {
        throw 'Unexpected startup command.'
    }
    [IO.File]::WriteAllText($startup,'changed')
    Assert-Rejection18 {Test-Payload18 $fixture $payload -GameRelease} '*differs*'
    Assert-Rejection18 {Install-GameSession18 $fixture 'mock' $payload} '*'
    if ([IO.File]::ReadAllText($startup) -cne 'changed') {throw 'Startup overwritten.'}
    'PASS Windows base to game release, guide migration, player-only Steam startup, overwrite refusal and tamper checks.'
} finally {
    $actual=Get-Item -LiteralPath $fixture -Force
    if ($actual.FullName -cne [IO.Path]::Combine($temp,$leaf) -or $actual.Name -cnotmatch '^seat18-[0-9a-f]{32}\z' -or
        ($actual.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected fixture path. Cleanup skipped.'}
    Remove-Item -LiteralPath $actual.FullName -Recurse -Force
}
