#Requires -Version 5.1
. "$PSScriptRoot\Sensors.ps1"
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\ServiceState.ps1"

function Get-StudioLocalContext {
    $pc=[Environment]::MachineName
    if ($pc -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or $env:COMPUTERNAME -ine $pc -or
        $env:SSH_CONNECTION -or $env:SSH_CLIENT -or $env:SESSIONNAME -like 'RDP-*' -or
        ![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) {
        throw 'Open the station client on the physical PC-01 through PC-15 desktop.'
    }
    Add-Type -AssemblyName System.Windows.Forms
    if ([Windows.Forms.SystemInformation]::TerminalServerSession) {throw 'Use the physical station console.'}
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $admin=[Security.Principal.WindowsPrincipal]::new($id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (!$id.Name.StartsWith("$pc\",[StringComparison]::OrdinalIgnoreCase) -or (!$admin -and $id.Name -ine "$pc\User")) {
        throw 'Open as the local User or an elevated local administrator.'
    }
    $console=(Get-CimInstance Win32_ComputerSystem -Property UserName -OperationTimeoutSec 3).UserName
    [pscustomobject]@{Host=$pc;Admin=$admin;Session=$(if ($console -ieq "$pc\User") {'User'} else {'Check locally'})}
}

function Get-StudioLocalNic {
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne 'Up' -or [int]$nic.NetworkInterfaceType -ne 6) {continue}
        $mac=([BitConverter]::ToString($nic.GetPhysicalAddress().GetAddressBytes()))
        if ($mac -notmatch '^[0-9A-F][02468ACE](-[0-9A-F]{2}){5}$') {continue}
        foreach ($ip in $nic.GetIPProperties().UnicastAddresses) {
            $a=$ip.Address.ToString()
            if ($ip.Address.AddressFamily -eq 'InterNetwork' -and $ip.DuplicateAddressDetectionState -eq 'Preferred' -and
                $a -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)') {
                [pscustomobject]@{Address=$a;Mac=$mac}
            }
        }
    }
}

function Read-StudioLocalRecord([string]$Name) {
    if ($Name -notin 'ManagementState','StationIdentity') {throw 'Unexpected record.'}
    $path="C:\Program Files\Station Maintenance\$Name.json"
    if (!(Test-Path -LiteralPath $path -ErrorAction Stop)) {return}
    if (!(Test-StudioSensorPath $path) -or [IO.FileInfo]::new($path).Length -gt 16384) {throw 'Invalid station record.'}
    [IO.File]::ReadAllText($path) | ConvertFrom-Json
}

