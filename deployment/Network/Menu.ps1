#requires -Version 5.1
# StationNet receiver | multicast-2g-v4
# Load.cmd and the source kit must come from the trusted operator key.
# Kit.sha256 checks the copy. It cannot authenticate a replacement key.
[CmdletBinding()]
param([switch]$Load)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$ram='X:\StationNet'
$session='X:\Windows\Temp\StationNet.mode'
$started='X:\Windows\Temp\StationNet.started'
$applied='X:\Windows\Temp\Event.applied'
$payload=@('Load.cmd','Menu.ps1','StationNet.exe','Deploy-Network.ps1','Target.ps1',
    '10-Accounts.ps1','Test-StationBoot.ps1','GameFiles.sha256','Reference.sha256','session.key')
$kit=$payload+'Kit.sha256'

function Assert-StationKit([string]$Root,[string]$ExpectedManifest) {
    $folder=Get-Item -LiteralPath $Root -Force
    if (!$folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Expected a regular StationNet folder.'
    }
    $files=@(Get-ChildItem -LiteralPath $Root -Force)
    if ($files.Count -ne $kit.Count) {throw 'Unexpected file count in StationNet.'}
    foreach ($file in $files) {
        if ($file.Name -cnotin $kit -or $file.PSIsContainer -or
            ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.LinkType -or !$file.Length) {
            throw "Unexpected or empty kit entry: $($file.Name)"
        }
        if ($file.Name -ceq 'session.key' -and $file.Length -ne 32) {throw 'Invalid session key length.'}
        if ($file.Name -ceq 'Kit.sha256' -and $file.Length -gt 4096) {throw 'Oversized kit manifest.'}
    }
    $manifest="$Root\Kit.sha256"
    $digest=(Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash
    if ($ExpectedManifest -and $digest -cne $ExpectedManifest) {throw 'Kit manifest changed.'}
    $rows=@(Get-Content -LiteralPath $manifest)
    if ($rows.Count -ne $payload.Count) {throw 'Incomplete kit manifest.'}
    $seen=@{}
    foreach ($row in $rows) {
        if ($row -cnotmatch '^([0-9A-F]{64})  ([A-Za-z0-9.-]+)\z') {throw 'Malformed kit manifest.'}
        $name=$Matches[2]
        $hash=$Matches[1]
        if ($name -cnotin $payload -or $seen.ContainsKey($name)) {throw 'Unexpected or duplicate kit entry.'}
        $seen[$name]=$true
        if ((Get-FileHash -LiteralPath "$Root\$name" -Algorithm SHA256).Hash -cne $hash) {
            throw "Kit checksum failed for $name."
        }
    }
    if (!$ExpectedManifest) {return $digest}
}

function Assert-StationIPv4([string]$Value) {
    $ip=$null
    if (![Net.IPAddress]::TryParse($Value,[ref]$ip) -or
        $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or
        $ip.ToString() -cne $Value -or $ip.GetAddressBytes()[0] -in 0,127 -or $ip.GetAddressBytes()[0] -ge 224) {
        throw 'Enter a unicast IPv4 address in dotted decimal.'
    }
}

function Read-StationAddress {
    & X:\Windows\System32\ipconfig.exe | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Cannot read network configuration.'}
    # WinPE may not have the NetTCPIP module. Never guess between adapters.
    $wired=@()
    try {
        foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($nic.OperationalStatus -ne 'Up' -or
                $nic.NetworkInterfaceType -notin 'Ethernet','GigabitEthernet','FastEthernetT','FastEthernetFx') {continue}
            foreach ($ip in $nic.GetIPProperties().UnicastAddresses) {
                if ($ip.Address.AddressFamily -eq 'InterNetwork' -and $ip.Address.ToString() -notlike '169.254.*') {
                    $wired+=$ip.Address.ToString()
                }
            }
        }
    } catch {$wired=@()}
    if ($wired.Count -eq 1) {
        $address=Read-Host "This PC Ethernet IPv4 (Enter for $($wired[0]) or type the address)"
        if (!$address) {$address=$wired[0]}
    } else {
        $address=Read-Host 'This PC Ethernet IPv4 from ipconfig'
    }
    Assert-StationIPv4 $address
    return $address
}

# Used only from the verified WinPE RAM menu. Discovery has a separate,
# short-lived rule. Only the chosen sender can use the data port.
function Close-StationRule([hashtable]$Lease) {
    if (!$Lease['Name']) {return}
    try {
        $Lease.Policy.Rules.Remove($Lease.Name)
        if (@($Lease.Policy.Rules | Where-Object Name -eq $Lease.Name).Count) {throw 'Rule still present.'}
    } catch {
        throw "Cannot verify removal of $($Lease.Name). End this WinPE session before reuse."
    }
    $Lease.Clear()
    Write-Host 'Temporary rule removed.' -ForegroundColor Green
}

