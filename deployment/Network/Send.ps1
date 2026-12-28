#requires -Version 5.1
# Laptop controller. No elevation, share, firewall or DHCP changes.
[CmdletBinding()]
param([string]$Event, [string]$LocalIP, [string[]]$Seats, [ValidateRange(20,900)][int]$Mbps=250,
      [switch]$Unicast, [switch]$CheckOnly)
$ErrorActionPreference='Stop'
if (![Environment]::Is64BitProcess -or (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
    throw 'Use the x64 organizer laptop.'
}
$kit=Join-Path $PSScriptRoot 'StationNet'
$manifest=Join-Path $kit 'Kit.sha256'
$pin=[IO.File]::ReadAllText("$PSScriptRoot\Kit.pin")
if ($pin -cnotmatch '^[A-F0-9]{64}\z' -or (Get-FileHash -LiteralPath $manifest).Hash -cne $pin) {
    throw 'The sender and receiver kit do not match.'
}
$rows=@(Get-Content -LiteralPath $manifest)
$expected='10-Accounts.ps1','Deploy-Network.ps1','GameFiles.sha256','Load.cmd','Menu.ps1',
    'Reference.sha256','session.key','StationNet.exe','Target.ps1','Test-StationBoot.ps1'
$seen=@{}
if ($rows.Count -ne $expected.Count) {throw 'Expected ten kit files.'}
foreach ($row in $rows) {
    if ($row -cnotmatch '^([A-F0-9]{64})  ([A-Za-z0-9.-]+)\z') {throw 'Invalid kit manifest.'}
    $name=$Matches[2]
    if ($name -cnotin $expected -or $seen.ContainsKey($name)) {throw 'Unexpected or duplicate entry in kit.'}
    $seen[$name]=$true
    $digest=$Matches[1]
    $file=Get-Item -LiteralPath "$kit\$name" -Force
    if ($file.PSIsContainer -or $file.Length -lt 1 -or $file.Length -gt 1MB -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $file.FullName).Hash -cne $digest) {throw "Invalid kit file $name."}
}
$markers=@([IO.File]::ReadAllLines("$kit\Deploy-Network.ps1") -cmatch '^# StationNet-Media-')
if ($markers.Count -ne 1 -or $markers[0] -cnotmatch '^# StationNet-Media-v1 ([1-9][0-9]{0,15}) ([0-9A-F]{64}) ([0-9A-F]{64})\z' -or
    [long]$Matches[1] -gt 4503599625273344L) {
    throw 'Missing or invalid media binding. Build a matching WinPE kit.'
}
$media=[pscustomobject]@{Bytes=[long]$Matches[1]; ImageSHA256=$Matches[2]; BootSHA256=$Matches[3]}
Write-Host "StationNet | Kit SHA-256 $pin" -ForegroundColor Cyan
if ($CheckOnly) {return $media}

if (!$Event) {$Event=Read-Host 'Folder containing Windows18.wim (for example D:\Event)'}
if ($Event -notmatch '^[A-Za-z]:\\') {throw 'Choose a local Event directory.'}
$image=Get-Item -LiteralPath (Join-Path $Event 'Windows18.wim')
if ($image.PSIsContainer -or $image.Length -ne $media.Bytes -or ($image.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Choose the local Windows18.wim verified for this kit.'
}
$addresses=@(foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
    if ($nic.OperationalStatus -eq 'Up' -and $nic.NetworkInterfaceType -in 'Ethernet','GigabitEthernet','FastEthernetT','FastEthernetFx') {
        foreach ($addr in $nic.GetIPProperties().UnicastAddresses) {
            if ($addr.Address.AddressFamily -eq 'InterNetwork') {
                Write-Host "$($nic.Name)   $($addr.Address)   $($nic.Description)"
                $addr.Address.ToString()
            }
        }
    }
})
if (!$addresses.Count) {throw 'Connect the laptop to the wired deployment network.'}
if (!$LocalIP) {$LocalIP=Read-Host 'Laptop wired IPv4 on the isolated deployment network'}
if ($LocalIP -notin $addresses) {throw 'Select one of the listed wired addresses.'}
if (!$Seats) {
    $Seats=(Read-Host 'Exact seat list, comma separated (example PC-01,PC-02)') -split ','
    if (!$Unicast) {
        $mode=Read-Host 'Enter for automatic multicast with fallback, or type TCP for unicast only'
        if ($mode -eq 'TCP') {$Unicast=$true}
        elseif ($mode) {throw 'Unknown transport.'}
    }
    if (!$PSBoundParameters.ContainsKey('Mbps')) {
        $rate=Read-Host "Aggregate rate limit in Mbps (20 to 900, Enter for $Mbps)"
        if ($rate) {
            if ($rate -notmatch '^[1-9][0-9]{1,2}\z') {throw 'Invalid rate.'}
            $Mbps=[int]$rate
        }
    }
}
$Seats=@($Seats | ForEach-Object {$_.Trim()})
if (!$Seats.Count -or @($Seats -cnotmatch '^PC-(0[1-9]|1[0-5])\z').Count -or
    @($Seats | Sort-Object -Unique).Count -ne $Seats.Count) {throw 'Use distinct seats PC-01 through PC-15.'}
$transport=if ($Unicast) {'tcp'} else {'auto'}
Write-Host "Sending from $LocalIP at up to $Mbps Mbps ($transport) to $($Seats -join ', ')."
Write-Host 'Wait for READY before choosing 3 in WinPE. Verify each disk and approve it locally.'
& "$kit\StationNet.exe" serve $image.FullName $LocalIP ($Seats -join ',') $transport $Mbps
if ($LASTEXITCODE -ne 0) {throw "Incomplete transfer ($LASTEXITCODE). Check the individual results."}
