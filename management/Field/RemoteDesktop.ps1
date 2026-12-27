#Requires -Version 5.1
# Dot-source beside Station.ps1. Only a local, elevated operator can change RDP.
# Leave the captured image, NLA, group memberships, default firewall group and SSH alone.

function Get-FieldRdpMarker([string]$Seat) {
    $ErrorActionPreference='Stop'
    Assert-FieldConsole $Seat
    if ($env:SESSIONNAME -like 'RDP-*') {throw 'Use the physical station console.'}
    $file=Join-Path (Get-FieldInstall) 'StationDeskRdp.txt'
    $machine=[guid](Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Cryptography' MachineGuid)
    $prefix="v1|$Seat|$machine|"
    $rule=''
    if (Test-Path -LiteralPath $file) {
        $item=Get-Item -LiteralPath $file -Force
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 150) {
            throw 'Unexpected RDP recovery marker. Review the installation locally.'
        }
        $text=[IO.File]::ReadAllText($file)
        if (!$text.StartsWith($prefix,[StringComparison]::Ordinal) -or $text.Substring($prefix.Length) -cnotmatch '^StationDesk-RDP-[0-9a-f]{32}\z') {
            throw 'RDP recovery marker does not match this station. Review locally.'
        }
        $rule=$text.Substring($prefix.Length)
    }
    [pscustomobject]@{File=$file;Prefix=$prefix;Rule=$rule}
}

function Test-FieldRemoteDesktopManaged([string]$Seat) {
    return [bool](Get-FieldRdpMarker $Seat).Rule
}

function New-FieldRdpMarker($Marker) {
    $name='StationDesk-RDP-'+[guid]::NewGuid().ToString('N')
    $bytes=[Text.Encoding]::ASCII.GetBytes($Marker.Prefix+$name)
    $file=[IO.File]::Open($Marker.File,'CreateNew','Write','None')
    try {$file.Write($bytes,0,$bytes.Length);$file.Flush($true)} finally {$file.Dispose()}
    $Marker.Rule=$name
}

function Get-FieldRdpConfig {
    $ts=Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TerminalServiceSetting -ErrorAction Stop
    if (@($ts).Count -ne 1 -or $ts.AllowTSConnections -notin 0,1) {throw 'Cannot determine local Remote Desktop state.'}
    return $ts
}

function Set-FieldRdpConnections([bool]$Allow) {
    # Never toggle Windows' general Remote Desktop firewall exceptions.
    $result=Invoke-CimMethod -InputObject (Get-FieldRdpConfig) -MethodName SetAllowTSConnections -Arguments @{
        AllowTSConnections=[uint32]$Allow; ModifyFirewallException=[uint32]0
    } -ErrorAction Stop
    if ($result.ReturnValue -ne 0) {throw "Windows rejected the Remote Desktop setting ($($result.ReturnValue)). Check local policy."}
}

function Get-FieldRdpListenerSettings {
    $setting=Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TSGeneralSetting -Filter "TerminalName='RDP-tcp'" -ErrorAction Stop
    if (@($setting).Count -ne 1 -or $setting.UserAuthenticationRequired -ne 1 -or $setting.SecurityLayer -notin 1,2) {
        throw 'Require Network Level Authentication and negotiated or TLS security on RDP-Tcp before enabling support.'
    }
    return $setting
}

function Get-FieldRdpCertificate($Setting) {
    # The WMI thumbprint selects the active certificate. Do not guess by subject or latest date.
    $thumb=([string]$Setting.SSLCertificateSHA1Hash).Replace(' ','').ToUpperInvariant()
    if ($thumb -cmatch '^[0-9A-F]{40}\z' -and $Setting.SSLCertificateSHA1HashType -in 1,2,3) {
        foreach ($store in 'Remote Desktop','My') {
            $cert=Get-Item -LiteralPath "Cert:\LocalMachine\$store\$thumb" -ErrorAction SilentlyContinue
            if ($cert -and $cert.Thumbprint -eq $thumb -and $cert.NotBefore -le (Get-Date) -and $cert.NotAfter -gt (Get-Date)) {
                $sha=[Security.Cryptography.SHA256]::Create()
                try {$digest=[BitConverter]::ToString($sha.ComputeHash($cert.RawData)).Replace('-','')} finally {$sha.Dispose()}
                return "RDP certificate SHA-256 $digest  /  Windows thumbprint $thumb"
            }
        }
    }
    return 'RDP certificate unavailable. Check again before connecting. Do not accept an unverified certificate.'
}

