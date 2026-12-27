#Requires -Version 5.1
# Synthetic enrollment, ACLs, adapters and firewall stores. No host configuration.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\ManagementPing.ps1"
function Assert-PingFixture4($Ok,$Label){if (!$Ok){throw "FAIL $Label"};"PASS $Label"}
function Reject-PingFixture4([scriptblock]$Body,$Label,$Expected) {
    try {& $Body | Out-Null} catch {
        if ($_.Exception.Message -notlike $Expected){throw}
        "PASS rejects $Label";return
    }
    throw "Accepted $Label"
}
function Get-ItemPropertyValue {return '1c2a0000-0000-0000-0000-000000000001'}
$spec4=Get-ManagementPingSpec4
$spec4.Seat='PC-01'
function Get-ManagementPingSpec4 {return $spec4}
$f=@{
    State=@{Version=1;MachineGuid=$spec4.Machine;Host='PC-01';Admin='administrator';Mac='02-00-00-00-00-01';Alias='Ethernet'
        Address='10.77.40.183';OperatorIP='10.77.40.175';OperatorWifiIP='10.77.40.111'}
    Identity=@{Host='PC-01';Admin='administrator';Mac='02-00-00-00-00-01';Address='10.77.40.183';OperatorIP='10.77.40.175'
        Fingerprint='SHA256:'+('A'*43)}
    Ssh=@{Name='Station12-Operator-SSH';Profile='Any';Direction='Inbound';Enabled='True';Action='Allow';Protocol='TCP'
        PolicyStoreSourceType='Local';PrimaryStatus='OK';EdgeTraversalPolicy='Block';InterfaceAlias='Ethernet'
        Program="$([Environment]::SystemDirectory)\OpenSSH\sshd.exe";LocalPort='22';LocalAddress='10.77.40.183'
        RemoteAddress=@('10.77.40.111','10.77.40.175')}
    Writes=0;Deletes=0;Fault='';Echo=$null
}
function Assert-StudioGamePath($Path){
    if ($Path -cnotin 'C:\Program Files\Station Maintenance\ManagementState.json','C:\Program Files\Station Maintenance\StationIdentity.json'){throw 'Unexpected file'}
}
function Read-StudioGameBytes($Path,$Limit) {
    if (!$f.State){throw 'Enrollment removed.'}
    $item=if ($Path.EndsWith('ManagementState.json')){$f.State}else{$f.Identity}
    return ,([Text.Encoding]::UTF8.GetBytes(($item | ConvertTo-Json -Compress)))
}
function Get-Acl($LiteralPath){
    $acl=[Security.AccessControl.FileSecurity]::new()
    $sddl=if ($f.Fault -eq 'Acl') {'O:BAG:BAD:P(A;;FA;;;BU)(A;;FA;;;BA)'}else{'O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)'}
    $acl.SetSecurityDescriptorSddlForm($sddl)
    return $acl
}
function Get-NetAdapter($Name){
    return @{Name='Ethernet';InterfaceIndex=5;Status='Up';MacAddress='02-00-00-00-00-01';InterfaceType=6;HardwareInterface=$true;Virtual=($f.Fault -eq 'Virtual')}
}
function Get-NetIPAddress($InterfaceIndex,$AddressFamily,$AddressState){
    if ($InterfaceIndex -ne 5 -or $AddressFamily -ne 'IPv4' -or $AddressState -ne 'Preferred'){throw 'Wrong adapter.'}
    [pscustomobject]@{IPAddress='10.77.40.183';SkipAsSource=$false}
    if ($f.Fault -eq 'ExtraIP'){[pscustomobject]@{IPAddress='10.77.40.182';SkipAsSource=$false}}
}
function Get-NetFirewallProfile($PolicyStore){
    foreach ($n in 'Public','Private','Domain'){
        [pscustomobject]@{Name=$n;Enabled='True';DefaultInboundAction='Block';AllowInboundRules='True'
            AllowLocalFirewallRules=if ($n -eq 'Public' -and $f.Fault -eq 'Policy'){'False'}else{'True'}}
    }
}
function Get-NetFirewallRule($Name,$PolicyStore) {
    if ($Name -ceq 'Station12-Operator-SSH' -and $PolicyStore -eq 'ActiveStore'){return [pscustomobject]$f.Ssh}
    if ($Name -cne ($spec4.Name+'*') -or $PolicyStore -notin 'PersistentStore','ActiveStore'){throw 'Unexpected rule query.'}
    [pscustomobject]@{Name=$spec4.Name+'-Unrelated'}
    if ($f.Echo){
        $copy=$f.Echo.Clone()
        if ($PolicyStore -eq 'ActiveStore'){
            if ($f.Fault -eq 'Absent'){return}
            if ($f.Fault -eq 'Wide'){$copy.RemoteAddress='Any'}
            if ($f.Fault -eq 'Protocol'){$copy.IcmpType='Any'}
        }
        [pscustomobject]$copy
    }
}
function Get-NetFirewallPortFilter($AssociatedNetFirewallRule,$PolicyStore){return $AssociatedNetFirewallRule}
function Get-NetFirewallApplicationFilter($AssociatedNetFirewallRule,$PolicyStore){return $AssociatedNetFirewallRule}
function Get-NetFirewallAddressFilter($AssociatedNetFirewallRule,$PolicyStore){return $AssociatedNetFirewallRule}
function Get-NetFirewallInterfaceFilter($AssociatedNetFirewallRule,$PolicyStore){return $AssociatedNetFirewallRule}
function Get-NetFirewallInterfaceTypeFilter($AssociatedNetFirewallRule,$PolicyStore){return $AssociatedNetFirewallRule}
function New-NetFirewallRule {
    [CmdletBinding()]param($Name,$Group,$Description,$DisplayName,$PolicyStore,$Direction,$Action,$Enabled,$EdgeTraversalPolicy,
        $Profile,$Protocol,$IcmpType,$InterfaceType,$InterfaceAlias,$LocalAddress,$RemoteAddress)
    if ($f.Echo -or $PolicyStore -ne 'PersistentStore' -or $Name -cne 'StationDesk-Management-ICMPv4' -or $Group -cne 'StationDesk Management' -or
        !$Description.Contains([string]$spec4.Machine) -or $Direction -ne 'Inbound' -or $Action -ne 'Allow' -or $Enabled -ne 'True' -or
        $Profile -ne 'Any' -or $Protocol -ne 'ICMPv4' -or $IcmpType -cne '8:0' -or $EdgeTraversalPolicy -ne 'Block' -or
        $InterfaceType -ne 'Wired' -or $InterfaceAlias -cne 'Ethernet' -or $LocalAddress -cne '10.77.40.183' -or
        (($RemoteAddress|Sort-Object) -join ',') -cne (($f.Ssh.RemoteAddress|Sort-Object) -join ',')){throw 'Unexpected rule write.'}
    $f.Writes++
    $f.Echo=@{PolicyStoreSourceType='Local';PrimaryStatus='OK'}+$PSBoundParameters
    if ($f.Fault -eq 'Interrupted'){throw 'Simulated interrupted add.'}
}
function Remove-NetFirewallRule($Name,$PolicyStore,$Confirm){
    if (!$f.Echo -or $Name -cne $spec4.Name -or $PolicyStore -ne 'PersistentStore' -or $Confirm -ne $false){throw 'Wrong removal.'}
    if ($f.Fault -eq 'Stuck'){return}
    $f.Deletes++
    $f.Echo=$null
}
foreach ($case in 'Acl','Virtual','ExtraIP','Policy'){
    $f.Fault=$case
    Reject-PingFixture4 {Set-ManagementPing4} $case '*Check*'
}
$f.Fault=''
$f.Identity.Mac='00-00-11-22-33-01'
Reject-PingFixture4 {Set-ManagementPing4} 'mismatched station' '*identity changed*'
$f.Identity.Mac=$f.State.Mac
$f.State.OperatorWifiIP='10.77.40.0/24'
Reject-PingFixture4 {Set-ManagementPing4} 'source range' '*private IPv4*'
$f.State.OperatorWifiIP='10.77.40.111'
$f.Ssh.LocalPort='Any'
Reject-PingFixture4 {Set-ManagementPing4} 'wide TCP port' '*OpenSSH*'
$f.Ssh.LocalPort='22'
Assert-PingFixture4 (!$f.Writes -and !$f.Deletes) 'all failed preflights leave firewall unchanged'
Set-ManagementPing4
Set-ManagementPing4
Assert-PingFixture4 ($f.Writes -eq 1 -and $f.Deletes -eq 0 -and $f.Echo.RemoteAddress.Count -eq 2) 'idempotent public-profile station with reserved operator and Wi-Fi addresses'
$f.Echo.Description='foreign'
Reject-PingFixture4 {Set-ManagementPing4} 'same-name replacement' '*ownership*'
Reject-PingFixture4 {Remove-ManagementPing4} 'foreign removal' '*ownership*'
Assert-PingFixture4 ($f.Deletes -eq 0 -and $f.Echo.Description -ceq 'foreign') 'foreign rule is untouched'
$f.Echo.Description=$spec4.Description
$f.Ssh.RemoteAddress=@('10.77.40.175')
Reject-PingFixture4 {Set-ManagementPing4} 'changed SSH scope' '*differs from enrollment*'
Assert-PingFixture4 (!$f.Echo) 'stale Wi-Fi source cannot survive failed verification'
$f.State.Remove('OperatorWifiIP')
Set-ManagementPing4
Assert-PingFixture4 (($f.Echo.RemoteAddress -join ',') -ceq '10.77.40.175') 'legacy single-address enrollment'
$f.State.OperatorWifiIP='10.77.40.112'
$f.Ssh.RemoteAddress+='10.77.40.112'
Set-ManagementPing4
Assert-PingFixture4 (($f.Echo.RemoteAddress -join ',') -ceq '10.77.40.175,10.77.40.112') 'verified Wi-Fi change replaces stale rule'
Remove-ManagementPing4
foreach ($case in 'Wide','Protocol','Absent','Interrupted'){
    $f.Fault=$case
    $errorText=switch ($case){Wide{'*scope differs*'};Protocol{'*Echo Request*'};Absent{'*invalid management*'};Interrupted{'*interrupted add*'}}
    Reject-PingFixture4 {Set-ManagementPing4} $case $errorText
    Assert-PingFixture4 (!$f.Echo) "rollback after $case"
}
$f.Fault=''
Set-ManagementPing4
$f.State=$null
$f.Fault='Stuck'
Reject-PingFixture4 {Remove-ManagementPing4} 'ineffective removal' '*removal failed*'
$f.Fault=''
Remove-ManagementPing4
Remove-ManagementPing4
Assert-PingFixture4 (!$f.Echo -and $f.Deletes -eq $f.Writes) 'retryable cleanup after withdrawal without enrollment files'

function Remove-ManagementPing4 {$script:steps+='remove'}
function Set-FieldStationWifi($Seat,$OperatorIP,$Previous,$Address,$Fingerprint) {
    if ($Seat -cne 'PC-01' -or $OperatorIP -ne '10.0.0.2' -or $Address -ne '' -or $Previous -ne '10.0.0.3' -or $Fingerprint -cne 'expected'){throw 'Invalid input'}
    $script:steps+='update'
    if ($script:rollback){throw 'Restored prior addresses'}
    return 'updated'
}
function Set-ManagementPing4 {$script:steps+='refresh'}
$o=@{IP='10.0.0.2';Previous='10.0.0.3';Wifi='';Fingerprint='expected'}
$script:steps=@();$script:rollback=$false
Assert-PingFixture4 ((Set-StationWifiWithPing4 PC-01 $o) -eq 'updated' -and ($steps -join ',') -eq 'remove,update,refresh') 'wifi removal first closes management ping'
$script:steps=@();$script:rollback=$true
Reject-PingFixture4 {Set-StationWifiWithPing4 PC-01 $o} 'wifi rollback' '*Restored prior addresses*'
Assert-PingFixture4 (($steps -join ',') -eq 'remove,update,refresh') 'ping follows verified rollback state'
