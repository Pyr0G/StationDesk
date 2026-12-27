#Requires -Version 5.1
#Requires -RunAsAdministrator
# Always work on a new Windows18.wim. BaseOnly is an intermediate build.
[CmdletBinding(DefaultParameterSetName='Games')]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Work,
    [Parameter(Mandatory)][string]$Kit,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}\z')][string]$KitHash,
    [Parameter(Mandatory,ParameterSetName='Base')][switch]$BaseOnly,
    [Parameter(Mandatory,ParameterSetName='Games')][string]$ContentRoot,
    [Parameter(Mandatory,ParameterSetName='Games')][hashtable]$ManifestHashes,
    [Parameter(ParameterSetName='Games')][ValidateNotNullOrEmpty()][string]$AssetRoot,
    [Parameter(ParameterSetName='Games')][ValidateNotNull()][Collections.IDictionary]$AssetHashes,
    [Parameter(ParameterSetName='Games')][ValidateNotNullOrEmpty()][string]$StudioRoot,
    [Parameter(ParameterSetName='Games')][ValidatePattern('^[a-fA-F0-9]{64}\z')][string]$StudioManifestSha256,
    [Parameter(Mandatory,ParameterSetName='Games')][ValidatePattern('^[a-fA-F0-9]{64}\z')][string]$BaseHash
)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {throw 'Use 64-bit Windows PowerShell 5.1 on the build PC.'}
# Windows PowerShell 5.1 must also parse the final read-only verifier before the long image build.
$tokens=$null
$parseErrors=$null
$null=[Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\Test-Windows18.ps1",[ref]$tokens,[ref]$parseErrors)
if ($parseErrors.Count) {throw "Cannot load Test-Windows18.ps1. $($parseErrors[0])"}
. "$PSScriptRoot\Image18.ps1"
. "$PSScriptRoot\Add-ImageGames18.ps1"
if ($StudioRoot -or $StudioManifestSha256) {. "$PSScriptRoot\StationDesk18.ps1";. "$PSScriptRoot\Privacy18.ps1"}
if ($Work -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($Work) -ine $Work -or $Work.Length -gt 100 -or
    $Work.Contains('..') -or (Test-Path -LiteralPath $Work)) {throw 'Specify a short, new local build directory with an existing parent.'}
$drive=[IO.DriveInfo]::new($Work.Substring(0,3))
if ($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -ne 'NTFS') {throw 'Use a local NTFS working drive.'}
$null=Assert-GamePath18 ([IO.Path]::GetDirectoryName($Work))
$sourceFile=Assert-GamePath18 $Source -File
$expected=if ($BaseOnly) {'C6F41BFDA6DF5F0985D55CB29E8F9E062ED1634CEE9F6C9305D8383BFE6AFE3A'} else {$BaseHash}
if (!$BaseOnly -and ($PSCmdlet.ParameterSetName -ne 'Games' -or $ManifestHashes.Count -ne 3)) {throw 'Choose the lab base explicitly or provide all three game hashes.'}
$payload=Get-Payload18 $Kit $KitHash
$dir="$Work\mounted"
$bytes=0L
if (!$BaseOnly) {
    $gameOptions=Get-ImageGameOptions18 $PSBoundParameters
    Write-Host 'Validating game paths, pinned manifests and every source file before mounting...'
    $sources=@(Test-ImageGameSources18 @gameOptions -PlannedMount $dir)
    if ($sources.Count -ne 3) {throw 'Expected three validated games.'}
    $bytes=[long]($sources | Measure-Object Bytes -Sum).Sum
}
$required=2*([IO.FileInfo]::new($sourceFile).Length+$bytes)+8GB
if ($drive.AvailableFreeSpace -lt $required) {throw "Allow at least $required free bytes for working files and commit."}
$null=New-Item -ItemType Directory -Path $Work
$image="$Work\Windows18.wim"
$null=New-Item -ItemType Directory -Path $dir
[IO.File]::Copy($sourceFile,$image,$false)
if ((Get-FileHash -LiteralPath $image).Hash -ine $expected) {throw 'Source copy mismatch. Build stopped before mounting.'}
$mounted=$false
try {
    $null=Mount-WindowsImage -Path $dir -ImagePath $image -Index 1 -CheckIntegrity -ErrorAction Stop
    $mounted=$true
    Assert-Mount18 $dir $image
    if ($BaseOnly) {
        Install-Base18 -Mount $dir -Image $image -Kit $Kit -KitHash $KitHash -ResetImagePlayerChrome
    } else {
        Test-Reference18 $dir
        Test-Payload18 $dir $payload -AllowPilotGuide
        if ($StudioRoot){Test-StationPrivacy18 $dir}
        Install-GameSession18 $dir $image $payload
        if ($StudioRoot) {Install-Studio18 -Mount $dir -StudioRoot $StudioRoot -StudioManifestSha256 $StudioManifestSha256 -Payload $payload}
        Add-ImageGames18 -Mount $dir @gameOptions
    }
    Test-Reference18 $dir
    Test-Payload18 $dir $payload -GameRelease:(!$BaseOnly) -Studio:([bool]$StudioRoot)
    if ($StudioRoot) {Test-StationPrivacy18 $dir;Test-Studio18 -Mount $dir -StudioRoot $StudioRoot -StudioManifestSha256 $StudioManifestSha256}
    Assert-Mount18 $dir $image
    $null=Dismount-WindowsImage -Path $dir -Save -CheckIntegrity -ErrorAction Stop
    $mounted=$false
} finally {
    if ($mounted) {
        Assert-Mount18 $dir $image
        $null=Dismount-WindowsImage -Path $dir -Discard -ErrorAction Stop
    }
}
$check=@{Image=$image;Kit=$Kit;KitHash=$KitHash}
if ($BaseOnly) {$check.BaseOnly=$true}
else {
    foreach ($key in 'ContentRoot','ManifestHashes','AssetRoot','AssetHashes','StudioRoot','StudioManifestSha256') {
        if ($PSBoundParameters.ContainsKey($key)) {$check[$key]=$PSBoundParameters[$key]}
    }
}
& "$PSScriptRoot\Test-Windows18.ps1" @check