function Open-StationRule([hashtable]$Lease,[string]$Server) {
    if ($Lease['Name']) {throw 'Previous firewall rule still active.'}
    if ($Server) {
        Assert-StationIPv4 $Server
        $remote=$Server
        $port='47831'
    } else {
        $remote='LocalSubnet'
        $port='47832'
    }
    try {
        $policy=New-Object -ComObject HNetCfg.FwPolicy2
        $profiles=([int]$policy.CurrentProfileTypes -band 7)
        if (!$profiles) {throw 'No active firewall profile.'}
        $rule=New-Object -ComObject HNetCfg.FWRule
        $rule.Name='StationNet-'+[Guid]::NewGuid().ToString('N')
        $rule.Direction=1
        $rule.ApplicationName="$ram\StationNet.exe"
        $rule.InterfaceTypes='Lan'
        $rule.Protocol=17
        $rule.LocalPorts=$port
        $rule.RemoteAddresses=$remote
        $rule.Profiles=$profiles
        $rule.Action=1
        $rule.Enabled=$true
        $policy.Rules.Add($rule)
        $Lease.Policy=$policy
        $Lease.Name=$rule.Name
    } catch {
        Write-Warning "Temporary UDP rule unavailable. Using existing policy. $($_.Exception.Message)"
        return $false
    }
    Start-Sleep -Seconds 1
    Write-Host "Temporary WinPE rule active for StationNet UDP $port from $remote." -ForegroundColor Yellow
    return $true
}

function Find-StationServer([string]$LocalIP) {
    $reply=@(& "$ram\StationNet.exe" discover $LocalIP)
    if ($LASTEXITCODE -ne 0) {return $null}
    if ($reply.Count -ne 1) {throw 'Unexpected discovery response.'}
    Assert-StationIPv4 $reply[0]
    Write-Host "Discovered sender $($reply[0])."
    return $reply[0]
}

function Invoke-StationProbe($Server,$LocalIP,$Seat,$Mode) {
    & "$ram\StationNet.exe" probe $Server $LocalIP $Seat $Mode | Out-Host
    if ($LASTEXITCODE -ne 0) {throw 'Link test failed. Check the sender, cabling and addresses.'}
}

