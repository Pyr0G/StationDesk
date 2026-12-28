#requires -Version 5.1
# Use the trusted builder's local output only. No WinPE entry points are run.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Kit)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest

function Get-ParsedScript([string]$Name) {
    $errors=$null
    $path=(Get-Item -LiteralPath (Join-Path $Kit $Name)).FullName
    $ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$errors)
    if ($errors.Count) {throw ($errors -join ' ')}
    return $ast
}
function Expect-Rejection([scriptblock]$Action,[string]$Message) {
    try {& $Action | Out-Null}
    catch {
        if ($_.Exception.Message -notlike "*$Message*") {throw}
        return
    }
    throw "Expected rejection with '$Message'."
}
function Get-TestFragment([string]$Code,[string[]]$Allowed) {
    $block=[scriptblock]::Create($Code)
    foreach ($node in $block.Ast.FindAll({param($n)
        $n -is [Management.Automation.Language.CommandAst] -or
        $n -is [Management.Automation.Language.InvokeMemberExpressionAst]
    },$true)) {
        if ($node -isnot [Management.Automation.Language.CommandAst] -or $node.GetCommandName() -notin $Allowed) {
            throw "Unexpected operation in read-only test fragment $node"
        }
    }
    return $block
}

$policy=Get-ParsedScript 'Target.ps1'
$deploy=Get-ParsedScript 'Deploy-Network.ps1'
$text=$deploy.Extent.Text
if ($text -cnotmatch '(?m)^\$expandedBytes=([1-9][0-9]{0,18})L\r?$') {throw 'Expected the release size.'}
$expectedExpanded=[long]$Matches[1]
if ($text -cnotmatch '(?m)^\$imageBytes=([1-9][0-9]{0,15})L\r?$') {throw 'Expected the staged WIM size.'}
$minimumBytes=[long][Math]::Max(128.0,[Math]::Ceiling(($expectedExpanded+[long]$Matches[1])/1GB)+36)*1GB
# Check the sequence through the destructive branch without invoking it.
$position=0
foreach ($anchor in @(
    'Control\MiniNT', "'X:\StationNet'", 'PEFirmwareType', 'Assert-KitFiles', '. "$PSScriptRoot\Target.ps1"',
    '-ComputerName $record.Seat', 'Remove-Item -LiteralPath $marker', 'Read-only inspection passed.',
    'Assert-StationConsent $target $serial $consent', 'StationNet.exe" reserve', 'Require ($LASTEXITCODE -eq 0)',
    'Assert-StationInventoryStamp $inventory $stamp', 'Assert-StationIdentity $target (Get-StationTarget $inventory)',
    'Assert-DriveLetters', 'Out-File -LiteralPath $started', 'Invoke-StationDiskPart @(', 'convert gpt',
    'SizeRemaining -ge ($imageBytes + $expandedBytes + 32GB)', 'Assert-SelectedVolumes',
    'StationNet.exe" receive $Server $LocalIP $Seat $wim $transport', 'Require ($LASTEXITCODE -eq 0)',
    'Close-StationRule $NetworkRule', 'Assert-TransferPath -Received', '$stream.Length -eq $imageBytes', 'Get-FileHash -InputStream $stream',
    '-ceq $ExpectedSHA256', '/Get-ImageInfo', '$images.Count -eq 1', ('$expanded -eq '+$expectedExpanded+' -and'),
    'Assert-SelectedVolumes', '/Apply-Image', '/Verify /CheckIntegrity', 'WIM apply failed',
    'Assert-SelectedVolumes', 'Assert-TransferPath -Received', '[IO.File]::Delete($wim)',
    '[IO.Directory]::Delete($transfer,$false)', 'IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE',
    'bcdboot.exe', 'reagentc.exe', 'Test-StationBoot.ps1', 'Test-AppliedStudio -FullGames',
    'Seat=$Seat;Image=$ExpectedSHA256', 'Out-File -LiteralPath $marker'
)) {
    $position=$text.IndexOf($anchor,$position,[StringComparison]::Ordinal)
    if ($position -lt 0) {throw "Missing or out-of-order installer step $anchor."}
    $position+=$anchor.Length
}

