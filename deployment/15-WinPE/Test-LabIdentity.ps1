#requires -Version 5.1
# Synthetic records only. No disk, partition, boot, or setup commands are run.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\LabIdentity.ps1"
function Assert-Rejection([scriptblock]$Case) {
    try {& $Case | Out-Null} catch {return}
    throw 'An invalid lab identity was accepted.'
}
$sourceDisk=[guid]::NewGuid()
$sourceWindows=[guid]::NewGuid()
$temp=[IO.Path]::GetTempFileName()
try {
    foreach ($bad in '',"bad $sourceWindows","$sourceDisk $sourceDisk","$sourceDisk $sourceWindows extra",
              "$([guid]::Empty) $sourceWindows","$sourceDisk $([guid]::Empty)","$sourceWindows") {
        [IO.File]::WriteAllText($temp,$bad)
        Assert-Rejection {Read-LabSource $temp}
    }
    [IO.File]::WriteAllText($temp,"$sourceDisk $sourceWindows"+[Environment]::NewLine)
    $source=Read-LabSource $temp
} finally {
    [IO.File]::Delete($temp)
}
Assert-Rejection {Read-LabSource $temp}
$disk=[pscustomobject]@{Number=0;PartitionStyle='GPT';Size=128GB;FriendlyName='VBOX HARDDISK';Guid="{$sourceDisk}"}
$part=[pscustomobject]@{DiskNumber=0;PartitionNumber=3;DriveLetter='W';Guid="{$sourceWindows}"}
Assert-LabSource $source $disk $part
Assert-Rejection {Get-LabTargetId $source $disk $part}
$disk.Guid=[guid]::NewGuid()
Assert-Rejection {Assert-LabSource $source $disk $part}
Assert-Rejection {Get-LabTargetId $source $disk $part}
$part.Guid=[guid]::NewGuid()
$original=Get-LabTargetId $source $disk $part
if ($original -ne "$($disk.Guid) $($part.Guid)") {throw 'Expected both target IDs in the marker.'}
$disk.Guid=$sourceDisk
Assert-Rejection {Assert-LabSource $source $disk $part}
Assert-Rejection {Get-LabTargetId $source $disk $part}
$disk.Guid=[guid]::NewGuid()
if ($original -eq (Get-LabTargetId $source $disk $part)) {throw 'Disk substitution was missed.'}
$part.PartitionNumber=2
Assert-Rejection {Get-LabTargetId $source $disk $part}
$part.PartitionNumber=3
$part.DiskNumber=1
Assert-Rejection {Get-LabTargetId $source $disk $part}
$part.DiskNumber=0
$part.Guid=$null
Assert-Rejection {Get-LabTargetId $source $disk $part}
'PASS Offline source record and target identity checks'
