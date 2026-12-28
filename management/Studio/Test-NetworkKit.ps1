#Requires -Version 5.1
# Use a private test tree and never activate a kit in the operator's profile.
[CmdletBinding()]
param([string]$AppRoot)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work=Join-Path $temp ('StationDesk.Kits.'+[guid]::NewGuid().ToString('N'))
$studio="$work\TestServer\Studio"
$fixture="$work\Fixture"
$archive="$studio\StationNetTemplate.zip"
$manifest="$work\TestServer\SHA256SUMS.txt"
function Assert-RejectedKit4([scriptblock]$Operation,[string]$Message) {
    try {$null=& $Operation} catch {
        if ($_.Exception.Message -like $Message) {return}
        throw
    }
    throw "Expected kit rejection $Message"
}
function Set-FixturePin4 {
    [IO.File]::WriteAllText($manifest,((Get-NetworkDigest4 $archive)+'  Studio\StationNetTemplate.zip'))
    $ui.Build=Get-NetworkDigest4 $manifest
}
function Test-FreshKits4 {
    $a=New-NetworkKit4
    if ((Get-ActiveNetworkKit4).Pin -cne $a.Pin -or (Get-NetworkKit4 $a.Batch).Pin -cne $a.Pin) {
        throw 'Fresh kit is unavailable after creation.'
    }
    $b=New-NetworkKit4
    if ($a.KeyHash -eq $b.KeyHash -or $a.Pin -eq $b.Pin -or $a.Batch -eq $b.Batch -or
        (Get-ActiveNetworkKit4).Pin -cne $b.Pin -or (Get-NetworkKit4 $a.Batch).Pin -cne $a.Pin) {
        throw 'Replacement failed to preserve the old kit or rotate the key.'
    }
    $ui.Demo=$true
    if (Get-ActiveNetworkKit4) {throw 'Preview must not load a key.'}
    Assert-RejectedKit4 {New-NetworkKit4} 'Use the live Server*'
    $ui.Demo=$false
    $ui.NetworkDesk.Process=1
    Assert-RejectedKit4 {New-NetworkKit4} 'Use the live Server*'
    $ui.NetworkDesk.Process=$null
    $ui.Server=$false
    Assert-RejectedKit4 {New-NetworkKit4} 'Use the live Server*'
    $ui.Server=$true
    if ((Get-ActiveNetworkKit4).Pin -cne $b.Pin) {throw 'Rejected operation changed the selected kit.'}
}
$ui=@{Server=$true;Demo=$false;NetworkDesk=@{}}
if (Test-Path -LiteralPath $work) {throw 'Unexpected kit test folder collision.'}
$null=New-Item -ItemType Directory -Path $work
try {
    $null=[IO.Directory]::CreateDirectory($studio)
    $null=[IO.Directory]::CreateDirectory($fixture)
    foreach ($file in 'NetworkRunner.ps1','NetworkKit.ps1') {
        [IO.File]::Copy("$PSScriptRoot\$file","$studio\$file")
        . "$studio\$file"
    }
    function Get-NetworkStoreRoot4 {"$work\TestProfile"}
    Assert-RejectedKit4 {New-NetworkKit4} 'This Server has no WinPE template*'
    foreach ($name in (Get-NetworkPayloadNames4)) {
        if ($name -eq 'session.key') {continue}
        $body=if ($name -ceq 'Deploy-Network.ps1') {
            '# StationNet-Media-v1 65536 '+('A'*64)+' '+('B'*64)
        } elseif ($name -ceq 'Menu.ps1') {'# StationNet receiver | multicast-2g-v4'} else {'Synthetic test data'}
        [IO.File]::WriteAllText("$fixture\$name",$body)
    }
    [IO.Compression.ZipFile]::CreateFromDirectory($fixture,$archive)
    Set-FixturePin4
    Test-FreshKits4
    $old=(Get-ActiveNetworkKit4).Pin
    $ui.Build='0'*64
    Assert-RejectedKit4 {New-NetworkKit4} 'Server template verification failed*'
    Set-FixturePin4
    $zip=[IO.Compression.ZipFile]::Open($archive,'Update')
    try {
        $zip.GetEntry('Menu.ps1').Delete()
        $null=$zip.CreateEntry('../Elsewhere.ps1')
    } finally {$zip.Dispose()}
    Assert-RejectedKit4 {New-NetworkKit4} 'Server template verification failed*'
    Set-FixturePin4
    Assert-RejectedKit4 {New-NetworkKit4} 'Unexpected file in receiver template*'
    if ((Get-ActiveNetworkKit4).Pin -cne $old -or (Test-Path -LiteralPath "$work\Elsewhere.ps1")) {
        throw 'Invalid template affected the previous kit.'
    }
    if ($AppRoot) {
        . "$AppRoot\NetworkRunner.ps1"
        . "$AppRoot\NetworkKit.ps1"
        function Get-NetworkStoreRoot4 {"$work\PackageTest"}
        $ui.Build=Get-NetworkDigest4 "$AppRoot\..\SHA256SUMS.txt"
        if ((Get-NetworkStoreRoot4) -cne "$work\PackageTest") {throw 'Expected isolated package test store.'}
        Test-FreshKits4
        $kit=Get-ActiveNetworkKit4
        & "$PSScriptRoot\..\..\deployment\Network\ApplyTests.ps1" -Kit "$($kit.Batch)\StationNet"
        'PASS packaged template creates a full receiver and passes installer tests.'
    }
    'PASS kit creation, rotation, persistence, no overwrite, template checks and role restrictions.'
} finally {
    $folder=Get-Item -LiteralPath $work -Force
    if ($folder.FullName -cne $work -or $folder.Parent.FullName -ine $temp -or
        $folder.Name -cnotmatch '^StationDesk\.Kits\.[a-f0-9]{32}\z' -or
        ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        @(Get-ChildItem -LiteralPath $folder.FullName -Force -Recurse -Attributes ReparsePoint).Count) {
        throw 'Unexpected kit test folder.'
    }
    Remove-Item -LiteralPath $folder.FullName -Recurse -Force
}
