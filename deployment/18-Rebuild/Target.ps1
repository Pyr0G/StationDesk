#requires -Version 5.1
# Event18 disk policy. This file only reads supplied inventory and operator input.
# The builder replaces the 128 GiB floor with the actual image requirement.
function Assert-StationInventory {
    param([object[]]$Disks,[int]$Source)
    $numbers=@{}; $ids=@{}; $paths=@{}; $serials=@{}
    foreach ($d in $Disks) {
        $num=[string]$d.Number
        $id=([string]$d.UniqueId).Trim()
        $path=([string]$d.Path).Trim()
        $serial=([string]$d.SerialNumber).Trim()
        if ($num -cnotmatch '^(0|[1-9][0-9]{0,9})\z' -or [long]$num -gt [int]::MaxValue -or
            $numbers.ContainsKey($num) -or !$id -or $ids.ContainsKey($id) -or
            !$path -or $paths.ContainsKey($path) -or ($serial -and $serials.ContainsKey($serial))) {
            throw 'Missing or duplicate disk identity. Compare all physical disks and restart inspection.'
        }
        $numbers[$num]=$true; $ids[$id]=$true; $paths[$path]=$true
        if ($serial) {$serials[$serial]=$true}
        if ($num -ceq [string]$Source) {
            if ($d.BusType -ne 'USB') {throw 'Expected the Ventoy USB source.'}
        } elseif ($d.BusType -notin 'NVMe','SATA') {
            throw "Unexpected disk $num. Leave only the Ventoy SSD and internal NVMe or SATA disks connected."
        }
    }
    if ($Disks.Count -lt 2 -or !$numbers.ContainsKey([string]$Source)) {
        throw 'Missing Ventoy source or internal disk. Check storage drivers and connections.'
    }
}

function Get-StationInventoryStamp {
    param([object[]]$Disks,[int]$Source,[string]$Number)
    Assert-StationInventory $Disks $Source
    if ($Number -ceq [string]$Source -or $Number -cnotin @($Disks | ForEach-Object {[string]$_.Number})) {
        throw 'The chosen internal disk is missing.'
    }
    # Keep disk numbers, source and destination roles stable. Only the chosen
    # disk may acquire a new GPT and partitions while WinPE is running.
    $rows=foreach ($d in $Disks | Sort-Object {[int]$_.Number}) {
        $row=[ordered]@{}
        foreach ($k in 'Number','SerialNumber','FriendlyName','BusType','UniqueId','Path','Size','LogicalSectorSize') {
            $row[$k]=[string]$d.$k
        }
        if ([string]$d.Number -cne $Number) {
            foreach ($k in 'PartitionStyle','NumberOfPartitions','Guid','Signature') {
                if ($d.PSObject.Properties[$k]) {$row[$k]=[string]$d.$k}
            }
        }
        $row
    }
    $json=ConvertTo-Json -InputObject ([ordered]@{Source=$Source;Target=$Number;Disks=$rows}) -Compress -Depth 5
    $sha=[Security.Cryptography.SHA256]::Create()
    try {return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($json))).Replace('-','')}
    finally {$sha.Dispose()}
}

function Assert-StationInventoryStamp {
    param([object[]]$Disks,[int]$Source,[string]$Number,[string]$Expected)
    if ($Expected -cnotmatch '^[0-9A-F]{64}\z' -or
        (Get-StationInventoryStamp $Disks $Source $Number) -cne $Expected) {
        throw 'Storage changed since selection. Stop and verify the source, target and other disks.'
    }
}

function Get-StationTargetBlock {
    param($t)
    if ($t.BusType -notin 'NVMe','SATA') {return 'Not an internal NVMe or SATA disk'}
    if ($t.PartitionStyle -ne 'RAW' -or $null -eq $t.NumberOfPartitions -or $t.NumberOfPartitions -ne 0) {
        return 'Existing layout or partitions. Never erase an existing layout here.'
    }
    if ($t.IsOffline -ne $false -or $t.IsReadOnly -ne $false -or $t.IsBoot -ne $false -or
        $t.IsSystem -ne $false -or $t.HealthStatus -ne 'Healthy' -or
        @($t.OperationalStatus) -notcontains 'Online') {return 'Boot, system, offline, read-only or unhealthy disk'}
    if ($t.Size -lt 128GB -or $t.LogicalSectorSize -notin 512,4096) {
        return 'Requires at least 128 GiB and 512 or 4096 byte sectors'
    }
    $serial=([string]$t.SerialNumber).Trim()
    if ($serial -cnotmatch '^[A-Za-z0-9._ -]{5,100}\z' -or $serial -match '^[0_. -]+$|^unknown$|^none$|^default string$' -or
        [string]::IsNullOrWhiteSpace($t.FriendlyName)) {return 'Missing or invalid model or serial'}
}

