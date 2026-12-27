#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Release,[string]$Python)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Image18.ps1"
. "$PSScriptRoot\StationDesk18.ps1"
$dir=(Resolve-Path -LiteralPath $Release).Path
$sha=([IO.File]::ReadAllText("$dir\Release.json")|ConvertFrom-Json).Applications | Where-Object Role -eq Client | Select-Object -ExpandProperty ManifestSHA256
$source="$dir\Client"
function Assert-Mount18([string]$Mount,[string]$Image) {
    if ($Mount -cne $script:fixture -or $Image -ine "$script:root\Windows18.wim"){throw 'Expected fixture only.'}
}
function Test-ImageChrome18([string]$Mount){if ($Mount -cne $script:fixture){throw 'Wrong test folder.'}}
function Reject18([scriptblock]$Action,[string]$Message){
    try {& $Action|Out-Null} catch {if ($_.Exception.Message -like $Message){return};throw}
    throw "Expected refusal $Message."
}
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$root=Join-Path $temp ('sdimg-'+[guid]::NewGuid().ToString('N'))
$fixture="$root\mounted"
$null=[IO.Directory]::CreateDirectory($fixture)
try {
    $payload=[ordered]@{}
    $pins=Get-StudioPresetHashes18 $source $sha
    if ($pins.Count -ne 2 -or $pins['event.cfg'] -cne (Get-FileHash -LiteralPath "$source\Studio\Preset\event.cfg").Hash){throw 'Pin error.'}
    Reject18 {Get-StudioPresetHashes18 $source ('A'*64)} '*Unapproved*'
    Reject18 {Get-StudioPresetHashes18 "$dir\Server" $sha} '*Unapproved*'
    $null=[IO.Directory]::CreateDirectory("$fixture\Program Files")
    $null=[IO.Directory]::CreateDirectory("$fixture\Users\Public\Desktop")
    $null=[IO.Directory]::CreateDirectory("$fixture\$studioMenu18")
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$fixture\$steamStart18"))
    foreach ($key in Get-LegacyMenu18){
        $payload[$key]=[Text.Encoding]::ASCII.GetBytes($key)
        [IO.File]::WriteAllBytes("$fixture\$key",$payload[$key])
    }
    [IO.File]::WriteAllText("$fixture\$steamStart18",'unexpected')
    Reject18 {Install-Studio18 $fixture $source $sha $payload} '*Unexpected file*'
    [IO.File]::WriteAllBytes("$fixture\$steamStart18",(Get-SteamStartBytes18))
    Install-Studio18 $fixture $source $sha $payload
    Test-Payload18 $fixture $payload -GameRelease -Studio
    Test-Studio18 $fixture $source $sha
    Reject18 {Install-Studio18 $fixture $source $sha $payload} '*Existing client*'
    'PASS Full pinned client package, offline role, baked defaults, original-absence marker, shortcuts and single User startup.'
    if ($Python) {
        # Exercise only the pure applied-file verifier over the isolated tree.
        # These are inert bytes. No game, launcher or deployment code runs.
        $cfg='Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\csgo\cfg'
        $dummy=@(
            'Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe'
            'Users\User\Epic Games\Fortnite\FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
            'Riot Games\VALORANT\live\ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe'
            'Riot Games\VALORANT\live\Game[1]\Data with spaces.pak'
            'Users\User\Epic Games\Fortnite\Content\Zero.dat'
        )
        foreach ($name in $dummy){
            $file="$fixture\$name"
            $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
            [IO.File]::WriteAllText($file,$(if ($name.EndsWith('.dat')){''}else{'SAMPLE '+$name}))
        }
        $null=[IO.Directory]::CreateDirectory("$fixture\$cfg")
        $files=@($dummy)
        foreach ($name in 'event.cfg','autoexec.cfg'){
            [IO.File]::Copy("$source\Studio\Defaults\$name","$fixture\$cfg\$name",$false)
            $files+="$cfg\$name"
        }
        $list="$root\GameFiles.sha256"
        $rows=@(foreach($name in $files){
            $file="$fixture\$name"
            $hash=(Get-FileHash -LiteralPath $file).Hash
            "$hash  $([IO.FileInfo]::new($file).Length)  $name"
        })
        [IO.File]::WriteAllLines($list,[string[]]$rows,[Text.UTF8Encoding]::new($false))
        $args18=@('-B',"$PSScriptRoot\..\..\tools\prepare_readback18.py",'--games',$list,'--games-sha256',
            (Get-FileHash -LiteralPath $list).Hash,'--client-sha256',$sha,'--fixture')
        $testPin=& $Python @args18
        $reader="$root\Readback.ps1"
        if ($LASTEXITCODE -or $testPin -cnotmatch '^[A-F0-9]{64}\z' -or
                (Get-FileHash -LiteralPath $reader).Hash -cne $testPin){throw 'Failed to prepare readback test.'}
        & $reader -Quick
        & $reader
        $extra=Join-Path ([IO.Path]::GetDirectoryName("$fixture\$steamStart18")) 'Other Steam.cmd'
        [IO.File]::WriteAllText($extra,'simulated duplicate')
        Reject18 {& $reader -Quick} '*Duplicate Steam startup*'
        [IO.File]::Delete($extra)
        [IO.File]::WriteAllText("$fixture\$($dummy[3])",'changed')
        Reject18 {& $reader} '*Deployed file failed verification*'
        [IO.File]::AppendAllText($list,'changed')
        Reject18 {& $reader} '*Installed game list changed*'
        [IO.File]::WriteAllText("$fixture\$cfg\event.cfg",'changed')
        Reject18 {& $reader -Quick} '*Deployed file failed verification*'
        'PASS WinPE applied-file checks on a real Client tree and inert game fixtures. Refused duplicate startup, damaged game, file list and preset.'
    }
    $stray="$fixture\$studioData18\Seats"
    $null=[IO.Directory]::CreateDirectory($stray)
    Reject18 {Test-Studio18 $fixture $source $sha} '*unexpected station folder*'
    [IO.Directory]::Delete($stray)
    $extra=Join-Path ([IO.Path]::GetDirectoryName("$fixture\$steamStart18")) 'Start Steam.lnk'
    [IO.File]::WriteAllText($extra,'duplicate')
    Reject18 {Test-Studio18 $fixture $source $sha} '*Duplicate Steam*'
    [IO.File]::Delete($extra)
    [IO.File]::WriteAllText("$fixture\$studioHome18\Studio\App.ps1",'changed')
    Reject18 {Test-Studio18 $fixture $source $sha} '*differs*'
    'PASS Wrong digest, wrong role, unapproved startup, reinstallation, station data, duplicate startup and client tampering rejected.'
} finally {
    $d=Get-Item -LiteralPath $root
    if ($d.Parent.FullName.TrimEnd('\') -ine $temp.TrimEnd('\') -or $d.Name -cnotmatch '^sdimg-[0-9a-f]{32}\z' -or
        ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected fixture path. Cleanup skipped.'}
    Remove-Item -LiteralPath $d.FullName -Recurse -Force
}
