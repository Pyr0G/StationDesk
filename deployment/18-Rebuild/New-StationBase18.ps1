#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Work,
      [Parameter(Mandatory)][string]$Kit,[Parameter(Mandatory)][string]$KitHash)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){throw 'Use 64-bit Windows PowerShell 5.1.'}
foreach ($name in 'Image18','GameContent','Privacy18'){. "$PSScriptRoot\$name.ps1"}
if ($Work -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($Work) -ine $Work -or $Work.Length -gt 65 -or
    $Work.Contains('..') -or (Test-Path -LiteralPath $Work)){throw 'Use a new private NTFS work folder under a short existing path.'}
$drive=[IO.DriveInfo]::new($Work.Substring(0,3))
if ($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -ne 'NTFS' -or $drive.AvailableFreeSpace -lt 55GB){throw 'Allow 55 GiB of free space on the NTFS build volume.'}
$null=Assert-GamePath18 ([IO.Path]::GetDirectoryName($Work))
$pilot=Assert-GamePath18 $Source -File
$original='2F031332F38357A71990CAFA3D27D1BE11A1BCED0F9AD5B0C891897AD8D704C5'
$payload=Get-Payload18 $Kit $KitHash
if ([IO.FileInfo]::new($pilot).Length -ne 16249574985L -or @(Get-WindowsImage -Mounted).Count){throw 'Review the source or existing mounts first.'}
$dir="$Work\mounted";$image="$Work\Windows18.wim";$out="$Work\Clean18.wim"
$null=New-Item -ItemType Directory -Path $Work
$null=New-Item -ItemType Directory -Path $dir
[IO.File]::Copy($pilot,$image,$false)
if ((Get-FileHash -LiteralPath $image).Hash -cne $original){throw 'Unexpected Windows pilot. Stopped before mounting.'}
Write-Host 'Working copy matches the approved pilot. Mounting the copy.'
$mounted=$false
try {
    $null=Mount-WindowsImage -Path $dir -ImagePath $image -Index 1 -CheckIntegrity -ErrorAction Stop
    $mounted=$true
    Assert-Mount18 $dir $image
    Test-Reference18 $dir
    Test-Payload18 $dir $payload -AllowPilotGuide
    Write-Host 'Validating and removing only the specified lab caches on this copy.'
    $count=Clear-PilotCaches18 $dir $image
    Test-StationPrivacy18 $dir
    Test-Reference18 $dir
    Test-Payload18 $dir $payload -AllowPilotGuide
    Assert-Mount18 $dir $image
    Write-Host 'Verified the offline cache cleanup. Saving the disposable copy.'
    $null=Dismount-WindowsImage -Path $dir -Save -CheckIntegrity -ErrorAction Stop
    $mounted=$false
} finally {
    if ($mounted){
        Assert-Mount18 $dir $image
        $null=Dismount-WindowsImage -Path $dir -Discard -ErrorAction Stop
    }
}
# Export into an empty file to discard unreferenced WIM resources. The next
# step rechecks this digest and repeats the privacy checks on its own mount.
if (Test-Path -LiteralPath $out){throw 'Use a new WIM for the export.'}
Write-Host 'Exporting a fresh Windows-only base with fast compression.'
$null=Export-WindowsImage -SourceImagePath $image -SourceIndex 1 -DestinationImagePath $out -CompressionType Fast -CheckIntegrity -ErrorAction Stop
$index=Get-WindowsImage -ImagePath $out -Index 1
if (@(Get-WindowsImage -ImagePath $out).Count -ne 1 -or $index.EditionId -ne 'Professional' -or
    'pl-PL' -notin @($index.Languages)){throw 'Unexpected edition or language after export.'}
[pscustomobject]@{
    Status='Prepared intermediate';SourceSHA256=$original;Image=$out;Bytes=[IO.FileInfo]::new($out).Length
    SHA256=(Get-FileHash -LiteralPath $out).Hash;ClearedCacheFolders=$count;FieldManifest=$KitHash
    Privacy='Checked offline before export. Verify again during release assembly.'
}
