#requires -Version 5.1
# Optional additive copy. With no -Copy this only checks the kit and the existing key.
[CmdletBinding()]
param([Parameter(Mandatory)][ValidatePattern('^[A-Za-z]$')][string]$DriveLetter,
    [switch]$Copy)
$ErrorActionPreference='Stop'
$media=& "$PSScriptRoot\Send.ps1" -CheckOnly
$DriveLetter=$DriveLetter.ToUpperInvariant()
$root=$DriveLetter+':\'
$name='StationNet'
$destination=Join-Path $root $name
$source=Join-Path $PSScriptRoot 'StationNet'
function Assert-StationBootKey {
    $part=Get-Partition -DriveLetter $DriveLetter
    $disk=$part | Get-Disk
    $vol=Get-Volume -DriveLetter $DriveLetter
    if ($disk.BusType -ne 'USB' -or $disk.IsBoot -or $disk.IsSystem -or $disk.IsReadOnly -or
        $disk.HealthStatus -ne 'Healthy' -or $vol.FileSystem -ne 'FAT32' -or
        $vol.HealthStatus -ne 'Healthy' -or $vol.SizeRemaining -lt 4MB -or
        !(Test-Path -LiteralPath ($root+'EFI\Boot\bootx64.efi') -PathType Leaf)) {
        throw 'Choose the existing healthy native WinPE USB partition.'
    }
    if (Test-Path -LiteralPath $destination) {throw "$name already exists. No overwrite permitted."}
    return ($disk.UniqueId+'|'+$part.DiskNumber+'|'+$part.PartitionNumber+'|'+$vol.UniqueId)
}
$identity=Assert-StationBootKey
$boot=(Get-FileHash -LiteralPath ($root+'sources\boot.wim') -Algorithm SHA256).Hash
if ($boot -cne $media.BootSHA256) {
    throw 'The USB boot image differs from the verified native WinPE key.'
}
$files=@(Get-ChildItem -LiteralPath $source -Force)
if ($files.Count -ne 11) {throw 'Unexpected kit contents.'}
foreach ($file in $files) {
    if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected kit path.'
    }
}
if ($identity -cne (Assert-StationBootKey)) {throw 'USB identity changed. Stop.'}
if (!$Copy) {
    Write-Host "PASS verified native boot image and kit. No changes. Use -Copy to add $destination."
    return
}
$null=New-Item -ItemType Directory -Path $destination
foreach ($file in $files) {
    $out=Join-Path $destination $file.Name
    [IO.File]::Copy($file.FullName,$out,$false)
    if ((Get-FileHash -LiteralPath $out).Hash -cne (Get-FileHash -LiteralPath $file.FullName).Hash) {
        throw "Incomplete copy of $($file.Name). Do not use this key."
    }
}
Write-Host "PASS copied and verified $destination. Keep the key private. Eject it safely."