# Extract just the selection and confirmation code. Cut BEFORE the write marker,
# replace reservation with a local stub, and allow only the expected commands.
$begin=$text.IndexOf('$target=Get-StationTarget $disks')
$end=$text.IndexOf('($Seat+'' ''+$stamp) | Out-File')
$reserve='& "$PSScriptRoot\StationNet.exe" reserve $Server $LocalIP $Seat $transport'
$fragment=$text.Substring($begin,$end-$begin).Replace($reserve,'Invoke-FakeReservation $transport')
$allowed='Get-StationTarget','Get-StationInventoryStamp','Assert-DriveLetters','Require','Assert-Endpoint',
    'Format-List','Read-Host','Assert-StationConsent','Invoke-FakeReservation','Update-HostStorageCache','Get-Disk',
    'Assert-StationInventoryStamp','Assert-StationIdentity'
$safe=Get-TestFragment $fragment $allowed
foreach ($fn in $policy.EndBlock.Statements) {
    if ($fn -isnot [Management.Automation.Language.FunctionDefinitionAst]) {throw 'Expected a functions-only disk policy.'}
    . ([scriptblock]::Create($fn.Extent.Text))
}
foreach ($statement in $deploy.EndBlock.Statements) {
    if (($statement -is [Management.Automation.Language.FunctionDefinitionAst] -and $statement.Name -in 'Require','Assert-Endpoint') -or
        $statement.Extent.Text.StartsWith('$seatPattern=')) {
        . ([scriptblock]::Create($statement.Extent.Text))
    }
}
$disk=[pscustomobject]@{
    Number=0; SerialNumber='TEST-0'; Path='disk0'; UniqueId='id0'; BusType='NVMe'; FriendlyName='Test disk'
    IsOffline=$false; IsReadOnly=$false; IsBoot=$false; IsSystem=$false; Size=$minimumBytes; LogicalSectorSize=512
    HealthStatus='Healthy'; OperationalStatus=@('Online'); PartitionStyle='RAW'; NumberOfPartitions=0
}
$disks=@($disk)
Expect-Rejection {Get-StationTarget @()} 'exactly one'
Expect-Rejection {Get-StationTarget @($disk,$disk)} 'exactly one'
foreach ($change in @{
    Size=$minimumBytes-1; IsBoot=$true; IsSystem=$true; IsOffline=$true; IsReadOnly=$true; PartitionStyle='GPT'
    HealthStatus='Warning'; NumberOfPartitions=1; SerialNumber='unknown'; LogicalSectorSize=1024
}.GetEnumerator()) {
    $bad=$disk.PSObject.Copy()
    $bad.($change.Key)=$change.Value
    Expect-Rejection {Get-StationTarget @($bad)} 'protected'
}
$bad=$disk.PSObject.Copy()
$bad.BusType='USB'
Expect-Rejection {Get-StationTarget @($bad)} 'exactly one'
$changed=$disk.PSObject.Copy()
$changed.UniqueId='replacement'
$gpt=$disk.PSObject.Copy()
$gpt.PartitionStyle='GPT'
$gpt.NumberOfPartitions=4
Assert-StationInventoryStamp @($gpt) (Get-StationInventoryStamp $disks)