function Get-StudioLocal {
    param([switch]$Diagnostics)
    $ErrorActionPreference='Stop'
    $ProgressPreference='SilentlyContinue'
    $WarningPreference='SilentlyContinue'
    $ctx=Get-StudioLocalContext
    $r=[ordered]@{
        Host=$ctx.Host;Ok=$true;Detail='Local status received.';Session=$ctx.Session;Delayed=$null;Legacy=$false
        Cpu=$null;Gpu=$null;TempC=$null;FreeRamGB=$null;FreeDiskGB=$null;UptimeSec=$null
        Games='';Launchers='';Diagnostics=@();GameInfo=$null;Address=$null;Mac=$null;Enrolled=$null
        Fingerprint=$null;CachedAnswer=$null;OperatorIP=$null;OperatorWifiIP=$null;ConnectionType='Local'
        PingMs=$null;LossPct=$null;SourceIP=$null
    }
    $s=Get-StudioSensors -Diagnostics:$Diagnostics
    foreach ($prop in $s.PSObject.Properties) {$r[$prop.Name]=$prop.Value}
    $r.Games=@(
        if ($s.Cs2State -eq 'Running') {'CS2'}
        if ($s.FortniteState -eq 'Running') {'Fortnite'}
        if ($s.ValorantState -eq 'Running') {'VALORANT'}
    ) -join ', '
    $r.Launchers=@(
        if ($s.SteamState -in 'Account active','Account mismatch','Sign-in required','Running') {'Steam'}
        if ($s.RiotState -eq 'Running') {'Riot'}
        if ($s.EpicState -eq 'Running') {'Epic'}
    ) -join ', '
    try {$r.GameInfo=Get-StudioGames} catch {}
    try {$r.ServiceState=Get-StationServiceState4}catch{$r.ServiceState='Review'}
    try {
        $os=Get-CimInstance Win32_OperatingSystem -Property FreePhysicalMemory,LastBootUpTime -OperationTimeoutSec 3
        if ($null -ne $os.FreePhysicalMemory) {$r.FreeRamGB=[math]::Round($os.FreePhysicalMemory/1MB,1)}
        if ($os.LastBootUpTime) {$r.UptimeSec=[long][math]::Max(0,([datetime]::Now-$os.LastBootUpTime).TotalSeconds)}
    } catch {}
    try {
        $cpu=(Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -Property PercentProcessorTime -OperationTimeoutSec 3).PercentProcessorTime
        if ($null -ne $cpu -and $cpu -ge 0 -and $cpu -le 100) {$r.Cpu=[int]$cpu}
    } catch {}
    try {$r.FreeDiskGB=[math]::Round([IO.DriveInfo]::new('C:\').TotalFreeSpace/1GB,1)} catch {}
    $r.SshStartup=Get-StudioSshStartup4
    $r.Delayed=($r.SshStartup -ceq 'Delayed automatic')
    $links=@()
    try {$links=@(Get-StudioLocalNic)} catch {}
    if ($links.Count -eq 1) {$r.Address=$links[0].Address;$r.Mac=$links[0].Mac}
    if ($ctx.Admin) {
        try {$r.CachedAnswer=Test-Path -LiteralPath 'C:\Windows\Panther\unattend.xml' -PathType Leaf -ErrorAction Stop} catch {}
        try {
            $state=Read-StudioLocalRecord ManagementState
            $id=Read-StudioLocalRecord StationIdentity
            if (!$state -and !$id) {$r.Enrolled=$false}
            elseif ($state -and $id -and $state.Host -ceq $ctx.Host -and $id.Host -ceq $ctx.Host -and
                $id.Mac -eq $state.Mac -and $id.Address -eq $state.Address -and $id.OperatorIP -eq $state.OperatorIP -and
                $id.Fingerprint -cmatch '^SHA256:[A-Za-z0-9+/]{43}\z') {
                $wifi=if ($state.PSObject.Properties['OperatorWifiIP']) {[string]$state.OperatorWifiIP}
                foreach ($ip in $state.OperatorIP,$state.Address,$wifi) {
                    if ($ip -and ($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
                        ([ipaddress]$ip).ToString() -cne $ip)) {throw 'Unexpected address.'}
                }
                if (!$state.OperatorIP -or !$state.Address) {throw 'Missing address.'}
                $r.Enrolled=$true;$r.Fingerprint=$id.Fingerprint;$r.OperatorIP=$state.OperatorIP;$r.OperatorWifiIP=$wifi
                foreach ($link in $links) {
                    if ($link.Mac -eq $state.Mac) {$r.Mac=$link.Mac;$r.Address=$link.Address;break}
                }
                if ($Diagnostics -and ($r.Address -ne $state.Address -or $r.Mac -ne $state.Mac)) {
                    $r.Diagnostics+=New-StudioSensorCheck Ethernet FAIL 'Wired address or adapter differs from enrollment.'
                }
            }
        } catch {}
    }
    if ($Diagnostics) {
        if ($r.Enrolled) {$r.Diagnostics+=Get-StudioSshStartupCheck4 $r.SshStartup}
        if (!$r.Address) {$r.Diagnostics+=New-StudioSensorCheck Ethernet REVIEW 'Check the wired adapter and address.'}
        if ($r.CachedAnswer) {$r.Diagnostics+=New-StudioSensorCheck 'Windows setup' REVIEW 'Review the cached setup answer locally.'}
        if ($ctx.Admin -and $null -eq $r.Enrolled) {$r.Diagnostics+=New-StudioSensorCheck Enrollment REVIEW 'Verify station records locally.'}
    }
    if (Get-Command Get-Default4 -CommandType Function -ErrorAction SilentlyContinue) {
        try {$r.PresetDefault=Get-Default4} catch {$r.PresetDefault='Review'}
        if (!$ctx.Admin) {try {$r.SteamStartup=Get-SteamStartup4} catch {$r.SteamStartup='Review'}}
    }
    [pscustomobject]$r
}
