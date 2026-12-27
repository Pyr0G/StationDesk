#requires -Version 5.1
# Private source IDs come from the offline GPT verification, never from a guest's scan.
function New-LabIdentity([guid]$DiskId,[guid]$PartitionId) {
    $invalid=@([guid]::Empty,[guid]'ffffffff-ffff-ffff-ffff-ffffffffffff')
    if ($DiskId -in $invalid -or $PartitionId -in $invalid -or $DiskId -eq $PartitionId) {
        throw 'Missing or conflicting GPT identifiers.'
    }
    return [pscustomobject]@{Disk=$DiskId;Partition=$PartitionId}
}
function Read-LabSource([string]$Path) {
    $text=[IO.File]::ReadAllText($Path)
    if ($text -notmatch '\A([a-f0-9-]{36}) ([a-f0-9-]{36})(?:\r?\n)?\z') {
        throw 'Invalid Stage 14 source record.'
    }
    New-LabIdentity ([guid]::ParseExact($Matches[1],'D')) ([guid]::ParseExact($Matches[2],'D'))
}
function Assert-LabSource($Source,$Disk,$Partition) {
    $actual=New-LabIdentity $Disk.Guid $Partition.Guid
    if ($Disk.Number -ne $Partition.DiskNumber -or $Partition.PartitionNumber -ne 3 -or
        $actual.Disk -ne $Source.Disk -or $actual.Partition -ne $Source.Partition) {
        throw 'Disk or Windows partition does not match the sealed clone.'
    }
}
function Get-LabTargetId($Source,$Disk,$Partition) {
    $target=New-LabIdentity $Disk.Guid $Partition.Guid
    if (!$Source.Disk -or !$Source.Partition -or $Disk.PartitionStyle -ne 'GPT' -or
        $Disk.Size -ne 128GB -or $Disk.FriendlyName -notlike '*VBOX*' -or
        $Disk.Number -ne $Partition.DiskNumber -or $Partition.PartitionNumber -ne 3 -or
        $Partition.DriveLetter -ne 'W' -or $target.Disk -in $Source.Disk,$Source.Partition -or
        $target.Partition -in $Source.Disk,$Source.Partition) {
        throw 'Expected a separate newly applied VirtualBox disk and Windows partition.'
    }
    return "$($target.Disk) $($target.Partition)"
}
