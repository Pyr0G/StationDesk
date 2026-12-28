#requires -Version 5.1
# Simulated USB and laptop using temporary files. No real device queries or USB writes.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\NetworkRunner.ps1"
. "$PSScriptRoot\NetworkUsb.ps1"
$ui=@{Server=$true;Demo=$false;NetworkDesk=@{Process=$null}}
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work=Join-Path $temp ('StationDesk.USB.'+[guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $work) {throw 'Temporary folder collision.'}
$usb="$work\boot\"
$target=$usb+'StationNet'
$batch="$work\Private kit"
$store="$work\Local\StationDesk"
$disk=@{Number=8;FriendlyName='Example key';BusType='USB';UniqueId='disk-a';HealthStatus='Healthy'
        IsSystem=$false;IsBoot=$false;IsReadOnly=$false;IsOffline=$false}
$part=@{DriveLetter='T';PartitionNumber=1;DiskNumber=8;Offset=1024;Size=30GB;IsHidden=$false
        IsSystem=$false;IsBoot=$false;IsReadOnly=$false;IsOffline=$false}
$volume=@{DriveLetter='T';DriveType='Removable';FileSystem='FAT32';FileSystemLabel='WinPE';UniqueId='volume-a'
          Size=30GB;SizeRemaining=29GB;HealthStatus='Healthy'}
function Get-Volume {param($DriveLetter) $volume}
function Get-Partition {param($DriveLetter) $part}
function Get-Disk {param($Number) $disk}
function Get-NetworkStoreRoot4 {$store}
function Get-NetworkUsbRoot4([string]$Letter) {
    if ($Letter -cne 'T') {throw 'Only simulated media are permitted.'}
    $usb
}
$digest=(Get-Command Get-NetworkDigest4).ScriptBlock
$bootOk=$true
function Get-NetworkDigest4([string]$Path) {
    if ($Path -ceq ($usb+'sources\boot.wim') -and $bootOk) {
        return ('B'*64)
    }
    & $digest $Path
}
$move=(Get-Command Move-NetworkUsbFolder4).ScriptBlock
$failMove=$false
function Move-NetworkUsbFolder4([string]$Root,[string]$From,[string]$To) {
    if ($Root -cne $usb) {throw 'Unexpected media root.'}
    if ($failMove -and $From -like '*.stage-*') {throw 'Simulated rename failure.'}
    & $move $Root $From $To
}
function Write-FixtureKit4([string]$Id,[string]$Receiver="$batch\StationNet",[string]$Version='v4') {
    $rows=foreach ($name in Get-NetworkPayloadNames4) {
        $body=if ($name -ceq 'Deploy-Network.ps1') {
            '# StationNet-Media-v1 65536 '+('A'*64)+' '+('B'*64)
        } elseif ($name -eq 'Menu.ps1') {"# StationNet receiver | multicast-2g-$Version"} else {$Id*32}
        [IO.File]::WriteAllText("$Receiver\$name",$body)
        (Get-NetworkDigest4 "$Receiver\$name")+'  '+$name
    }
    [IO.File]::WriteAllLines("$Receiver\Kit.sha256",[string[]]$rows,[Text.Encoding]::ASCII)
    $pin=Get-NetworkDigest4 "$Receiver\Kit.sha256"
    if ($Receiver -ceq "$batch\StationNet") {[IO.File]::WriteAllText("$batch\Kit.pin",$pin)}
    return $pin
}
function Expect-UsbRefusal4([scriptblock]$Test,[string]$Match) {
    try {$null=& $Test}
    catch {
        if ($_.Exception.Message -notlike "*$Match*" -or $_.Exception.Data['StationNetExistingPin']) {throw}
        return
    }
    throw "Accepted USB action expected to fail with $Match."
}
try {
    foreach ($path in ($usb+'EFI\Boot'),($usb+'sources'),"$batch\StationNet","$work\Local") {
        $null=[IO.Directory]::CreateDirectory($path)
    }
    [IO.File]::WriteAllText(($usb+'sources\boot.wim'),'boot fixture')
    if (Get-NetworkUsbTargets4) {throw 'Missing EFI loader accepted.'}
    [IO.File]::WriteAllText(($usb+'EFI\Boot\bootx64.efi'),'EFI fixture')
    $targets=@(Get-NetworkUsbTargets4)
    if ($targets.Count -ne 1 -or $targets[0].Letter -cne 'T' -or
        $targets[0].Name -notlike 'T:*WinPE*Example key*GiB' -or !$targets[0].Identity) {
        throw 'Missing fixture key.'
    }
    foreach ($test in @($volume,'DriveType','Fixed'),@($volume,'FileSystem','exFAT'),
        @($volume,'FileSystemLabel','Ventoy'),@($volume,'FileSystemLabel','VTOYEFI'),
        @($volume,'HealthStatus','Warning'),@($volume,'SizeRemaining',1MB),
        @($disk,'IsBoot',$true),@($disk,'IsSystem',$true),@($disk,'IsReadOnly',$true),
        @($disk,'BusType','NVMe'),@($disk,'HealthStatus','Unhealthy'),@($part,'IsHidden',$true),
        @($part,'IsReadOnly',$true),@($part,'IsOffline',$true)) {
        $previous=$test[0][$test[1]]
        $test[0][$test[1]]=$test[2]
        if (Get-NetworkUsbTargets4) {throw "Unsafe target offered for $($test[1])."}
        $test[0][$test[1]]=$previous
    }
    $first=Write-FixtureKit4 'A'
    $params=@{Batch=$batch;Pin=$first;Letter='T';Identity=$targets[0].Identity}
    $ui.Demo=$true
    Expect-UsbRefusal4 {Export-NetworkKit4 @params} 'live StationDesk'
    $ui.Demo=$false
    $ui.NetworkDesk.Process='running'
    Expect-UsbRefusal4 {Export-NetworkKit4 @params} 'sender to exit'
    $ui.NetworkDesk.Process=$null
    $disk.UniqueId='disk-b'
    Expect-UsbRefusal4 {Export-NetworkKit4 @params} 'missing or changed'
    $disk.UniqueId='disk-a'
    $bootOk=$false
    Expect-UsbRefusal4 {Export-NetworkKit4 @params} 'boot image differs'
    $bootOk=$true
    $params.Pin='X'*64
    Expect-UsbRefusal4 {Export-NetworkKit4 @params} 'selected kit changed'
    $params.Pin=$first
    if (Test-Path -LiteralPath $target) {throw 'Refused operations wrote files.'}
    $failMove=$true
    Expect-UsbRefusal4 {Export-NetworkKit4 @params} 'Simulated rename failure'
    $failMove=$false
    if (@(Get-ChildItem -LiteralPath $usb -Filter 'StationNet*').Count) {throw 'Staging not removed.'}
    if ((Export-NetworkKit4 @params) -notlike 'Copied and verified*') {throw 'Initial copy failed.'}
    [IO.File]::SetLastWriteTimeUtc("$target\session.key",[datetime]'2020-01-01')
    $timestamp=[IO.File]::GetLastWriteTimeUtc("$target\session.key")
    if ((Export-NetworkKit4 @params) -notlike '*No files changed*' -or
        [IO.File]::GetLastWriteTimeUtc("$target\session.key") -ne $timestamp) {throw 'Unexpected rewrite.'}
    $second=Write-FixtureKit4 'B'
    $params.Pin=$second
    $previousPin=$null
    try {$null=Export-NetworkKit4 @params} catch {
        if ($_.Exception -isnot [InvalidOperationException]) {throw}
        $previousPin=$_.Exception.Data['StationNetExistingPin']
    }
    if ($previousPin -cne $first -or [IO.Directory]::Exists($store)) {throw 'Replacement review failed.'}
    Expect-UsbRefusal4 {Export-NetworkKit4 @params -Replace -ExistingPin $second} 'changed after review'
    [IO.File]::WriteAllText("$target\unknown.txt",'leave alone')
    Expect-UsbRefusal4 {Export-NetworkKit4 @params -Replace -ExistingPin $first} 'eleven files'
    [IO.File]::Delete("$target\unknown.txt")
    [IO.File]::WriteAllText("$target\session.key",('Q'*32))
    Expect-UsbRefusal4 {Export-NetworkKit4 @params -Replace -ExistingPin $first} 'Receiver kit changed'
    [IO.File]::WriteAllText("$target\session.key",('A'*32))
    $failMove=$true
    Expect-UsbRefusal4 {Export-NetworkKit4 @params -Replace -ExistingPin $first} 'Simulated rename failure'
    $null=Get-NetworkUsbHashes4 $target $first
    $failMove=$false
    $message=Export-NetworkKit4 @params -Replace -ExistingPin $first
    if ($message -notlike '*Previous kit saved*') {throw 'No backup location reported.'}
    $null=Get-NetworkUsbHashes4 $target $second
    $backups=@(Get-ChildItem -LiteralPath "$store\NetworkDeployment\UsbBackups" -Directory)
    if ($backups.Count -ne 2) {throw 'Missing replacement backup.'}
    foreach ($item in $backups) {
        if ((Get-NetworkKit4 $item.FullName).Pin -cne $first) {throw 'Wrong backup.'}
    }
    # A complete v3 kit is valid backup data, but cannot be used for a v4 deployment.
    $legacy=Write-FixtureKit4 'C' -Receiver $target -Version v3
    $previousPin=$null
    try {$null=Export-NetworkKit4 @params} catch {
        $previousPin=$_.Exception.Data['StationNetExistingPin']
        if ($previousPin -cne $legacy) {throw}
    }
    if (!$previousPin) {throw 'Replaced a v3 kit without confirmation.'}
    $null=Get-NetworkUsbHashes4 $target $legacy
    $null=Export-NetworkKit4 @params -Replace -ExistingPin $previousPin
    $null=Get-NetworkUsbHashes4 $target $second
    $saved=@(Get-ChildItem -LiteralPath "$store\NetworkDeployment\UsbBackups" -Directory |
        Where-Object {[IO.File]::ReadAllText("$($_.FullName)\Kit.pin") -ceq $legacy})
    if ($saved.Count -ne 1) {throw 'Expected one backup of the v3 kit.'}
    $null=Get-NetworkUsbHashes4 "$($saved[0].FullName)\StationNet" $legacy
    Expect-UsbRefusal4 {Get-NetworkKit4 $saved[0].FullName} 'requires a v4 WinPE kit'
    if (@(Get-ChildItem -LiteralPath $usb -Filter 'StationNet*').Count -ne 1 -or
        [IO.File]::ReadAllText(($usb+'sources\boot.wim')) -cne 'boot fixture' -or
        [IO.File]::ReadAllText(($usb+'EFI\Boot\bootx64.efi')) -cne 'EFI fixture') {
        throw 'Unexpected USB changes.'
    }
    'PASS simulated USB discovery, boot and identity checks, staging, verification, refusal, backup, rollback and replacement.'
} finally {
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($work)) -ceq $temp -and
        [IO.Path]::GetFileName($work) -cmatch '^StationDesk\.USB\.[a-f0-9]{32}\z' -and [IO.Directory]::Exists($work)) {
        [IO.Directory]::Delete($work,$true)
    }
}
