#Requires -Version 5.1
# Synthetic seat and value store. No live station, SSH session or registry changes.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\..\Field\Notifications.ps1"
function Confirm-Fixture([bool]$Condition,[string]$Label) {
    if (!$Condition) {throw "FAIL $Label"}
    "PASS $Label"
}
function Confirm-Rejected([scriptblock]$Action,[string]$Reason) {
    try {$null=& $Action} catch {
        if ($_.Exception.Message -notlike "*$Reason*") {throw}
        "PASS rejected $Reason"
        return
    }
    throw "Accepted unexpected $Reason"
}
function Get-NetTCPConnection($LocalAddress,$LocalPort,$RemoteAddress,$RemotePort,$State) {
    if ($LocalAddress -ceq '192.168.10.11' -and $RemoteAddress -ceq $peer -and
        $LocalPort -eq 22 -and $RemotePort -eq 55000 -and $State -eq 'Established') {return $true}
}
$nic=[pscustomobject]@{Name='Ethernet';MacAddress='00-11-22-33-44-55';Status='Up';InterfaceType=6;InterfaceIndex=4}
function Get-NetAdapter([switch]$Physical) {
    if (!$Physical) {throw 'Expected physical adapter check.'}
    $nic
}
function Get-NetIPAddress($AddressFamily,$InterfaceIndex,$AddressState) {
    if ($AddressFamily -ne 'IPv4' -or $InterfaceIndex -ne 4 -or $AddressState -ne 'Preferred') {throw 'Unexpected adapter query.'}
    [pscustomobject]@{IPAddress=$localIP;SkipAsSource=$false}
}
$localIP='192.168.10.11'
$peer='192.168.10.10'
$enrolled=[pscustomobject]@{Host='PC-01';Admin='administrator';MachineGuid='test';Version=1;OperatorIP=$peer;Address=$localIP;Alias=$nic.Name;Mac=$nic.MacAddress}
$connection='192.168.10.10 55000 192.168.10.11 22'
Assert-FieldNoticeConnection $enrolled PC-01 test $connection
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-02 test $connection} 'operator connection'
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 other $connection} 'operator connection'
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test '192.168.10.12 55000 192.168.10.11 22'} 'operator connection'
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test '192.168.10.10 55000 192.168.10.12 22'} 'operator connection'
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test '192.168.10.10 55001 192.168.10.11 22'} 'no longer active'
$wifi='192.168.10.12'
$wifiConnection="$wifi 55000 192.168.10.11 22"
$enrolled | Add-Member -NotePropertyName OperatorWifiIP -NotePropertyValue $wifi
Assert-FieldNoticeConnection $enrolled PC-01 test $connection
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test $wifiConnection} 'no longer active'
$peer=$wifi
Assert-FieldNoticeConnection $enrolled PC-01 test $wifiConnection
'PASS both enrolled sources with their own established SSH session'
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test '192.168.10.13 55000 192.168.10.11 22'} 'operator connection'
$nic.InterfaceType=71
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test $wifiConnection} 'Ethernet adapter'
$nic.InterfaceType=6
$localIP='192.168.10.44'
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test $wifiConnection} 'Ethernet address'
$localIP=$enrolled.Address
$peer=$enrolled.OperatorIP
foreach ($bad in $null,'',$peer,'192.168.10.255','192.0.2.1','192.168.10.12/24',@($wifi,'192.168.10.13')) {
    $enrolled.OperatorWifiIP=$bad
    Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test $connection} 'management address'
}
$enrolled.OperatorWifiIP=$enrolled.Address
Confirm-Rejected {Assert-FieldNoticeConnection $enrolled PC-01 test $connection} 'operator connection'
Confirm-Rejected {Get-FieldNoticeContext 'Administrator'} 'named Windows station'