function Assert-DriveLetters {}
function Update-HostStorageCache {}
function Get-Disk {return $after}
function Read-Host {return $answers.Dequeue()}
function Invoke-FakeReservation([string]$Transport) {
    $trace.Add($Transport)
}
$trace=[Collections.Generic.List[string]]::new()
$answers=[Collections.Generic.Queue[string]]::new()
function Test-Selection([string]$Serial='TEST-0',[string]$Consent='DEPLOY 0') {
    $answers.Clear()
    $answers.Enqueue($Serial)
    $answers.Enqueue($Consent)
    & $safe
}
$Mode='Inspect'
$Selection=@{}
$inspection=Test-Selection
if (!($inspection -match 'Eligible RAW disk 0')) {throw 'Inspection failed.'}
if ($trace.Count -or $answers.Count -ne 2) {throw 'Inspection reached deployment.'}
if ($Selection['Stamp'] -cne (Get-StationInventoryStamp $disks)) {throw 'Inspection did not bind the disk identity.'}
$Mode='Deploy'
$Seat='PC-01'
$LocalIP='192.0.2.10'
$Server='192.0.2.1'
$Unicast=$false
$after=$disk
$LASTEXITCODE=0
$disks=@($changed)
Expect-Rejection {Test-Selection} 'Storage changed'
if ($answers.Count -ne 2) {throw 'Asked for consent after a change during the link test.'}
$disks=@($disk)
Expect-Rejection {Test-Selection 'test-0'} 'confirmation failed'
Expect-Rejection {Test-Selection 'TEST-0' 'DEPLOY 1'} 'confirmation failed'
if ($trace.Count) {throw 'Reserved before consent.'}
$LASTEXITCODE=1
Expect-Rejection {Test-Selection} 'Seat reservation failed'
$LASTEXITCODE=0
$after=$changed
Expect-Rejection {Test-Selection} 'Storage changed'
$after=$gpt
Expect-Rejection {Test-Selection} 'protected'
$after=$disk
$trace.Clear()
Test-Selection | Out-Null
$Unicast=$true
Test-Selection | Out-Null
if (($trace -join ',') -cne 'auto,tcp') {throw 'Unexpected transport selection.'}
$Seat='PC-16'
Expect-Rejection {Test-Selection} 'Invalid seat'
$Seat='PC-15'
$Server='239.1.1.1'
Expect-Rejection {Test-Selection} 'unicast IPv4'

# Run the verification gates against a tiny memory stream. No executable, drive,
# directory creation or cleanup operation is present in this fragment.
$begin=$text.IndexOf('Require ($stream.Length')
$end=$text.IndexOf('} finally {',$begin)
$fragment=$text.Substring($begin,$end-$begin).Replace('& dism.exe','Invoke-FakeDism').Replace('New-Item','New-FakeDirectory')
$checks=Get-TestFragment $fragment @('Require','Get-FileHash','Invoke-FakeDism','Get-WindowsImage',
    'Assert-KitFiles','Assert-SelectedVolumes','Get-Volume','New-FakeDirectory','Assert-TransferPath')
function Assert-KitFiles {}
function Assert-SelectedVolumes {}
function Assert-TransferPath {}
function New-FakeDirectory {}
function Get-Volume {return [pscustomobject]@{SizeRemaining=$available}}
function Get-WindowsImage {return [pscustomobject]@{ImageIndex=$imageIndex; ImageSize=$imageSize}}
function Invoke-FakeDism {$trace.Add($args[1])}
function Test-ImageGate([byte]$Value=1) {
    $stream=[IO.MemoryStream]::new([byte[]]@($Value))
    try {& $checks | Out-Null} finally {$stream.Dispose()}
}
$trace.Clear()
$target=$disk
$wim='in-memory-fixture'
$imageBytes=1
$ExpectedSHA256='4BF5122F344554C53BDE2EBB8CD2B7E3D1600AD631C385A5D7CCE23C7785459A'
$imageIndex=2
$imageSize=$expectedExpanded
$available=$imageSize+32GB-1
Expect-Rejection {Test-ImageGate 2} 'WIM verification failed'
if ($trace.Count) {throw 'Reached DISM with a bad checksum.'}
Expect-Rejection {Test-ImageGate} 'only image index 1'
$imageIndex=1
Expect-Rejection {Test-ImageGate} 'Insufficient space'
if ($trace.Contains('/Apply-Image')) {throw 'Applied an invalid image.'}
$available=$imageSize+32GB
Test-ImageGate
if ($trace[-1] -cne '/Apply-Image') {throw 'A verified image did not reach the simulated apply step.'}
'PASS installer order, synthetic single-disk policy, dry inspection, consent, reservation failures, revalidation and simulated DISM gates.'
