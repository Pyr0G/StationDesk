#requires -Version 5.1
# Network WinPE has no data disk. Exactly one physical disk must remain visible
# from selection until the last account check. Only its layout may change.
# Stage18 eligibility
# Stage18 identity

function Assert-StationInventory([object[]]$Disks) {
    if ($Disks.Count -ne 1 -or $Disks[0].BusType -notin 'NVMe','SATA') {
        throw 'Expected exactly one internal NVMe or SATA disk. Disconnect all other drives before inspection.'
    }
    $disk=$Disks[0]
    if ([string]$disk.Number -cnotmatch '^(0|[1-9][0-9]{0,9})\z' -or [long]$disk.Number -gt [int]::MaxValue -or
        [string]::IsNullOrWhiteSpace($disk.UniqueId) -or [string]::IsNullOrWhiteSpace($disk.Path)) {
        throw 'Missing or invalid disk identity.'
    }
}

function Get-StationTarget([object[]]$Disks) {
    Assert-StationInventory $Disks
    $reason=Get-StationTargetBlock $Disks[0]
    if ($reason) {throw "Disk $($Disks[0].Number) is protected. $reason"}
    return $Disks[0]
}

function Get-StationInventoryStamp([object[]]$Disks) {
    Assert-StationInventory $Disks
    $row=[ordered]@{}
    foreach ($key in 'Number','SerialNumber','FriendlyName','BusType','UniqueId','Path','Size','LogicalSectorSize') {
        $row[$key]=[string]$Disks[0].$key
    }
    $json=ConvertTo-Json -InputObject $row -Compress
    $sha=[Security.Cryptography.SHA256]::Create()
    try {return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($json))).Replace('-','')}
    finally {$sha.Dispose()}
}

function Assert-StationInventoryStamp([object[]]$Disks,[string]$Expected) {
    if ($Expected -cnotmatch '^[0-9A-F]{64}\z' -or (Get-StationInventoryStamp $Disks) -cne $Expected) {
        throw 'Storage changed since selection. Stop and verify the target.'
    }
}
