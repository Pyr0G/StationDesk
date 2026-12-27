#Requires -Version 5.1
<#
  Local operator menu for a deployed PC. Run 12-Station.cmd as administrator.
  -Check only parses local station scripts and runs the read-only preview.
  All event inputs are data. Never load or execute instructions from USB.
#>
[CmdletBinding()]
param([switch]$Check)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$core=Join-Path $PSScriptRoot '12-Management.ps1'
$publicName='operator_ed25519.pub'
$identityFile=Join-Path $PSScriptRoot 'StationIdentity.json'
$utf8=[Text.UTF8Encoding]::new($false,$true)
$seat=[Environment]::MachineName
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {throw 'Use 64-bit Windows PowerShell 5.1.'}

function Get-LocalPath([string]$InputPath) {
    $clean=$InputPath.Trim().Trim('"')
    if ($clean -match '^[A-Za-z]:$') {$clean+='\'}
    if ($clean -notmatch '^[A-Za-z]:[\\/]' -or $clean.Substring(2).Contains(':')) {throw 'Use an absolute local path with a drive letter.'}
    $full=[IO.Path]::GetFullPath($clean)
    if ([IO.DriveInfo]::new($full.Substring(0,3)).DriveType -notin 'Fixed','Removable','CDRom') {throw 'Use trusted local media.'}
    $part=$full
    while ($part) {
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) {throw 'Links and junctions are not supported.'}
        $part=[IO.Path]::GetDirectoryName($part)
    }
    return $full
}
function Assert-EventIP([string]$Address) {
    $ip=$null
    if ($Address -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or $Address -match '\.(0|255)$' -or
        ![ipaddress]::TryParse($Address,[ref]$ip) -or $ip.ToString() -cne $Address) {throw 'Choose a private event IPv4 address ending in 1 through 254.'}
}
function Get-OperatorMaterial([string]$InputPath) {
    $location=Get-LocalPath $InputPath
    if ([IO.Directory]::Exists($location)) {
        if (!(Test-Path -LiteralPath (Join-Path $location $publicName))) {
            $folders=@([IO.Directory]::GetDirectories($location,'Station-Enrollment-*'))
            if ($folders.Count -ne 1) {throw 'Provide the exact Station-Enrollment-... folder exported by the laptop.'}
            $location=Get-LocalPath $folders[0]
        }
        $location=Get-LocalPath (Join-Path $location $publicName)
    }
    if ([IO.Path]::GetFileName($location) -ne $publicName -or [IO.FileInfo]::new($location).Length -gt 4096) {throw "Select $publicName from the event kit."}
    $folder=[IO.Path]::GetDirectoryName($location)
    $line=[IO.File]::ReadAllText($location,$utf8).Trim()
    if ($line -cnotmatch '^ssh-ed25519[ \t]+([a-zA-Z0-9+/]{68})(?:[ \t]+[^\r\n]*)?$') {throw 'Expected one Ed25519 public key.'}
    $blob=[Convert]::FromBase64String($Matches[1])
    if ([Convert]::ToBase64String($blob,0,19) -cne 'AAAAC3NzaC1lZDI1NTE5AAAAIA==') {throw 'Invalid Ed25519 public-key encoding.'}
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$fingerprint='SHA256:'+[Convert]::ToBase64String($sha.ComputeHash($blob)).TrimEnd('=')} finally {$sha.Dispose()}
    $operator=''
    $endpoint=''
    $ini=Join-Path $folder 'Event.ini'
    if ([IO.File]::Exists($ini)) {
        $file=Get-LocalPath $ini
        if ([IO.FileInfo]::new($file).Length -gt 1024) {throw 'Invalid Event.ini.'}
        foreach($row in [IO.File]::ReadAllLines($file,$utf8)) {
            if ($row -match '^OperatorIP=([0-9.]+)$') {$operator=$Matches[1]}
            elseif ($row -match '^ServerEndpoint=([0-9.:]*)$') {$endpoint=$Matches[1]}
            elseif ($row.Trim()) {throw 'Unexpected entry in Event.ini. Export a fresh enrollment kit.'}
        }
    }
    [pscustomobject]@{File=$location;Folder=$folder;Fingerprint=$fingerprint;Operator=$operator;Endpoint=$endpoint}
}
function Select-StationAdapter {
    $choices=@(foreach($a in Get-NetAdapter) {
        if ($a.Status -ne 'Up' -or [int]$a.InterfaceType -ne 6 -or $a.MacAddress -notmatch '^[0-9A-F][02468ACE](-[0-9A-F]{2}){5}$') {continue}
        $ips=@(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $a.InterfaceIndex -AddressState Preferred -ErrorAction SilentlyContinue | Where-Object {!$_.SkipAsSource})
        if ($ips.Count -ne 1) {continue}
        try {Assert-EventIP $ips[0].IPAddress} catch {continue}
        [pscustomobject]@{Alias=$a.Name;Address=$ips[0].IPAddress;Mac=$a.MacAddress}
    })
    if ($choices.Count -eq 0) {throw 'No active Ethernet adapter with a single private IPv4 address. Connect the booth LAN and check addressing.'}
    Write-Host 'Available wired adapters' -ForegroundColor Cyan
    for($i=0;$i -lt $choices.Count;$i++){
        $a=$choices[$i]
        Write-Host ("  {0}   {1}   {2}   {3}" -f ($i+1),$a.Alias,$a.Address,$a.Mac)
    }
    $number=Read-Host 'Select the booth adapter number'
    if ($number -notmatch '^[1-9][0-9]{0,2}$' -or [int]$number -gt $choices.Count) {throw 'Invalid selection. Check the cable and try again.'}
    return $choices[([int]$number-1)]
}
function Export-StationIdentity([string]$DefaultFolder) {
    $identity=([IO.File]::ReadAllText($identityFile,$utf8)|ConvertFrom-Json)
    if ($seat -cnotmatch '^PC-(0[1-9]|1[0-5])$' -or $identity.Host -cne $seat) {throw 'Station identity does not match this computer.'}
    Write-Host "Station key  $($identity.Fingerprint)" -ForegroundColor Yellow
    Write-Host 'Compare this full fingerprint against the laptop when importing the station.'
    $prompt=if ($DefaultFolder) {"Existing trusted output folder [Enter for $DefaultFolder] or - to skip"}else{'Existing trusted output folder or Enter to skip'}
    $answer=(Read-Host $prompt).Trim()
    if ($answer -eq '-') {return}
    if (!$answer) {$answer=$DefaultFolder}
    if (!$answer) {return}
    $destination=Get-LocalPath $answer
    if (![IO.Directory]::Exists($destination)) {throw 'Choose an existing folder.'}
    $outFile=Join-Path $destination "$seat.json"
    $record=[ordered]@{}
    foreach($field in 'Host','Address','Mac','Admin','HostKey','Fingerprint','OperatorIP') {$record[$field]=$identity.$field}
    $json=$record|ConvertTo-Json
    if ([IO.File]::Exists($outFile)) {
        $existing=Get-LocalPath $outFile
        if ([IO.FileInfo]::new($existing).Length -gt 4096 -or [IO.File]::ReadAllText($existing,$utf8) -cne $json) {
            throw 'A different identity already exists. Keep both records separate. Choose Verify to export to a fresh folder.'
        }
    } else {
        $bytes=$utf8.GetBytes($json)
        $stream=[IO.File]::Open($outFile,'CreateNew','Write','None')
        try {$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)} finally {$stream.Dispose()}
        if ([IO.File]::ReadAllText($outFile,$utf8) -cne $json) {throw 'Identity did not verify on the selected media.'}
    }
    Write-Host "Verified public identity  $outFile" -ForegroundColor Green
}
function Start-StationEnrollment {
    if ($seat -cnotmatch '^PC-(0[1-9]|1[0-5])$') {throw 'Set the final PC-01 to PC-15 name, finish the accounts check and cold boot to User first.'}
    $adapter=Select-StationAdapter
    $material=Get-OperatorMaterial (Read-Host 'Trusted enrollment drive (e.g. D:) or full Station-Enrollment folder path')
    $op=(Read-Host "Operator laptop IPv4 [$($material.Operator)]").Trim()
    if (!$op) {$op=$material.Operator}
    Assert-EventIP $op
    $game=(Read-Host "Optional CS2 IPv4:port [$($material.Endpoint)] or - for none").Trim()
    if (!$game) {$game=$material.Endpoint}
    if ($game -eq '-') {$game=''}
    if ($game) {
        if ($game -notmatch '^([0-9.]+):([1-9][0-9]{0,4})$' -or [int]$Matches[2] -gt 65535) {throw 'Invalid game endpoint. Use private IPv4:port.'}
        Assert-EventIP $Matches[1]
    }
    if ($adapter.Address -in @($op,$game.Split(':')[0])) {throw 'The game server and operator laptop cannot be player stations.'}
    Write-Host "Station   $seat   $($adapter.Alias)   $($adapter.Address)   $($adapter.Mac)" -ForegroundColor Cyan
    Write-Host "Operator  $op   Game server  $game"
    Write-Host "Key       $($material.Fingerprint)" -ForegroundColor Yellow
    Write-Host 'Compare the entire fingerprint above with the key shown on the operator laptop. Check the event IP and physical seat label.'
    if ((Read-Host "Type $seat to confirm the match and enroll, or Enter to cancel") -ine $seat) {Write-Host 'Canceled.';return}
    & $core -Mode Enroll -OperatorIP $op -InterfaceAlias $adapter.Alias -PublicKeyPath $material.File -ExpectedFingerprint $material.Fingerprint -ServerEndpoint $game
    Write-Host 'Local enrollment complete. Check remote access from the laptop before public use.' -ForegroundColor Green
    Export-StationIdentity $material.Folder
}
if ($Check) {
    foreach($name in '12-Management.ps1','12-Actions.ps1','12-Player.ps1','12-Station.ps1') {
        $tok=$err=$null
        $null=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name),[ref]$tok,[ref]$err)
        if ($err) {throw "Failed to parse $name"}
    }
    & $core -Mode Preview
    return
}
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
$installed=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Station Maintenance'
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or $PSScriptRoot -ne $installed) {
    throw 'On the deployed station, right-click 12-Station.cmd in Program Files\Station Maintenance and select Run as administrator.'
}
while ($true) {
    Write-Host ''
    Write-Host "StationDesk   /   $seat   /   Local administration" -ForegroundColor Cyan
    Write-Host '  1  Enroll     2  Verify and export     3  Preview     4  Withdraw     0  Exit'
    try {
        switch ((Read-Host 'Action').Trim()) {
            '1' {Start-StationEnrollment}
            '2' {& $core -Mode Verify; Export-StationIdentity ''}
            '3' {& $core -Mode Preview}
            '4' {
                Write-Host 'Close active SSH sessions first. This removes event access, host keys and player tasks.' -ForegroundColor Yellow
                if ((Read-Host "Type WITHDRAW $seat to confirm") -ceq "WITHDRAW $seat") {& $core -Mode Withdraw}
                else {Write-Host 'Canceled.'}
            }
            '0' {return}
            default {Write-Host 'Select a displayed number.'}
        }
    } catch {
        Write-Host "Review required. $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'If enrollment already passed and only the export failed, use Verify and export again.'
    }
}
