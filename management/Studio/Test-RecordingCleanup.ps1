#Requires -Version 5.1
# Disposable local files only. Exercise the real path checks, file handles and
# summary writer without querying running applications or production folders.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\RecordingCleanup.ps1"

function Assert-Recording4([bool]$Pass,[string]$Label) {
    if (!$Pass) {throw "Recording cleanup failed for $Label"}
    "PASS $Label"
}
function Get-RecordingFolder4 {
    if ($script:fixture.Unavailable) {throw 'Private folder unavailable'}
    return $script:fixture.Logs
}
function Test-HwInfoRunning4 {return $script:fixture.Running}

$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root=Join-Path $temp ('StationDesk.Recordings-'+[guid]::NewGuid().ToString('N'))
$script:fixture=@{Logs="$root\Logs";Running=$true;Unavailable=$false}
$logs=$script:fixture.Logs
$worker="$root\Worker"
$nested="$logs\Nested"
$header='Date,Time,"CPU Package [C]"'+[Environment]::NewLine
$sample=$header+'2026-12-01,10:31:07,47.5'+[Environment]::NewLine
$old=[datetime]::UtcNow.AddDays(-8)
$recent=[datetime]::UtcNow.AddDays(-6)
function New-TestRecording4([string]$Path,[string]$Content=$sample,[datetime]$Created=$old,[datetime]$Written=$old) {
    if (![IO.Path]::GetFullPath($Path).StartsWith("$root\",[StringComparison]::OrdinalIgnoreCase)) {throw 'Unexpected fixture path.'}
    [IO.File]::WriteAllText($Path,$Content,[Text.Encoding]::ASCII)
    [IO.File]::SetCreationTimeUtc($Path,$Created)
    [IO.File]::SetLastWriteTimeUtc($Path,$Written)
}

$null=[IO.Directory]::CreateDirectory($root)
$handle=$null
try {
    $null=[IO.Directory]::CreateDirectory($nested)
    $null=[IO.Directory]::CreateDirectory($worker)
    Assert-StudioGamePath $logs -Folder
    $canonical="$logs\HWiNFO.csv"
    $canonical64="$logs\HWiNFO64.csv"
    $numbered="$logs\HWiNFO (1).csv"
    $dated="$logs\HWiNFO64_2026-12-01_10-31-07.csv"
    $locked="$logs\HWiNFO (2).csv"
    $readOnly="$logs\HWiNFO (3).csv"
    $other="$logs\HWiNFO (4).csv"
    $incomplete="$logs\HWiNFO (5).csv"
    $fresh="$logs\HWiNFO (6).csv"
    $copied="$logs\HWiNFO (7).csv"
    $aliasPath="$logs\HWiNFO (8).csv"
    $outside="$worker\Original.csv"
    $unrelated=@("$logs\PresentMon.csv","$logs\HWiNFO notes.csv","$logs\HWiNFO.csv.bak","$logs\other.csv","$nested\HWiNFO.csv")
    foreach ($path in @($canonical,$canonical64,$numbered,$locked,$readOnly,$outside)+$unrelated) {New-TestRecording4 $path}
    New-TestRecording4 $dated ($sample.Replace(',',';'))
    New-TestRecording4 $other ('Date,Time,"Room temperature [C]"'+[Environment]::NewLine+'2026-12-01,10:31:07,22'+[Environment]::NewLine)
    New-TestRecording4 $incomplete ($header+'2026-12-01,10:31')
    New-TestRecording4 $fresh -Written $recent
    New-TestRecording4 $copied -Created $recent
    [IO.File]::SetAttributes($readOnly,[IO.FileAttributes]::ReadOnly)
    $hardLink=([IO.DriveInfo]::new([IO.Path]::GetPathRoot($root)).DriveFormat -eq 'NTFS')
    if ($hardLink) {
        $null=New-Item -ItemType HardLink -Path $aliasPath -Target $outside -ErrorAction Stop
    }
    # A writer can permit deletion and still be active. A by-name delete after
    # a shared probe would incorrectly remove its log.
    $handle=[IO.File]::Open($locked,'Open','ReadWrite',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    $first=Invoke-RecordingCleanup4
    Assert-Recording4 ($first.Removed -eq 2 -and ![IO.File]::Exists($numbered) -and ![IO.File]::Exists($dated)) 'expired numbered and dated logs removed'
    Assert-Recording4 ([IO.File]::Exists($canonical) -and [IO.File]::Exists($canonical64)) 'both stale canonical logs retained while HWiNFO runs'
    Assert-Recording4 ([IO.File]::Exists($locked) -and $handle.CanWrite) 'open log retained even when its writer permits deletion'
    Assert-Recording4 ([IO.File]::Exists($fresh) -and [IO.File]::Exists($copied)) 'both creation and last write must be older than seven days'
    Assert-Recording4 ([IO.File]::Exists($readOnly) -and [IO.File]::Exists($other) -and [IO.File]::Exists($incomplete)) 'read-only, unrelated headers and incomplete rows retained'
    foreach ($path in $unrelated) {
        if ([IO.File]::ReadAllText($path) -cne $sample) {throw 'Unrelated or nested file changed.'}
    }
    Assert-Recording4 ($first.Preserved -eq (6+[int]$hardLink)) 'only expired candidates counted, unrelated and nested files untouched'
    if ($hardLink) {
        Assert-Recording4 ([IO.File]::Exists($aliasPath) -and [IO.File]::ReadAllText($outside) -ceq $sample) 'multiple hard links prevent removal'
    } else {'SKIP hard-link check outside NTFS'}

    $script:fixture.Running=$false
    $second=Invoke-RecordingCleanup4
    Assert-Recording4 ($second.Removed -eq 2 -and ![IO.File]::Exists($canonical) -and ![IO.File]::Exists($canonical64) -and
        [IO.File]::Exists($locked)) 'stale canonical logs expire after HWiNFO exits while locked file remains'
    $handle.Dispose()
    $handle=$null
    Update-RecordingCleanup4 $worker
    $journal="$worker\hwinfo-cleanup.json"
    $result=[IO.File]::ReadAllText($journal)|ConvertFrom-Json
    Assert-Recording4 ($result.Ok -and $result.Removed -eq 1 -and $result.Preserved -eq (3+[int]$hardLink) -and
        ![IO.File]::Exists($locked)) 'closed log removed on retry and counts persisted'
    New-TestRecording4 "$logs\HWiNFO (9).csv" ($header+[Environment]::NewLine)
    New-TestRecording4 "$logs\HWiNFO (10).csv" ($header+'This is a note'+[Environment]::NewLine)
    $result=Invoke-RecordingCleanup4
    Assert-Recording4 (!$result.Removed -and [IO.File]::Exists("$logs\HWiNFO (9).csv") -and [IO.File]::Exists("$logs\HWiNFO (10).csv")) 'blank and malformed sensor records retained'
    $script:fixture.Unavailable=$true
    Update-RecordingCleanup4 $worker
    $raw=[IO.File]::ReadAllText($journal)
    $result=$raw|ConvertFrom-Json
    Assert-Recording4 (!$result.Ok -and !$result.Removed -and !$result.Preserved -and
        $raw -notmatch 'Private|HWiNFO|Original|csv') 'unavailable log directory updates status without paths or exceptions'
} finally {
    if ($handle) {$handle.Dispose()}
    $dir=[IO.DirectoryInfo]::new($root)
    if ($dir.Parent.FullName.TrimEnd('\') -ine $temp -or $dir.Name -cnotmatch '^StationDesk\.Recordings-[a-f0-9]{32}\z') {
        throw 'Unexpected recording fixture directory.'
    }
    foreach ($path in $nested,$logs,$worker,$root) {
        if (![IO.Directory]::Exists($path)) {continue}
        Assert-StudioGamePath $path -Folder
        foreach ($file in [IO.Directory]::EnumerateFiles($path)) {
            Assert-StudioGamePath $file
            if ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReadOnly) {[IO.File]::SetAttributes($file,'Normal')}
            [IO.File]::Delete($file)
        }
        [IO.Directory]::Delete($path,$false)
    }
}
