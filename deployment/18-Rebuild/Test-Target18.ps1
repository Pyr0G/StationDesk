#Requires -Version 5.1
# Synthetic records only. Load the selection library, never the deployment entry points.
[CmdletBinding()]
param(
    [string]$TargetScript,
    [ValidateRange(128, 1048576)][int]$MinimumGiB = 128
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (!$TargetScript) {$TargetScript=Join-Path $PSScriptRoot 'Target.ps1'}
. $TargetScript

function New-TestDisk18([int]$Number, [string]$Bus = 'NVMe', [string]$Style = 'RAW') {
    [pscustomobject]@{
        Number = $Number; FriendlyName = 'Sample SSD'; BusType = $Bus
        SerialNumber = "SS-$Number-AB12"; UniqueId = "id-$Number"; Path = "path-$Number"
        IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false
        HealthStatus = 'Healthy'; OperationalStatus = @('Online')
        Size = $MinimumGiB * 1GB; LogicalSectorSize = 512
        PartitionStyle = $Style; NumberOfPartitions = $(if ($Style -eq 'RAW') {0} else {2})
        Guid = $(if ($Style -eq 'GPT') {[guid]::NewGuid()} else {[guid]::Empty})
    }
}
function Expect-Rejection18([string]$Case, [scriptblock]$Action) {
    try { & $Action | Out-Null }
    catch {
        if ($_.Exception -is [Management.Automation.CommandNotFoundException]) { throw }
        return
    }
    throw "Accepted an unsafe selection or confirmation: $Case"
}
function Get-TestStamp18([object[]]$Items, [string]$Selected = '7') {
    $stamp = Get-StationInventoryStamp -Disks $Items -Source 3 -Number $Selected
    if ($stamp -isnot [string] -or !$stamp.Trim()) { throw 'Expected a single, nonempty inventory stamp.' }
    return $stamp
}

$media = New-TestDisk18 3 USB GPT
$zero = New-TestDisk18 0
$chosen = New-TestDisk18 7
$data = New-TestDisk18 5 SATA GPT
$all = @($zero, $media, $data, $chosen)
$before = ConvertTo-Json -InputObject $all -Depth 5 -Compress

# A sole blank disk works as before. Multiple internals always need a choice,
# even when only one is eligible. Disk zero must be selectable explicitly.
if ((Get-StationTarget -Disks @($media, $chosen) -Source 3).Number -ne 7) { throw 'Single drive selection failed.' }
Expect-Rejection18 'multiple blank disks' { Get-StationTarget -Disks $all -Source 3 }
Expect-Rejection18 'one blank, one in use' { Get-StationTarget -Disks @($media, $data, $chosen) -Source 3 }
foreach ($number in '0', '7') {
    $result = Get-StationTarget -Disks $all -Source 3 -Number $number
    if ($result.Number -ne [int]$number -or $result.SerialNumber -cne "SS-$number-AB12") { throw "Wrong SSD for $number." }
    Assert-StationConsent $result "SS-$number-AB12" "DEPLOY $number"
}
$sata = New-TestDisk18 8 SATA
$sata.LogicalSectorSize = 4096
if ((Get-StationTarget -Disks ($all + $sata) -Source 3 -Number '8').Number -ne 8) { throw '4K SATA target rejected.' }
foreach ($bad in '', ' ', '07', '+7', '-1', '7.0', '7x', '4294967296', '1', '3', '5') {
    Expect-Rejection18 "invalid or protected disk '$bad'" { Get-StationTarget -Disks $all -Source 3 -Number $bad }
}
Expect-Rejection18 'absent USB' { Get-StationTarget -Disks @($zero,$chosen) -Source 3 -Number '7' }
Expect-Rejection18 'wrong source role' { Get-StationTarget -Disks $all -Source 0 -Number '7' }
foreach ($bus in 'USB', 'RAID', 'Unknown') {
    $other = New-TestDisk18 9 $bus GPT
    Expect-Rejection18 "extra $bus device" { Get-StationTarget -Disks ($all + $other) -Source 3 -Number '7' }
}
foreach ($field in 'Number','SerialNumber','UniqueId','Path') {
    $peer = New-TestDisk18 6 SATA GPT
    $peer.$field = $chosen.$field
    Expect-Rejection18 "duplicate peer $field" { Get-StationTarget -Disks ($all + $peer) -Source 3 -Number '7' }
}
$peer = New-TestDisk18 6 SATA GPT
$peer.SerialNumber = '  ss-7-ab12  '
Expect-Rejection18 'equivalent serial' { Get-StationTarget -Disks ($all + $peer) -Source 3 -Number '7' }
$badFields = @{
    IsBoot = $true; IsSystem = $true; IsOffline = $true; IsReadOnly = $true
    Size = $chosen.Size - 1; PartitionStyle = 'MBR'; NumberOfPartitions = 1
    HealthStatus = 'Warning'; OperationalStatus = @('Offline'); LogicalSectorSize = 1024
    SerialNumber = 'unknown'; UniqueId = ''; Path = ''
}
foreach ($field in $badFields.Keys) {
    $invalid = New-TestDisk18 7
    $invalid.$field = $badFields[$field]
    Expect-Rejection18 "ineligible $field" { Get-StationTarget -Disks @($media,$zero,$invalid) -Source 3 -Number '7' }
}
Expect-Rejection18 'other internal serial' { Assert-StationConsent $chosen $zero.SerialNumber 'DEPLOY 7' }
Expect-Rejection18 'wrong disk number' { Assert-StationConsent $chosen $chosen.SerialNumber 'DEPLOY 0' }
Expect-Rejection18 'serial case change' { Assert-StationConsent $chosen 'ss-7-ab12' 'DEPLOY 7' }
Expect-Rejection18 'approval case change' { Assert-StationConsent $chosen $chosen.SerialNumber 'deploy 7' }

# Inventory must bind the selected role and other devices through Accounts.
$stamp = Get-TestStamp18 $all
if ($stamp -cne (Get-TestStamp18 @($chosen,$media,$zero,$data))) { throw 'Reordering changed the inventory.' }
if ($stamp -ceq (Get-TestStamp18 $all '0')) { throw 'Choice of target was lost.' }
if ($stamp -ceq (Get-TestStamp18 ($all + $sata))) { throw 'Added disk went unnoticed.' }
if ($stamp -ceq (Get-TestStamp18 @($zero,$chosen,$media))) { throw 'Removed disk went unnoticed.' }
$applied = New-TestDisk18 7 NVMe GPT
$applied.NumberOfPartitions = 4
Assert-StationIdentity $chosen $applied
if ($stamp -cne (Get-TestStamp18 @($zero,$media,$data,$applied))) { throw 'Expected RAW to GPT transition was rejected.' }
Assert-StationInventoryStamp @($zero,$media,$data,$applied) 3 '7' $stamp
Expect-Rejection18 'wrong target role' { Assert-StationInventoryStamp $all 3 '0' $stamp }
Expect-Rejection18 'invalid continuity marker' { Assert-StationInventoryStamp $all 3 '7' '' }
foreach ($device in $media,$data,$chosen) {
    $fields = @('Number','SerialNumber','UniqueId','Path','Size','FriendlyName','LogicalSectorSize')
    if ($device.Number -eq 5) { $fields += 'PartitionStyle','NumberOfPartitions' }
    foreach ($field in $fields) {
        $copy = $device.PSObject.Copy()
        $copy.$field = switch ($field) {
            Number { 9 }
            Size { $device.Size + 1GB }
            LogicalSectorSize { 4096 }
            NumberOfPartitions { 3 }
            PartitionStyle { 'MBR' }
            default { 'different-9012' }
        }
        if ($field -notin 'PartitionStyle','NumberOfPartitions') {
            Expect-Rejection18 "identity $field on $($device.Number)" { Assert-StationIdentity $device $copy }
        }
        # Changing a role's number also invalidates the supplied source/target.
        if ($field -eq 'Number' -and $device.Number -in 3,7) { continue }
        $changed = @($all | Where-Object Number -ne $device.Number) + $copy
        if ($stamp -ceq (Get-TestStamp18 $changed)) { throw "Changed $field on disk $($device.Number) went unnoticed." }
    }
}
# Shadow the console prompt only inside this fixture. A missing or unexpected
# prompt fails the test, including any re-prompt when rechecking Inspect.
function Test-GuidedChoice18 {
    $answers = [Collections.Generic.Queue[string]]::new()
    function Read-Host([string]$Prompt) { return $answers.Dequeue() }
    $choice = @{}
    $single = Select-StationTarget @($media,$chosen) 3 $choice
    if ($single.Number -ne 7 -or $choice.Number -cne '7') { throw 'Single drive was not recorded.' }
    foreach ($answer in '', '3', '5', '7x') {
        $choice = @{}
        $answers.Enqueue($answer)
        Expect-Rejection18 "prompt answer '$answer'" { Select-StationTarget $all 3 $choice }
        if ($choice.Count -or $answers.Count) { throw 'Invalid answer left a selection or skipped the prompt.' }
    }
    foreach ($answer in '0','7') {
        $choice = @{}
        $answers.Enqueue($answer)
        $inspect = Select-StationTarget $all 3 $choice
        $deploy = Select-StationTarget @($data,$chosen,$media,$zero) 3 $choice
        if ($answers.Count -or $choice.Number -cne $answer -or $inspect.Number -ne [int]$answer -or
            $deploy.Number -ne $inspect.Number -or $choice.Stamp -cne (Get-TestStamp18 $all $answer)) {
            throw 'The guided selection did not persist across inspection and deployment.'
        }
        $answers.Enqueue('7')
        Expect-Rejection18 'device added after inspection' { Select-StationTarget ($all + $sata) 3 $choice }
        Expect-Rejection18 'device removed after inspection' { Select-StationTarget @($media,$chosen) 3 $choice }
        if ($answers.Count -ne 1) { throw 'Unexpected selection prompt after an inventory change.' }
        $answers.Clear()
    }
}
Test-GuidedChoice18 6>$null
if ($before -cne (ConvertTo-Json -InputObject $all -Depth 5 -Compress)) { throw 'A synthetic record was modified.' }
"PASS Event18 multi-disk selection, preservation, consent and inventory continuity ($MinimumGiB GiB)."
