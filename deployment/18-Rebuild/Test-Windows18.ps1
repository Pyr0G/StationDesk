#Requires -Version 5.1
#Requires -RunAsAdministrator
# Read back the committed image from a new read-only mount. No changes to the WIM.
[CmdletBinding(DefaultParameterSetName='Games')]
param(
    [Parameter(Mandatory)][string]$Image,
    [Parameter(Mandatory)][string]$Kit,
    [Parameter(Mandatory)][string]$KitHash,
    [Parameter(Mandatory,ParameterSetName='Base')][switch]$BaseOnly,
    [Parameter(Mandatory,ParameterSetName='Games')][string]$ContentRoot,
    [Parameter(Mandatory,ParameterSetName='Games')][hashtable]$ManifestHashes,
    [Parameter(ParameterSetName='Games')][ValidateNotNullOrEmpty()][string]$AssetRoot,
    [Parameter(ParameterSetName='Games')][ValidateNotNull()][Collections.IDictionary]$AssetHashes,
    [Parameter(ParameterSetName='Games')][ValidateNotNullOrEmpty()][string]$StudioRoot,
    [Parameter(ParameterSetName='Games')][ValidatePattern('^[a-fA-F0-9]{64}\z')][string]$StudioManifestSha256
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Image18.ps1"
. "$PSScriptRoot\Add-ImageGames18.ps1"
if ($StudioRoot -or $StudioManifestSha256) {. "$PSScriptRoot\StationDesk18.ps1";. "$PSScriptRoot\Privacy18.ps1"}
if (!$BaseOnly) {$gameOptions=Get-ImageGameOptions18 $PSBoundParameters}
$payload=Get-Payload18 $Kit $KitHash
$parent=[IO.Path]::GetDirectoryName($Image)
$dir="$parent\mounted"
$null=Assert-GamePath18 $Image -File
$null=Assert-GamePath18 $dir
if ($Image -ine "$parent\Windows18.wim" -or $parent.Length -le 3 -or [IO.Directory]::GetFileSystemEntries($dir).Count -ne 0) {throw 'Use the committed image with its empty mount folder.'}
if (@(Get-WindowsImage -ImagePath $Image).Count -ne 1) {throw 'Expected exactly one index.'}
$index=Get-WindowsImage -ImagePath $Image -Index 1
if ($index.EditionId -ne 'Professional' -or 'pl-PL' -notin @($index.Languages)) {throw 'Expected a Polish Professional edition.'}
$verified=[Collections.Generic.List[string]]::new()
$games=@()
$mounted=$false
try {
    # A sparse (-Optimize) mount also exposes unvisited directories as reparse
    # points. Keep the directory-link guard strict by using a full mount.
    $null=Mount-WindowsImage -ImagePath $Image -Index 1 -Path $dir -ReadOnly -CheckIntegrity -ErrorAction Stop
    $mounted=$true
    Assert-Mount18 $dir $Image -ReadOnly
    Test-Reference18 $dir
    Test-Payload18 $dir $payload -GameRelease:(!$BaseOnly) -AllowPilotGuide:$BaseOnly -Studio:([bool]$StudioRoot)
    if (!$BaseOnly) {
        if ($StudioRoot) {Test-StationPrivacy18 $dir;Test-Studio18 -Mount $dir -StudioRoot $StudioRoot -StudioManifestSha256 $StudioManifestSha256}
        $games=@(Test-ImageGames18 -Mount $dir @gameOptions -VerifiedFiles $verified)
        if ($games.Count -ne 3 -or ($games|Measure-Object -Property Files -Sum).Sum -ne $verified.Count){throw 'Incomplete game verification.'}
    } else {
        foreach ($title in 'CS2','Fortnite','VALORANT') {
            if (Test-Path -LiteralPath (Join-Path $dir (Get-GameLayout18 $title).Target)) {throw "Unexpected game directory $title in base."}
        }
    }
} finally {
    if ($mounted) {
        $match=@(Get-WindowsImage -Mounted | Where-Object {$_.Path.TrimEnd('\') -ieq $dir -and $_.ImagePath -ieq $Image -and $_.ImageIndex -eq 1})
        if ($match.Count -ne 1) {throw 'Mount changed. Inspect DISM before cleanup.'}
        $null=Dismount-WindowsImage -Path $dir -Discard -ErrorAction Stop
    }
}
$manifest=if ($StudioRoot) {Save-VerifiedGames18 $parent $verified}
$studioFiles=if ($StudioRoot) {(Get-StudioFiles18 $StudioRoot $StudioManifestSha256).Count} else {0}
[pscustomobject]@{
    Schema='StationDesk.Offline18.1';VerifiedUtc=[datetime]::UtcNow.ToString('o')
    Games=@($games|Select-Object Game,ManifestHash,AssetHash,Files,Bytes)
    GameFiles=$verified.Count;GameFilesSHA256=$manifest
    GameBytes=if ($games.Count){[long]($games|Measure-Object Bytes -Sum).Sum}else{0L}
    PresetHashes=$(if ($StudioRoot){$gameOptions.PresetHashes})
    StudioFiles=$studioFiles
    Status='Verified offline'; BaseOnly=[bool]$BaseOnly; Image=$Image; Bytes=(Get-Item -LiteralPath $Image).Length
    ExpandedBytes=$index.ImageSize; StationFiles=($payload.Count + [int](!$BaseOnly) + $(if ($StudioRoot) {$studioFiles + 2} else {0})); FieldManifest=$KitHash; SHA256=(Get-FileHash -LiteralPath $Image).Hash
    UserSteamStartup=(!$BaseOnly);PrivacyChecked=[bool]$StudioRoot
    Edition=$index.EditionId;Language='pl-PL';Index=1;WindowsVersion=[string]$index.Version
    StudioManifest=$StudioManifestSha256; IncludesGameAssets=[bool]$AssetRoot
    MinimumDiskGiB=[math]::Max(128,[int][math]::Ceiling($index.ImageSize/1GB)+36)
    ImageVersion=$(if ($StudioRoot){Get-StudioVersion18 $StudioManifestSha256})
}