function Test-StationLink([hashtable]$Lease,[switch]$Measure) {
    $seat=Read-Host 'Assigned seat (PC-01 to PC-15)'
    if ($seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {throw 'Invalid seat.'}
    $localIP=Read-StationAddress
    $mode='auto'
    if (!$Measure) {
        $transport=Read-Host 'Press Enter for automatic transport or type TCP for unicast only'
        if ($transport -eq 'TCP') {$mode='tcp'}
        elseif ($transport) {throw 'Unknown transport.'}
    }
    $allow=$false
    if ($mode -eq 'tcp') {
        $server=Read-Host 'Laptop wired IPv4'
    } else {
        $server=Read-Host 'Laptop wired IPv4 (Enter for authenticated discovery)'
        if ($server) {Assert-StationIPv4 $server}
        else {Write-Host 'Discovery can briefly allow StationNet UDP 47832 from the local subnet.'}
        Write-Host 'Multicast can allow StationNet UDP 47831 from the sender until the test or transfer ends.'
        $allow=(Read-Host 'Type YES for temporary WinPE rules or Enter to keep existing policy') -ceq 'YES'
        if (!$server) {
            Assert-StationKit $ram $manifestHash
            try {
                if ($allow) {$null=Open-StationRule $Lease ''}
                $server=Find-StationServer $localIP
            } finally {Close-StationRule $Lease}
            if (!$server) {
                $server=Read-Host 'Discovery failed. Type the laptop IPv4 or press Enter to cancel'
            }
        }
    }
    if (!$server) {throw 'No laptop IPv4. Link test cancelled.'}
    Assert-StationIPv4 $server
    if ($localIP -eq $server) {throw 'The laptop and this PC need different addresses.'}
    if ($Measure) {
        Write-Host "Testing uncapped multicast in RAM for $seat on $localIP. Start the 2 GiB test on $server."
    } else {
        Write-Host "Testing $seat on $localIP against laptop $server. The sender must be waiting."
    }
    Assert-StationKit $ram $manifestHash
    if ($allow) {$null=Open-StationRule $Lease $server}
    if ($Measure) {
        if ((Test-Path -LiteralPath $started) -or (Test-Path -LiteralPath $applied)) {
            throw 'A deployment has already started in this session.'
        }
        & "$ram\StationNet.exe" measure $server $localIP $seat | Out-Host
        if ($LASTEXITCODE -ne 0) {throw 'No passing measurement. Check results above.'}
        return
    }
    Invoke-StationProbe $server $localIP $seat $mode
    Write-Host 'Link test passed.' -ForegroundColor Green
    return @{Seat=$seat;LocalIP=$localIP;Server=$server;Unicast=($mode -eq 'tcp')}
}

function Invoke-StationDeployment([hashtable]$Selection,[hashtable]$Link,[hashtable]$Lease) {
    Assert-StationKit $ram $manifestHash
    & "$ram\Deploy-Network.ps1" -Mode Deploy -Selection $Selection -NetworkRule $Lease @Link
    if (!$? -or !(Test-Path -LiteralPath $applied -PathType Leaf)) {
        throw 'Deployment not verified. Do not boot.'
    }
}

function Invoke-StationLinkAction([hashtable]$Selection,[switch]$Measure) {
    $lease=@{}
    try {
        if ($Measure) {
            if ($null -ne $Selection) {throw 'A RAM test cannot deploy Windows.'}
            Test-StationLink $lease -Measure
            return
        }
        if ($null -eq $Selection) {throw 'Inspect the deployment disk first.'}
        $link=Test-StationLink $lease
        Invoke-StationDeployment $Selection $link $lease
    } finally {Close-StationRule $lease}
}

function Assert-StationLoadRoot([string]$Root) {
    if ($Root -notmatch '^[A-Z]:\\StationNet\z' -or $Root -match '^X:') {
        throw 'Use StationNet\Load.cmd at the root of the trusted WinPE USB key.'
    }
}

function Assert-StationSession([string]$Record,[string]$Hash) {
    if ($Record -cne "Deploy $Hash") {throw 'Missing or changed RAM session. Restart WinPE.'}
}

if ($env:SystemDrive -ne 'X:' -or $env:SystemRoot -ne 'X:\Windows' -or
    $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or ![Environment]::Is64BitProcess -or
    $PSVersionTable.PSEdition -ne 'Desktop' -or !(Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -or
    ![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) {
    throw 'Boot the native x64 WinPE key and wait for wpeinit.'
}
if ($Load) {
    Assert-StationLoadRoot $PSScriptRoot
    if ((Get-Partition -DriveLetter $PSScriptRoot[0] | Get-Disk).BusType -ne 'USB') {
        throw 'Run Load.cmd from the trusted WinPE USB key.'
    }
    if ((Test-Path -LiteralPath $ram) -or (Test-Path -LiteralPath $session)) {
        throw 'RAM kit already exists. Never overwrite an active session.'
    }
} elseif ($PSScriptRoot -ne $ram) {throw 'Use StationNet\Load.cmd on the trusted WinPE key.'}

$manifestHash=Assert-StationKit $PSScriptRoot
if ($Load) {
    # Bind every RAM menu entry, including account setup, to this USB kit.
    $null=New-Item -ItemType File -Path $session -Value "Deploy $manifestHash"
    $null=New-Item -ItemType Directory -Path $ram
    foreach ($name in $kit) {[IO.File]::Copy("$PSScriptRoot\$name","$ram\$name",$false)}
    Assert-StationKit $ram $manifestHash
    return
}

Assert-StationSession ([IO.File]::ReadAllText($session)) $manifestHash
Set-Location -LiteralPath $ram
Write-Host "Kit SHA-256 $manifestHash"
Write-Host 'RAM kit verified. Remove the WinPE key now and take it to the next PC.' -ForegroundColor Green
$null=Read-Host 'Press Enter after disconnecting the USB key'
$done=$false
while ($true) {
    Write-Host ''
    Write-Host 'StationNet  |  Event RC12 Fix 15' -ForegroundColor Cyan
    $pending=Test-Path -LiteralPath $applied -PathType Leaf
    if ($done) {
        Write-Host '5  Power off after verified account setup'
    } elseif ($pending) {
        Write-Host '4  Stage accounts on the verified installation'
    } elseif (Test-Path -LiteralPath $started) {
        throw 'STOP. Deployment started but completion is unconfirmed. Do not retry or boot the disk.'
    } else {
        Write-Host '2  Inspect local disks (read-only)'
        Write-Host '3  Deploy Windows (inspection, link test, local confirmation and seat reservation)'
        Write-Host '6  Test multicast 2 GiB (uncapped, RAM only)'
    }
    $choice=Read-Host 'Choose a listed number or Q to return to the WinPE prompt'
    if ($null -eq $choice -or $choice -eq 'Q') {
        if ($pending) {Write-Warning 'Keep WinPE running. Run X:\StationNet\Load.cmd to resume account setup.'}
        if ($done) {Write-Host 'Account setup verified. Run wpeutil shutdown before starting Windows.'}
        return
    }
    Assert-StationKit $ram $manifestHash
    try {
        if ($done -and $choice -eq '5') {
            & X:\Windows\System32\wpeutil.exe shutdown
            if ($LASTEXITCODE -ne 0) {throw 'Shutdown failed.'}
            return
        } elseif ($pending -and $choice -eq '4') {
            & "$ram\Deploy-Network.ps1" -Mode Accounts
            if (!$? -or (Test-Path -LiteralPath $applied)) {throw 'Accounts did not finish. Do not boot.'}
            $done=$true
        } elseif (!$done -and !$pending -and $choice -eq '6') {
            Invoke-StationLinkAction -Measure
        } elseif (!$done -and !$pending -and $choice -in '2','3') {
            $selection=@{}
            & "$ram\Deploy-Network.ps1" -Mode Inspect -Selection $selection
            if (!$?) {throw 'Inspection failed.'}
            if ($choice -eq '3') {Invoke-StationLinkAction $selection}
        } else {Write-Warning 'Choose one of the displayed options.'}
    } catch {
        Write-Warning $_.Exception.Message
    }
}