function Get-StationTarget {
    param([Parameter(Mandatory)][object[]]$Disks,[Parameter(Mandatory)][int]$Source,[string]$Number)
    Assert-StationInventory $Disks $Source
    if (!$PSBoundParameters.ContainsKey('Number')) {
        if ($Disks.Count -ne 2) {throw 'Select the internal disk by number. There is no default for multiple disks.'}
        $Number=[string]($Disks | Where-Object Number -ne $Source).Number
    }
    if ($Number -cnotmatch '^(0|[1-9][0-9]{0,9})\z' -or $Number -ceq [string]$Source) {
        throw 'Select only a listed internal disk number. No disk selected.'
    }
    $target=@($Disks | Where-Object {[string]$_.Number -ceq $Number})
    if ($target.Count -ne 1) {throw 'No matching internal disk.'}
    $reason=Get-StationTargetBlock $target[0]
    if ($reason) {throw "Disk $Number is protected. $reason"}
    return $target[0]
}

function Select-StationTarget {
    param([object[]]$Disks,[int]$Source,[hashtable]$Selection)
    Assert-StationInventory $Disks $Source
    if ($Selection.Count -gt 0) {
        Assert-StationInventoryStamp $Disks $Source $Selection.Number $Selection.Stamp
        return Get-StationTarget -Disks $Disks -Source $Source -Number $Selection.Number
    }
    $eligible=@()
    foreach ($d in $Disks | Sort-Object {[int]$_.Number}) {
        $reason=Get-StationTargetBlock $d
        $state=if ($d.Number -eq $Source) {'SOURCE  Ventoy USB'}
               elseif ($reason) {"PROTECTED  $reason"}
               else {$eligible+=[string]$d.Number; 'ELIGIBLE  blank RAW'}
        Write-Host ("Disk {0}   {1}   {2:N1} GiB   {3}   {4}" -f $d.Number,$d.BusType,($d.Size/1GB),$d.PartitionStyle,$state)
        Write-Host ("  Model  {0}    Serial  {1}" -f $d.FriendlyName,$d.SerialNumber)
    }
    if (!$eligible.Count) {throw 'No eligible empty disk. Inspect the physical station. Nothing written.'}
    if ($Disks.Count -gt 2) {
        Write-Host ('Eligible disk numbers  '+($eligible -join ', '))
        $number=Read-Host 'Type the destination disk number exactly (Enter cancels)'
        if (!$number) {throw 'Selection cancelled. Nothing written.'}
    } else {$number=$eligible[0]}
    $target=Get-StationTarget -Disks $Disks -Source $Source -Number $number
    $Selection.Number=[string]$target.Number
    $Selection.Stamp=Get-StationInventoryStamp $Disks $Source $Selection.Number
    Write-Host ("Selected disk {0}   {1}   {2}   {3:N1} GiB" -f $target.Number,$target.FriendlyName,$target.SerialNumber,($target.Size/1GB)) -ForegroundColor Cyan
    Write-Host 'All other disks are excluded. Do not connect or disconnect any drive.'
    return $target
}

function Assert-StationIdentity($Original,$Current) {
    foreach ($key in 'Number','SerialNumber','FriendlyName','BusType','UniqueId','Path','Size','LogicalSectorSize') {
        if ($Original.$key -cne $Current.$key) {throw "Disk identity changed ($key). Stop."}
    }
}
function Assert-StationConsent($Target,[string]$Serial,[string]$Phrase) {
    if ($Serial.Trim() -cne $Target.SerialNumber.Trim() -or $Phrase -cne ('DEPLOY '+$Target.Number)) {
        throw 'Target confirmation failed. Nothing written.'
    }
}