function Get-FieldRdpNetwork([string]$Seat) {
    # The pinned Stage 12 verifier checks ACLs, the station identity, operator, active adapter and SSH.
    $verified=Test-FieldStation -Seat $Seat
    $state=[IO.File]::ReadAllText((Join-Path (Get-FieldInstall) 'ManagementState.json')) | ConvertFrom-Json
    $nic=@(Get-FieldAdapters | Where-Object {$_.Alias -ceq $state.Alias -and $_.Address -ceq $state.Address -and $_.Mac -eq $state.Mac})
    if ($state.Host -cne $Seat -or $state.Admin -ine 'administrator' -or $nic.Count -ne 1 -or
        $verified.Address -cne $state.Address -or $verified.Mac -ine $state.Mac -or $state.OperatorIP -isnot [string]) {
        throw 'Check the enrolled seat, Ethernet reservation and operator address.'
    }
    $sources=@($state.OperatorIP)
    if ($state.PSObject.Properties['OperatorWifiIP']) {
        if ($state.OperatorWifiIP -isnot [string] -or $state.OperatorWifiIP -ceq $state.OperatorIP) {
            throw 'Invalid operator Wi-Fi address.'
        }
        $sources+=$state.OperatorWifiIP
    }
    foreach ($ip in $sources) {
        $address=$null
        if ($ip -ceq $state.Address -or $ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
            $ip -match '\.(0|255)$' -or ![ipaddress]::TryParse($ip,[ref]$address) -or $address.ToString() -cne $ip) {
            throw 'Invalid operator address. Check the station enrollment.'
        }
    }
    $admin=@(Get-LocalGroupMember -SID 'S-1-5-32-544')
    if ($admin.Count -ne 1 -or $admin[0].SID.Value -notmatch '-500$' -or @(Get-LocalGroupMember -SID 'S-1-5-32-555').Count) {
        throw 'Review Administrators and Remote Desktop Users. Only the built-in Administrator should have event access.'
    }
    [pscustomobject]@{Alias=$state.Alias;Address=$state.Address;Sources=$sources}
}

function Assert-FieldRdpPolicy([bool]$Enabled) {
    $policy='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $local='HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
    $ts=Get-FieldRdpConfig
    try {$override=(Get-ItemProperty -LiteralPath $policy -ErrorAction Stop).fDenyTSConnections}
    catch [System.Management.Automation.ItemNotFoundException] {$override=$null}
    if ($null -ne $override -or $ts.PolicySourceAllowTSConnections -ne 0) {
        throw 'Remote Desktop is managed by policy. Have the administrator review it before proceeding.'
    }
    if ($ts.AllowTSConnections -ne [int]$Enabled -or (Get-ItemPropertyValue -LiteralPath $local -Name fDenyTSConnections) -ne [int](!$Enabled)) {
        throw 'Unexpected RDP state. Review the existing configuration locally.'
    }
    if ((Get-ItemPropertyValue -LiteralPath "$local\WinStations\RDP-Tcp" -Name PortNumber) -ne 3389 -or
        (Get-Service TermService).StartType -eq 'Disabled') {throw 'Expected the Windows Remote Desktop service and standard port 3389.'}
    $null=Get-FieldRdpListenerSettings
}

function Test-FieldRdpPort($Filter) {
    if ([string]$Filter.Protocol -notin 'TCP','UDP','6','17','Any','256','*','') {return $false}
    foreach ($value in ($Filter.LocalPort -join ',').Split(',')) {
        $part=$value.Trim()
        if ($part -match '^\d+$') {if ([int]$part -eq 3389) {return $true};continue}
        if ($part -match '^(\d+)\s*-\s*(\d+)$') {
            if ([int]$Matches[1] -le 3389 -and [int]$Matches[2] -ge 3389) {return $true}
            continue
        }
        # Inspect wildcard and dynamic port keywords conservatively.
        return $true
    }
    return $false
}

