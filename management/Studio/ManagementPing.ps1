#Requires -Version 5.1
# Client setup only. Use with Games.ps1. The firewall rule carries its own
# machine-specific ownership marker so cleanup still works after withdrawal.
function Get-ManagementPingSpec4 {
    $machine=[guid](Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Cryptography' MachineGuid -ErrorAction Stop)
    if ($machine -eq [guid]::Empty){throw 'Missing Windows installation identity.'}
    return @{
        Name='StationDesk-Management-ICMPv4';Group='StationDesk Management'
        Description="StationDesk IPv4 echo v1 / $machine"
        Machine=$machine;Seat=[Environment]::MachineName
    }
}

function Read-ManagementPingFile4([string]$Name) {
    $path="C:\Program Files\Station Maintenance\$Name.json"
    Assert-StudioGamePath $path
    $acl=Get-Acl -LiteralPath $path -ErrorAction Stop
    $trusted='S-1-5-18','S-1-5-32-544'
    $rules=$acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    if (!$acl.AreAccessRulesProtected -or $rules.Count -ne 2 -or
        $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted){throw 'Check station enrollment file protection.'}
    foreach ($sid in $trusted) {
        if (@($rules | Where-Object {$_.IdentityReference.Value -eq $sid -and $_.AccessControlType -eq 'Allow' -and
            $_.FileSystemRights -eq 'FullControl'}).Count -ne 1){throw 'Check station enrollment permissions.'}
    }
    return [Text.Encoding]::UTF8.GetString((Read-StudioGameBytes $path 16384)).TrimStart([char]0xfeff) | ConvertFrom-Json
}

function Get-ManagementPingNetwork4($Spec) {
    $m=Read-ManagementPingFile4 ManagementState
    $id=Read-ManagementPingFile4 StationIdentity
    if ($Spec.Seat -cnotmatch '^PC-(?:0[1-9]|1[0-5])\z' -or $m.Version -ne 1 -or [guid]$m.MachineGuid -ne $Spec.Machine -or
        $m.Host -cne $Spec.Seat -or $m.Admin -ine 'administrator' -or $m.Mac -notmatch '^(?:[0-9a-f]{2}-){5}[0-9a-f]{2}\z' -or
        $id.Fingerprint -cnotmatch '^SHA256:[A-Za-z0-9+/]{43}\z' -or $m.Alias -isnot [string] -or !$m.Alias -or
        [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($m.Alias)){throw 'Invalid enrolled station for management ping.'}
    foreach ($key in 'Host','Address','Mac','Admin','OperatorIP') {
        if ($m.$key -isnot [string] -or $id.$key -isnot [string] -or $id.$key -cne $m.$key){throw 'Station identity changed.'}
    }
    $sources=@($m.OperatorIP)
    if ($m.PSObject.Properties['OperatorWifiIP']){
        if ($m.OperatorWifiIP -isnot [string] -or $m.OperatorWifiIP -ceq $m.OperatorIP){throw 'Invalid operator Wi-Fi address.'}
        $sources+=$m.OperatorWifiIP
    }
    foreach ($ip in @($m.Address)+$sources) {
        $address=$null
        if ($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
            $ip -match '\.(0|255)\z' -or ![ipaddress]::TryParse($ip,[ref]$address) -or $address.ToString() -cne $ip){
            throw 'Invalid private IPv4 reservation.'
        }
    }
    $nic=Get-NetAdapter -Name $m.Alias -ErrorAction Stop
    if ($m.Address -in $sources -or @($nic).Count -ne 1 -or $nic.Name -cne $m.Alias -or $nic.Status -ne 'Up' -or
        $nic.InterfaceType -ne 6 -or !$nic.HardwareInterface -or $nic.Virtual -or $nic.MacAddress -ine $m.Mac){
        throw 'Check the enrolled Ethernet adapter.'
    }
    $ips=@(Get-NetIPAddress -InterfaceIndex $nic.InterfaceIndex -AddressFamily IPv4 -AddressState Preferred -ErrorAction Stop |
        Where-Object {!$_.SkipAsSource})
    if ($ips.Count -ne 1 -or $ips[0].IPAddress -cne $m.Address){throw 'Check the station Ethernet reservation.'}
    $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore -ErrorAction Stop)
    if ($profiles.Count -ne 3 -or @($profiles | Where-Object {
        $_.Enabled -ne 'True' -or $_.DefaultInboundAction -eq 'Allow' -or $_.AllowInboundRules -eq 'False' -or
        $_.AllowLocalFirewallRules -eq 'False' -or $_.DisabledInterfaceAliases -contains $m.Alias -or $_.DisabledInterfaceAliases -contains '*'
    }).Count){throw 'Check local firewall policy on the enrolled adapter.'}
    $net=@{Alias=$m.Alias;Address=$m.Address;Sources=$sources}
    $ssh=Get-NetFirewallRule -Name 'Station12-Operator-SSH' -PolicyStore ActiveStore -ErrorAction Stop
    Assert-ManagementPingScope4 $ssh ActiveStore $net -Ssh
    return $net
}

function Assert-ManagementPingScope4($Rule,[string]$Store,$Network,[switch]$Ssh) {
    if (!$Rule -or @($Rule).Count -ne 1 -or $Rule.Enabled -ne 'True' -or $Rule.Action -ne 'Allow' -or
        $Rule.Direction -ne 'Inbound' -or $Rule.Profile -ne 'Any' -or $Rule.PrimaryStatus -ne 'OK' -or
        $Rule.PolicyStoreSourceType -ne 'Local' -or $Rule.EdgeTraversalPolicy -ne 'Block'){throw 'Missing or invalid management firewall rule.'}
    $query=@{AssociatedNetFirewallRule=$Rule;PolicyStore=$Store;ErrorAction='Stop'}
    $p=Get-NetFirewallPortFilter @query
    $a=Get-NetFirewallAddressFilter @query
    $i=Get-NetFirewallInterfaceFilter @query
    if (@($p).Count -ne 1 -or @($a).Count -ne 1 -or @($i).Count -ne 1 -or
        ($i.InterfaceAlias -join ',') -cne $Network.Alias -or ($a.LocalAddress -join ',') -cne $Network.Address -or
        @($a.RemoteAddress).Count -ne $Network.Sources.Count -or
        (($a.RemoteAddress | Sort-Object) -join ',') -cne (($Network.Sources | Sort-Object) -join ',')){
        throw 'Management firewall scope differs from enrollment.'
    }
    if ($Ssh){
        $app=Get-NetFirewallApplicationFilter @query
        if ($Rule.Name -cne 'Station12-Operator-SSH' -or $p.Protocol -notin 'TCP','6' -or ($p.LocalPort -join ',') -cne '22' -or
            @($app).Count -ne 1 -or [Environment]::ExpandEnvironmentVariables([string]$app.Program) -ine "$([Environment]::SystemDirectory)\OpenSSH\sshd.exe"){
            throw 'Check the enrolled OpenSSH rule.'
        }
    } else {
        $type=Get-NetFirewallInterfaceTypeFilter @query
        if (@($type).Count -ne 1 -or ($type.InterfaceType -join ',') -ne 'Wired' -or
            $p.Protocol -notin 'ICMPv4','1' -or ($p.IcmpType -join ',') -cne '8:0'){throw 'Expected only wired IPv4 Echo Request.'}
    }
}

function Get-ManagementPingRule4($Spec,[string]$Store) {
    # A prefix query permits an empty result without suppressing provider failures.
    $rows=@(Get-NetFirewallRule -Name ($Spec.Name+'*') -PolicyStore $Store -ErrorAction Stop | Where-Object Name -EQ $Spec.Name)
    if (!$rows.Count){return}
    $r=$rows[0]
    if ($rows.Count -ne 1 -or $r.Name -cne $Spec.Name -or $r.Group -cne $Spec.Group -or
        $r.Description -cne $Spec.Description -or $r.PolicyStoreSourceType -ne 'Local'){throw 'Management ping rule ownership conflict.'}
    return $r
}

function Remove-ManagementPing4 {
    $ErrorActionPreference='Stop'
    $spec=Get-ManagementPingSpec4
    if (Get-ManagementPingRule4 $spec PersistentStore) {
        Remove-NetFirewallRule -PolicyStore PersistentStore -Name $spec.Name -Confirm:$false -ErrorAction Stop
        if (Get-ManagementPingRule4 $spec PersistentStore){throw 'Management ping rule removal failed.'}
    }
    if (Get-ManagementPingRule4 $spec ActiveStore){throw 'Management ping rule is still active.'}
}

function Set-ManagementPing4 {
    $ErrorActionPreference='Stop'
    $spec=Get-ManagementPingSpec4
    $owned=Get-ManagementPingRule4 $spec PersistentStore
    try {
        $net=Get-ManagementPingNetwork4 $spec
        if ($owned){
            try {
                Assert-ManagementPingScope4 $owned PersistentStore $net
                Assert-ManagementPingScope4 (Get-ManagementPingRule4 $spec ActiveStore) ActiveStore $net
                return
            } catch {Remove-ManagementPing4}
        } elseif (Get-ManagementPingRule4 $spec ActiveStore){throw 'Unexpected active management ping rule.'}
        $params=@{
            Name=$spec.Name;Group=$spec.Group;Description=$spec.Description;DisplayName='StationDesk - management ping'
            PolicyStore='PersistentStore';Direction='Inbound';Action='Allow';Enabled='True';EdgeTraversalPolicy='Block'
            Profile='Any';Protocol='ICMPv4';IcmpType='8:0';InterfaceType='Wired';InterfaceAlias=$net.Alias
            LocalAddress=$net.Address;RemoteAddress=$net.Sources
        }
        $null=New-NetFirewallRule @params -ErrorAction Stop
        foreach ($store in 'PersistentStore','ActiveStore'){
            Assert-ManagementPingScope4 (Get-ManagementPingRule4 $spec $store) $store $net
        }
    } catch {
        # A stale rule must never retain a previous operator address.
        $failure=$_.Exception.Message
        try {Remove-ManagementPing4} catch {throw "$failure Ping cleanup needs review. $($_.Exception.Message)"}
        throw $failure
    }
}

function Set-StationWifiWithPing4([string]$Seat,$Options) {
    # Keep the existing field lock across the entire change, including rollback.
    # Set-FieldStationWifi reenters it on the same thread.
    $gate=[Threading.Mutex]::new($false,'Local\StationDesk-Field-RDP')
    $held=$false
    try {
        try {$held=$gate.WaitOne(0)}catch [Threading.AbandonedMutexException] {$held=$true}
        if (!$held){throw 'Another RDP or network change is in progress.'}
        Remove-ManagementPing4
        try {
            $result=Set-FieldStationWifi -Seat $Seat -OperatorIP $Options.IP -Previous $Options.Previous -Address $Options.Wifi -Fingerprint $Options.Fingerprint
        } catch {
            $reason=$_.Exception.Message
            try {Set-ManagementPing4} catch {throw "$reason Review management ping locally."}
            throw $reason
        }
        try {Set-ManagementPing4}
        catch {throw "Address update succeeded. Review management ping. $($_.Exception.Message)"}
        return $result
    } finally {
        if ($held){$gate.ReleaseMutex()}
        $gate.Dispose()
    }
}
