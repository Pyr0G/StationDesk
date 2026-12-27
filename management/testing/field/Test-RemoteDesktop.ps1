#Requires -Version 5.1
# Synthetic station only. Intercept every OS/provider operation before exercising the code.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\..\Field\RemoteDesktop.ps1"
function Expect([bool]$Pass,[string]$Label) {if (!$Pass) {throw "FAIL $Label"}; "PASS $Label"}
function Reject([scriptblock]$Probe,[string]$Text) {
    try {$null=& $Probe} catch {
        if (!$_.Exception.Message.Contains($Text)) {throw}
        "PASS rejected $Text"
        return
    }
    throw "Accepted unexpected $Text"
}
$f=@{On=0;Rule=$null;Nla=1;Policy=$null;Profile='True';Offline=$false;Others=@()
    ConfigChanges=@();OtherMember=$false;Drift=$false;ForeignListener=$false;Stuck=$false}
$net=[pscustomobject]@{Address='10.77.40.101';OperatorIP='10.77.40.10';Alias='Ethernet';Mac='00-11-22-33-44-55'}
$f.Sources=@($net.OperatorIP)
$fake=Join-Path ([IO.Path]::GetTempPath()) ('field-rdp-'+[guid]::NewGuid().ToString('N'))
$machine='75db9aff-ac43-445a-be77-e66c5f8c5f5e'
function Get-FieldInstall {return $fake}
function Assert-FieldConsole($Seat) {if ($Seat -cne 'PC-01') {throw 'Expected PC-01'}}
function Test-FieldStation($Seat) {if ($f.Offline) {throw 'Offline test'};return $net}
function Get-FieldAdapters {return $net}
function Get-ItemPropertyValue($LiteralPath,$Name) {
    switch ($Name) {
        MachineGuid {$machine}
        PortNumber {3389}
        fDenyTSConnections {1-$f.On}
        default {throw 'Unexpected registry access.'}
    }
}
function Get-ItemProperty($LiteralPath) {
    if ($f.MissingPolicy) {throw [System.Management.Automation.ItemNotFoundException]::new()}
    if ($f.Denied) {throw [UnauthorizedAccessException]::new('Access denied')}
    [pscustomobject]@{fDenyTSConnections=$f.Policy}
}
function Get-LocalGroupMember($SID) {
    if ($SID -eq 'S-1-5-32-544') {[pscustomobject]@{SID=[pscustomobject]@{Value='S-1-5-21-1-2-3-500'}}}
    elseif ($f.OtherMember) {[pscustomobject]@{SID=[pscustomobject]@{Value='S-1-5-21-1-2-3-1000'}}}
}
function Get-Service($Name) {if ($Name -ne 'TermService') {throw 'Unexpected service'};[pscustomobject]@{StartType='Manual'}}
function Get-CimInstance($ClassName,$Namespace,$Filter) {
    if ($ClassName -eq 'Win32_Service') {return [pscustomobject]@{State='Running';ProcessId=501;PathName="$([Environment]::SystemDirectory)\svchost.exe -k NetworkService"}}
    if ($Namespace -ne 'root\cimv2\TerminalServices') {throw 'Unexpected WMI namespace'}
    switch ($ClassName) {
        Win32_TerminalServiceSetting {[pscustomobject]@{AllowTSConnections=$f.On;PolicySourceAllowTSConnections=0}}
        Win32_TSGeneralSetting {[pscustomobject]@{UserAuthenticationRequired=$f.Nla;SecurityLayer=1}}
        default {throw 'Unexpected WMI class'}
    }
}
function Invoke-CimMethod($InputObject,$MethodName,$Arguments) {
    if ($MethodName -ne 'SetAllowTSConnections' -or $Arguments.ModifyFirewallException -ne 0 -or
        $Arguments.AllowTSConnections -notin 0,1) {throw 'Unexpected WMI write.'}
    $f.On=[int]$Arguments.AllowTSConnections
    $f.ConfigChanges+=$f.On
    [pscustomobject]@{ReturnValue=0}
}
function Get-NetTCPConnection($State) {
    if ($f.On -or $f.ForeignListener) {
        [pscustomobject]@{LocalPort=3389;LocalAddress='0.0.0.0';OwningProcess=if($f.ForeignListener){909}else{501}}
    }
}
function Get-NetFirewallProfile($PolicyStore) {
    foreach ($n in 1..3) {[pscustomobject]@{Enabled=$f.Profile;DefaultInboundAction='Block'}}
}
function Get-NetFirewallRule($PolicyStore,$Direction,$Enabled,$Action) {
    [pscustomobject]@{Name='Existing-SSH';Protocol='TCP';LocalPort='22'}
    if ($f.Rule) {$f.Rule}
    $f.Others
}
function Get-NetFirewallPortFilter($AssociatedNetFirewallRule,$PolicyStore) {$AssociatedNetFirewallRule}
function Get-NetFirewallServiceFilter($AssociatedNetFirewallRule,$PolicyStore) {$AssociatedNetFirewallRule}
function Get-NetFirewallApplicationFilter($AssociatedNetFirewallRule,$PolicyStore) {$AssociatedNetFirewallRule}
function Get-NetFirewallInterfaceFilter($AssociatedNetFirewallRule,$PolicyStore) {$AssociatedNetFirewallRule}
function Get-NetFirewallInterfaceTypeFilter($AssociatedNetFirewallRule,$PolicyStore) {$AssociatedNetFirewallRule}
function Get-NetFirewallAddressFilter($AssociatedNetFirewallRule,$PolicyStore) {
    if ($f.Drift){return [pscustomobject]@{LocalAddress=$net.Address;RemoteAddress='Any'}}
    $AssociatedNetFirewallRule
}
function New-NetFirewallRule($Name,$DisplayName,$PolicyStore,$Direction,$Action,$Enabled,$EdgeTraversalPolicy,
        $Profile,$Protocol,$LocalPort,$Program,$Service,$InterfaceAlias,$InterfaceType,$LocalAddress,$RemoteAddress) {
    if ($f.Rule -or $Name -cnotmatch '^StationDesk-RDP-[0-9a-f]{32}\z' -or $PolicyStore -ne 'PersistentStore' -or
        $Direction -ne 'Inbound' -or $Action -ne 'Allow' -or $Enabled -ne 'True' -or $Profile -ne 'Any' -or
        $EdgeTraversalPolicy -ne 'Block' -or $Protocol -ne 'TCP' -or $LocalPort -ne 3389 -or
        $Service -ne 'TermService' -or $InterfaceType -ne 'Wired' -or $InterfaceAlias -ne $net.Alias -or
        $LocalAddress -ne $net.Address -or @($RemoteAddress).Count -ne $f.Sources.Count -or
        ($RemoteAddress -join ',') -cne ($f.Sources -join ',')) {throw 'Unexpected rule creation.'}
    $f.Rule=[pscustomobject]$PSBoundParameters
}
function Remove-NetFirewallRule($Name,$PolicyStore,$Confirm) {
    if (!$f.Rule -or $f.Rule.Name -cne $Name -or $PolicyStore -ne 'PersistentStore') {throw 'Wrong firewall rule.'}
    if ($f.Stuck) {throw 'Simulated cleanup failure'}
    $f.Rule=$null
}
function Remove-Item($LiteralPath,[switch]$Force) {
    if ($LiteralPath -cne (Join-Path $fake 'StationDeskRdp.txt')) {throw 'Unexpected cleanup.'}
    [IO.File]::Delete($LiteralPath)
}
function Start-Sleep {}
$oldSession=$env:SESSIONNAME
try {
    $env:SESSIONNAME='Console'
    $null=New-Item -ItemType Directory -Path $fake
    $fixture=[ordered]@{Host='PC-01';Admin='administrator';OperatorIP=$net.OperatorIP;Address=$net.Address;Alias=$net.Alias;Mac=$net.Mac}
    [IO.File]::WriteAllText("$fake\ManagementState.json",($fixture | ConvertTo-Json))
    $enable={Invoke-FieldRemoteDesktop -Seat PC-01 -Mode Enable}
    $disable={Invoke-FieldRemoteDesktop -Seat PC-01 -Mode Disable}
    $check={Invoke-FieldRemoteDesktop -Seat PC-01 -Mode Check}
    Expect ((& $check) -like '*RDP is off*' -and !(Test-FieldRemoteDesktopManaged PC-01)) 'default closed'
    Reject {Invoke-FieldRemoteDesktop -Seat PC-02 -Mode Enable} 'Expected PC-01'
    $env:SESSIONNAME='RDP-Tcp#1'
    Reject $enable 'physical station'
    $env:SESSIONNAME='Console'
    $f.Nla=0
    Reject $enable 'Network Level Authentication'
    $f.Nla=1;$f.Policy=1
    Reject $enable 'managed by policy'
    $f.Policy=$null;$f.Denied=$true
    Reject $enable 'Access denied'
    $f.Denied=$false;$f.MissingPolicy=$true;$f.Profile='False'
    Reject $enable 'Windows Firewall'
    $f.Profile='True';$f.OtherMember=$true
    Reject $enable 'Remote Desktop Users'
    $f.OtherMember=$false;$f.On=1
    Reject $enable 'Unexpected RDP state'
    Reject $disable 'outside StationDesk'
    $f.On=0;$f.ForeignListener=$true
    Reject $enable 'TCP 3389 listener'
    $f.ForeignListener=$false
    $f.Others=@([pscustomobject]@{Name='Block';LocalPort='*';Protocol='Any';Action='Block';Service='Any';Program='Any'})
    Reject $enable 'may block'
    foreach ($port in '3389','3380-3390','Any','DynamicTarget') {
        $f.Others=@([pscustomobject]@{Name='Broad';LocalPort=$port;Protocol='UDP';Service='Any';Program='Any'})
        Reject $enable 'may already expose'
    }
    $f.Others=@([pscustomobject]@{Name='Existing UPnP';LocalPort='Any';Protocol='TCP';Service='Any';Program='System';Action='Allow'})
    Assert-FieldRdpFirewall $net ''
    $f.Others[0].Program='svchost.exe'
    Reject $enable 'may already expose'
    $f.Others=@()
    Expect (!$f.ConfigChanges.Count -and !$f.Rule -and !(Test-FieldRemoteDesktopManaged PC-01)) 'failed preflight leaves configuration intact'
    $f.Drift=$true
    Reject $enable 'rolled back'
    Expect (!$f.On -and !$f.Rule -and !(Test-FieldRemoteDesktopManaged PC-01)) 'rollback changed effective scope'
    $f.Drift=$false
    $out=@(& $enable)
    Expect ($out.Count -eq 1 -and $out[0] -like 'PASS PC-01*10.77.40.10 to 10.77.40.101*' -and (Test-FieldRemoteDesktopManaged PC-01)) 'NLA and single wired operator path'
    $n=$f.ConfigChanges.Count
    Expect ((& $check) -like 'PASS PC-01*' -and (& $enable) -like 'PASS PC-01*' -and $n -eq $f.ConfigChanges.Count) 'read-only check and idempotent enable'
    $f.Drift=$true
    Reject $check 'differs from'
    $f.Drift=$false;$f.Offline=$true;$f.Stuck=$true
    Reject $disable 'cleanup needs local review'
    Expect (!$f.On -and (Test-FieldRemoteDesktopManaged PC-01)) 'turns off listener while retaining retry marker'
    $f.Stuck=$false
    Expect ((& $disable) -like 'PASS PC-01*disabled*' -and !$f.Rule -and !(Test-FieldRemoteDesktopManaged PC-01)) 'offline teardown'
    $f.Offline=$false
    $n=$f.ConfigChanges.Count
    foreach ($bad in $null,'',$net.OperatorIP,$net.Address,'10.77.40.255','192.0.2.1','10.77.40.12/24',@('10.77.40.12','10.77.40.13')) {
        $fixture.OperatorWifiIP=$bad
        [IO.File]::WriteAllText("$fake\ManagementState.json",($fixture | ConvertTo-Json))
        Reject $enable 'Invalid operator'
    }
    Expect ($n -eq $f.ConfigChanges.Count -and !$f.Rule -and !(Test-FieldRemoteDesktopManaged PC-01)) 'invalid Wi-Fi enrollment leaves RDP closed'
    $wifi='10.77.40.12'
    $fixture.OperatorWifiIP=$wifi
    [IO.File]::WriteAllText("$fake\ManagementState.json",($fixture | ConvertTo-Json))
    $f.Sources=@($net.OperatorIP,$wifi)
    Expect ((& $enable) -like 'PASS PC-01*10.77.40.10, 10.77.40.12 to 10.77.40.101*') 'two operator addresses on one wired station rule'
    $f.Rule.RemoteAddress=@($wifi,$net.OperatorIP)
    Expect ((& $check) -like 'PASS PC-01*') 'firewall address order is immaterial'
    foreach ($wrong in $net.OperatorIP,$wifi,@($wifi,$wifi),@($net.OperatorIP,'Any'),@($net.OperatorIP,$wifi,'10.77.40.13')) {
        $f.Rule.RemoteAddress=$wrong
        Reject $check 'differs from'
    }
    $f.Rule.RemoteAddress=$f.Sources
    $f.Rule.InterfaceType='Wireless'
    Reject $check 'differs from'
    $f.Rule.InterfaceType='Wired'
    $fixture.Remove('OperatorWifiIP')
    [IO.File]::WriteAllText("$fake\ManagementState.json",($fixture | ConvertTo-Json))
    Reject $check 'differs from'
    Expect ((& $disable) -like 'PASS PC-01*disabled*' -and !$f.Rule -and !(Test-FieldRemoteDesktopManaged PC-01)) 'dual-address cleanup after state change'
    [IO.File]::WriteAllText("$fake\StationDeskRdp.txt",'foreign')
    Reject $disable 'marker does not match'
} finally {
    $env:SESSIONNAME=$oldSession
    [IO.File]::Delete("$fake\ManagementState.json")
    [IO.File]::Delete("$fake\StationDeskRdp.txt")
    [IO.Directory]::Delete($fake,$false)
}