function Assert-FieldRdpFirewall($Network,[string]$RuleName) {
    $profiles=@(Get-NetFirewallProfile -PolicyStore ActiveStore)
    if ($profiles.Count -ne 3 -or @($profiles | Where-Object {
        $_.Enabled -ne 'True' -or $_.DefaultInboundAction -eq 'Allow' -or $_.AllowInboundRules -eq 'False' -or
        $_.AllowLocalFirewallRules -eq 'False' -or $_.DisabledInterfaceAliases -contains $Network.Alias -or $_.DisabledInterfaceAliases -contains '*'
    }).Count) {throw 'Check Windows Firewall, default inbound blocking and local rules on all profiles.'}
    $program=Join-Path ([Environment]::SystemDirectory) 'svchost.exe'
    $hostPath=[Environment]::ExpandEnvironmentVariables([string](Get-CimInstance Win32_Service -Filter "Name='TermService'").PathName)
    if ($hostPath -notmatch ('^"?'+[regex]::Escape($program)+'"?(?:\s|$)')) {throw 'Expected the Windows service host for Remote Desktop.'}
    $own=0
    $rules=@(Get-NetFirewallRule -PolicyStore ActiveStore -Direction Inbound -Enabled True)
    if (!$rules.Count) {throw 'Cannot verify the effective inbound firewall rules.'}
    foreach ($r in $rules) {
        $p=Get-NetFirewallPortFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        if (@($p).Count -ne 1) {throw "Cannot determine firewall port scope for $($r.Name)."}
        if (!(Test-FieldRdpPort $p)) {continue}
        $svc=Get-NetFirewallServiceFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        if (@($svc).Count -ne 1) {throw "Cannot determine firewall service scope for $($r.Name)."}
        if ([string]$svc.Service -notin 'Any','*','','TermService') {continue}
        $app=Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        if (@($app).Count -ne 1) {throw "Cannot determine firewall program scope for $($r.Name)."}
        if (($app.Package -and $app.Package -notin 'Any','*') -or ($r.PackageFamilyName -and $r.PackageFamilyName -notin 'Any','*')) {continue}
        $exe=[Environment]::ExpandEnvironmentVariables([string]$app.Program).Trim('"')
        # A filter for the System process cannot match the verified TermService host.
        if ($exe -notin 'Any','*','',$program,'svchost.exe') {continue}
        if ($r.Action -eq 'Block') {
            if ($p.Protocol -in 'UDP','17') {continue}
            throw "An existing rule may block RDP ($($r.Name)). Review it locally."
        }
        if (!$RuleName -or $r.Name -cne $RuleName) {throw "An existing rule may already expose RDP ($($r.Name)). Review it locally."}
        $a=Get-NetFirewallAddressFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        $i=Get-NetFirewallInterfaceFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        $type=Get-NetFirewallInterfaceTypeFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        if (@($a).Count -ne 1 -or $r.Action -ne 'Allow' -or ($type.InterfaceType -join ',') -ne 'Wired' -or
            $r.Profile -ne 'Any' -or $r.EdgeTraversalPolicy -ne 'Block' -or $exe -ine $program -or
            $svc.Service -ine 'TermService' -or $p.Protocol -notin 'TCP','6' -or ($p.LocalPort -join ',') -cne '3389' -or
            ($a.LocalAddress -join ',') -cne $Network.Address -or @($a.RemoteAddress).Count -ne $Network.Sources.Count -or
            (($a.RemoteAddress | Sort-Object) -join ',') -cne (($Network.Sources | Sort-Object) -join ',') -or
            ($i.InterfaceAlias -join ',') -ine $Network.Alias) {throw 'Effective RDP firewall rule differs from the reserved TCP path.'}
        $own++
    }
    if ($own -ne [int][bool]$RuleName) {throw 'The operator-only Remote Desktop rule is missing or ambiguous.'}
}

function Wait-FieldRdpListener([bool]$Enabled,$Network) {
    for ($i=0;$i -lt 24;$i++) {
        $sockets=@(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object LocalPort -eq 3389)
        if (!$Enabled -and !$sockets.Count) {return}
        if ($Enabled -and $sockets.Count) {
            $service=Get-CimInstance Win32_Service -Filter "Name='TermService'"
            if ($service.State -ne 'Running' -or !($sockets.LocalAddress -contains '0.0.0.0' -or
                $sockets.LocalAddress -contains $Network.Address) -or @($sockets | Where-Object OwningProcess -ne $service.ProcessId).Count) {
                throw 'Expected only the Windows RDP service listening on TCP 3389.'
            }
            return
        }
        Start-Sleep -Milliseconds 500
    }
    throw "TCP 3389 listener did not reach the requested state. Expected listening = $Enabled."
}

