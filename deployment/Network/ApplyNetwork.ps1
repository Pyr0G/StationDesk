#requires -Version 5.1
# The verified WinPE launcher runs Inspect and authenticates a probe before Deploy.
[CmdletBinding()]
param(
    [ValidateSet('Inspect','Deploy','Accounts')][string]$Mode='Inspect',
    [string]$Server, [string]$LocalIP, [string]$Seat, [switch]$Unicast,
    [hashtable]$Selection, [hashtable]$NetworkRule
)
throw 'Template only. Build the network kit first.'
# Stage18 initialization
$started='X:\Windows\Temp\StationNet.started'
$seatPattern='^PC-(?:0[1-9]|1[0-5])\z'
$transfer='W:\StationDesk-Transfer'
$wim='W:\StationDesk-Transfer\Windows18.wim'
# Stage18 media

function Assert-KitFiles {
    # The launcher checks the entire kit. Recheck the scripts and data used
    # by the installer here and after the long image transfer and application.
    $pins=@{
        # Stage18 pins
    }
    foreach ($name in $pins.Keys) {
        $file=Get-Item -LiteralPath "$PSScriptRoot\$name" -Force
        Require (!$file.PSIsContainer -and !($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ceq $pins[$name]) "Invalid kit file $name."
    }
}
function Assert-TransferPath([switch]$Received) {
    $dir=Get-Item -LiteralPath $transfer -Force
    Require ($dir.PSIsContainer -and !($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected transfer directory.'
    $items=@(Get-ChildItem -LiteralPath $transfer -Force)
    if (!$Received) {
        Require ($items.Count -eq 0) 'Transfer directory must be empty.'
        return
    }
    Require ($items.Count -eq 1 -and $items[0].FullName -ieq $wim -and !$items[0].PSIsContainer -and
        !($items[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -and
        $items[0].Length -eq $imageBytes) 'Unexpected transfer file or WIM length.'
}
function Assert-DriveLetters {
    # Stage18 letters
}
function Assert-Endpoint([string]$Address) {
    $ip=[Net.IPAddress]::None
    Require ([Net.IPAddress]::TryParse($Address,[ref]$ip) -and $ip.AddressFamily -eq 'InterNetwork' -and
        $ip.ToString() -ceq $Address -and $ip.GetAddressBytes()[0] -gt 0 -and $ip.GetAddressBytes()[0] -lt 224 -and
        ![Net.IPAddress]::IsLoopback($ip)) 'Expected a unicast IPv4 address.'
}

# Stage18 diskpart and WinPE
Require ($env:SystemRoot -ieq 'X:\Windows' -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64' -and
    $PSScriptRoot -ieq 'X:\StationNet' -and
    !((Get-Item -LiteralPath $PSScriptRoot -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Use the trusted WinPE RAM kit.'
# Stage18 firmware
Assert-KitFiles
. "$PSScriptRoot\Target.ps1"
$disks=@(Get-Disk)
$disks | Format-List Number,FriendlyName,SerialNumber,BusType,PartitionStyle,Size,HealthStatus,IsBoot,IsSystem

# Stage18 installed client and game checks
if ($Mode -eq 'Accounts') {
    Require ((Test-Path -LiteralPath $marker -PathType Leaf) -and (Test-Path -LiteralPath $started -PathType Leaf)) 'No successful network deployment in this session.'
    $record=Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
    Require ($record.Seat -cmatch $seatPattern -and
        (Get-Content -LiteralPath $started -Raw).Trim() -ceq ($record.Seat+' '+$record.Inventory)) 'Invalid deployment record.'
    Assert-StationInventoryStamp $disks $record.Inventory
    $target=$disks[0]
    Require ($record.Number -ceq [string]$target.Number -and $target.HealthStatus -eq 'Healthy' -and
        !$target.IsBoot -and !$target.IsSystem -and !$target.IsOffline -and !$target.IsReadOnly -and
        $target.PartitionStyle -eq 'GPT' -and $target.NumberOfPartitions -eq 4 -and $record.Image -ceq $ExpectedSHA256 -and
        $record.Disk -ceq $target.UniqueId -and $record.Serial -ceq $target.SerialNumber -and
        $record.Guid -eq $target.Guid) 'The applied disk changed.'
    function Assert-AccountDestination {
        Assert-StationInventoryStamp @(Get-Disk) $record.Inventory
        $volume=Get-Partition -DriveLetter W
        $accountDisk=$volume | Get-Disk
        Assert-StationIdentity $target $accountDisk
        Require ($volume.PartitionNumber -eq 3 -and [guid]$volume.Guid -eq [guid]$record.Partition -and
            [guid]$accountDisk.Guid -eq [guid]$record.Guid) 'The Windows volume changed during account setup.'
    }
    Assert-AccountDestination
    Test-AppliedStudio
    Assert-AccountDestination
    & "$PSScriptRoot\10-Accounts.ps1" -WindowsDrive W: -ComputerName $record.Seat
    Assert-AccountDestination
    Remove-Item -LiteralPath $marker -Force
    'After Staged and verified, run wpeutil shutdown. Boot the internal disk next.'
    return
}
Require (!(Test-Path -LiteralPath $marker) -and !(Test-Path -LiteralPath $started)) 'A deployment has already started in this session.'
$target=Get-StationTarget $disks
if ($Mode -eq 'Deploy' -and $null -ne $Selection) {
    Assert-StationInventoryStamp $disks $Selection['Stamp']
}
$stamp=Get-StationInventoryStamp $disks
$number=$target.Number
Assert-DriveLetters
if ($Mode -eq 'Inspect') {
    if ($null -ne $Selection) {$Selection['Stamp']=$stamp}
    "Eligible RAW disk $number. Compare its model, size and full serial with the physical inventory."
    'Read-only inspection passed. Deployment partitions the disk BEFORE transferring and checking the WIM.'
    return
}
Require ($Mode -eq 'Deploy' -and $Seat -cmatch $seatPattern -and $Server -ne $LocalIP) 'Invalid seat or network parameters.'
Assert-Endpoint $Server
Assert-Endpoint $LocalIP
$transport=if ($Unicast) {'tcp'} else {'auto'}
"Seat $Seat receives Windows18.wim from $Server via $LocalIP ($transport) after partitioning."
'If transfer or verification fails, stop and quarantine this station. Do not boot or retry.'
# Stage18 local consent
& "$PSScriptRoot\StationNet.exe" reserve $Server $LocalIP $Seat $transport
Require ($LASTEXITCODE -eq 0) 'Seat reservation failed. Nothing written.'
Update-HostStorageCache
$inventory=@(Get-Disk)
Assert-StationInventoryStamp $inventory $stamp
Assert-StationIdentity $target (Get-StationTarget $inventory)
Assert-DriveLetters
($Seat+' '+$stamp) | Out-File -LiteralPath $started -Encoding ascii -NoClobber
# Stage18 partition layout
Require ((Get-Volume -DriveLetter W).SizeRemaining -ge ($imageBytes + $expandedBytes + 32GB)) 'Insufficient space for WIM staging and installation.'
# Stage18 volume checks
$null=New-Item -ItemType Directory -Path $transfer
Assert-TransferPath
& "$PSScriptRoot\StationNet.exe" receive $Server $LocalIP $Seat $wim $transport
Require ($LASTEXITCODE -eq 0) 'Image transfer failed. Stop and quarantine this station.'
if ($NetworkRule) {
    # Release the menu's data rule before local verification and DISM. If
    # cleanup fails, finish the disk safely and retry in the menu's finally.
    try {Close-StationRule $NetworkRule} catch {Write-Warning $_.Exception.Message}
}
Assert-SelectedVolumes
Assert-TransferPath -Received

# Prevent modification or replacement of the verified WIM through DISM.
$stream=[IO.File]::Open($wim,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
try {
    'Reading and checking the entire Windows image before application.'
    Require ($stream.Length -eq $imageBytes -and
        (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ceq $ExpectedSHA256) 'WIM verification failed. Do not boot.'
    # Stage18 image info
    Assert-KitFiles
    Assert-SelectedVolumes
    Require ((Get-Volume -DriveLetter W).SizeRemaining -ge ($expanded + 32GB)) 'Insufficient space on Windows partition.'
    # Stage18 apply
    Assert-SelectedVolumes
    Assert-TransferPath -Received
} finally {
    $stream.Dispose()
}
# The path contains exactly the verified WIM. Never clean partial transfers
# or recurse into anything that appeared during image application.
[IO.File]::Delete($wim)
[IO.Directory]::Delete($transfer,$false)
Assert-KitFiles
# Stage18 post-apply checks and boot
@{Inventory=$stamp;Number=[string]$number;Partition=$id.ToString();Disk=$applied.UniqueId;Serial=$applied.SerialNumber;Guid=$applied.Guid;
  Seat=$Seat;Image=$ExpectedSHA256} | ConvertTo-Json -Compress | Out-File -LiteralPath $marker -Encoding ascii -NoClobber
"PASS Deployment verified for $Seat. Keep WinPE running and run Accounts now."