$plan=@(Get-FieldNotificationPlan)
$names='NoToastApplicationNotification','NoToastApplicationNotificationOnLockScreen','DisableNotificationCenter','NoBalloonFeatureAdvertisements','ToastEnabled'
Confirm-Fixture (($plan.Name -join ',') -ceq ($names -join ',') -and ($plan.Value -join '') -ceq '11110') 'only player notification values'
$push='Software\Policies\Microsoft\Windows\CurrentVersion\PushNotifications'
$shell='Software\Policies\Microsoft\Windows\Explorer'
$keys=$push,$push,$shell,$shell,'Software\Microsoft\Windows\CurrentVersion\PushNotifications'
Confirm-Fixture (($plan.Key -join ',') -ceq ($keys -join ',')) 'only relative notification keys'
$root=Join-Path ([IO.Path]::GetTempPath()) ('field-notices-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $root
$fixture=@{Sid='S-1-5-21-1-2-3-1001';AdminSid='S-1-5-21-1-2-3-500';Backup="$root\fixture.txt";Seat='PC-01'}
$model=@{Data=@{};Writes=0;Fail='';Unsafe=$false}
function Get-FieldNoticeContext($Seat) {
    if ($Seat -cne $fixture.Seat) {throw 'Wrong test seat.'}
    $fixture
}
function Assert-FieldNoticeFile($Path,$AdminSid) {
    if ($Path -cne $fixture.Backup -or $AdminSid -cne $fixture.AdminSid -or $model.Unsafe) {throw 'Unsafe fixture backup.'}
}
function Read-FieldNoticeValue($Sid,$Item) {
    if ($Sid -cne $fixture.Sid -or $Item.Name -cnotin $names) {throw 'Wrong test profile or value.'}
    if ($model.Data.ContainsKey($Item.Name)) {return $model.Data[$Item.Name]}
    '-'
}
function Write-FieldNoticeValue($Sid,$Item,$Value) {
    if ($Sid -cne $fixture.Sid -or $Item.Name -cnotin $names) {throw 'Wrong test profile or value.'}
    if ($model.Fail -ceq $Item.Name) {throw 'Simulated write failure.'}
    $model.Writes++
    if ($Value -ceq '-') {$model.Data.Remove($Item.Name)} else {$model.Data[$Item.Name]=$Value}
}
function Get-FixtureValues {(@(foreach ($entry in $plan) {Read-FieldNoticeValue $fixture.Sid $entry}) -join '')}
try {
    $model.Data.ToastEnabled='1'
    $model.Data.DisableNotificationCenter='0'
    Confirm-Rejected {Invoke-FieldNotifications PC-01 Check} 'not applied'
    Confirm-Rejected {Invoke-FieldNotifications PC-01 Restore} 'No original'
    Confirm-Fixture ($model.Writes -eq 0 -and !(Test-Path -LiteralPath $fixture.Backup)) 'no side effects from initial check'
    $model.Fail='DisableNotificationCenter'
    Confirm-Rejected {Invoke-FieldNotifications PC-01 Apply} 'Simulated write failure'
    Confirm-Fixture ((Get-FixtureValues) -ceq '--0-1' -and $model.Writes -eq 4) 'partial failure rolled back'
    $model.Fail=''
    $backup=[IO.File]::ReadAllText($fixture.Backup)
    Confirm-Fixture ($backup -ceq "v1|PC-01|$($fixture.Sid)|--0-1") 'station and user bound backup'
    Invoke-FieldNotifications PC-01 Apply
    Confirm-Fixture ((Get-FixtureValues) -ceq '11110') 'player mute values applied'
    $before=$model.Writes
    Invoke-FieldNotifications PC-01 Check
    Invoke-FieldNotifications PC-01 Apply
    Confirm-Fixture ($before -eq $model.Writes -and [IO.File]::ReadAllText($fixture.Backup) -ceq $backup) 'idempotent and preserves original'
    $model.Unsafe=$true
    Confirm-Rejected {Invoke-FieldNotifications PC-01 Restore} 'Unsafe fixture backup'
    $model.Unsafe=$false
    foreach ($bad in $backup.Replace('PC-01','PC-02'),$backup.Replace('1001','1002'),($backup+'0'),$backup.Replace('--','X-')) {
        [IO.File]::WriteAllText($fixture.Backup,$bad)
        Confirm-Rejected {Invoke-FieldNotifications PC-01 Restore} 'does not match'
    }
    [IO.File]::WriteAllText($fixture.Backup,$backup)
    $model.Data.NoBalloonFeatureAdvertisements='0'
    Confirm-Rejected {Invoke-FieldNotifications PC-01 Restore} 'Newer setting'
    Confirm-Fixture ($before -eq $model.Writes) 'unsafe backups and changed settings blocked before any write'
    $model.Data.NoBalloonFeatureAdvertisements='1'
    Invoke-FieldNotifications PC-01 Restore
    Confirm-Fixture ((Get-FixtureValues) -ceq '--0-1') 'restore removes only newly introduced values'
} finally {
    if (Test-Path -LiteralPath $fixture.Backup) {Remove-Item -LiteralPath $fixture.Backup -Force}
    [IO.Directory]::Delete($root,$false)
}