function Add-FieldRdpRule($Network,[string]$RuleName) {
    $params=@{
        Name=$RuleName;DisplayName='StationDesk - operator RDP';PolicyStore='PersistentStore'
        Direction='Inbound';Action='Allow';Enabled='True';EdgeTraversalPolicy='Block';Profile='Any'
        Protocol='TCP';LocalPort=3389;Program=(Join-Path ([Environment]::SystemDirectory) 'svchost.exe')
        Service='TermService';InterfaceAlias=$Network.Alias;InterfaceType='Wired'
        LocalAddress=$Network.Address;RemoteAddress=$Network.Sources
    }
    $null=New-NetFirewallRule @params
}

function Remove-FieldRdpRule([string]$RuleName) {
    # Never act on a wildcard, a built-in rule or another operator's original configuration.
    if ($RuleName -cnotmatch '^StationDesk-RDP-[0-9a-f]{32}\z') {throw 'Expected the reserved RDP rule name.'}
    if (Get-NetFirewallRule -PolicyStore PersistentStore | Where-Object Name -ceq $RuleName) {
        Remove-NetFirewallRule -PolicyStore PersistentStore -Name $RuleName -Confirm:$false -ErrorAction Stop
    }
    if (Get-NetFirewallRule -PolicyStore ActiveStore | Where-Object Name -ceq $RuleName) {throw 'The event RDP rule is still active.'}
}

function Close-FieldRemoteDesktop($Marker) {
    # Try both controls even when a provider fails. Keep the marker until verified.
    $problems=@()
    try {Remove-FieldRdpRule $Marker.Rule} catch {$problems+=$_.Exception.Message}
    try {
        if ((Get-FieldRdpConfig).AllowTSConnections -ne 0) {Set-FieldRdpConnections $false}
        Wait-FieldRdpListener $false
        if ((Get-FieldRdpConfig).AllowTSConnections -ne 0 -or
            (Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections) -ne 1) {
            throw 'Windows still allows Remote Desktop connections.'
        }
    } catch {$problems+=$_.Exception.Message}
    if ($problems.Count) {throw "RDP cleanup needs local review. Retry Disable. $($problems -join ' ')"}
    Remove-Item -LiteralPath $Marker.File -Force -ErrorAction Stop
}

function Invoke-FieldRemoteDesktop {
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('Check','Enable','Disable')][string]$Mode,
          [Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat)
    $ErrorActionPreference='Stop'
    $mutex=[Threading.Mutex]::new($false,'Local\StationDesk-Field-RDP')
    $held=$false
    try {
        try {$held=$mutex.WaitOne(0)} catch [Threading.AbandonedMutexException] {$held=$true}
        if (!$held) {throw 'Another RDP operation is running. Wait and try again.'}
        $marker=Get-FieldRdpMarker $Seat
        if ($Mode -eq 'Disable' -and $marker.Rule) {
            Close-FieldRemoteDesktop $marker
            return "PASS $Seat RDP disabled. The event rule was removed and TCP 3389 is closed."
        }
        if (!$marker.Rule -and $Mode -ne 'Enable') {
            if ((Get-FieldRdpConfig).AllowTSConnections -ne 0) {throw 'RDP is on outside StationDesk. Review it locally.'}
            Wait-FieldRdpListener $false
            return "$Seat RDP is off. No event RDP rule is managed."
        }
        $network=Get-FieldRdpNetwork $Seat
        $managed=[bool]$marker.Rule
        Assert-FieldRdpPolicy $managed
        Assert-FieldRdpFirewall $network $marker.Rule
        Wait-FieldRdpListener $managed $network
        if (!$managed) {
            New-FieldRdpMarker $marker
            try {
                Set-FieldRdpConnections $true
                Wait-FieldRdpListener $true $network
                Assert-FieldRdpPolicy $true
                Add-FieldRdpRule $network $marker.Rule
                Assert-FieldRdpFirewall $network $marker.Rule
            } catch {
                $reason=$_.Exception.Message
                Close-FieldRemoteDesktop $marker
                throw "RDP rolled back. $reason"
            }
        }
        $certificate=Get-FieldRdpCertificate (Get-FieldRdpListenerSettings)
        "PASS $Seat RDP with NLA. $($network.Sources -join ', ') to $($network.Address) on TCP 3389. $certificate"
    } finally {
        if ($held) {$mutex.ReleaseMutex()}
        $mutex.Dispose()
    }
}
