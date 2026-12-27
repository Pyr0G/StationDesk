#Requires -Version 5.1
<#
.SYNOPSIS
  Prepare an offline event build or enroll one deployed station. Preview is read-only.
.DESCRIPTION
  Run elevated from the local console using 64-bit Windows PowerShell 5.1.
  PrepareImage installs the in-box OpenSSH Server as required but never starts it.
  With -Source, only the matching Features on Demand source is used.
  Enroll expects a verified Ed25519 public key and its SHA256: fingerprint.
  UpdateOperator changes only the laptop's optional second source address.
  Supply the enrolled primary IP and an explicit Wi-Fi IP (empty to remove).
  Close all SSH and SFTP sessions first. The station stays on Ethernet.
  Copy only StationIdentity.json to the operator once the checks pass.
#>
[CmdletBinding()]
param(
    [ValidateSet('Preview','PrepareImage','Enroll','Verify','Withdraw','UpdateOperator','BootRetry')]
    [string]$Mode='Preview',
    [string]$Source,
    [string]$OperatorIP,
    [string]$InterfaceAlias,
    [string]$PublicKeyPath,
    [string]$ExpectedFingerprint,
    [string]$ServerEndpoint='',
    [string]$OperatorWifiIP=''
)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {throw 'Use 64-bit Windows PowerShell 5.1.'}
$station=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Station Maintenance'
$stateFile=Join-Path $station 'ManagementState.json'
$identityFile=Join-Path $station 'StationIdentity.json'
$actions=Join-Path $station '12-Actions.ps1'
$serverDir=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'ssh'
$bin=Join-Path ([Environment]::SystemDirectory) 'OpenSSH'
$sshd=Join-Path $bin 'sshd.exe'
$generator=Join-Path $bin 'ssh-keygen.exe'
$config=Join-Path $serverDir 'sshd_config'
$authorized=Join-Path $serverDir 'administrators_authorized_keys'
$hostFile=Join-Path $serverDir 'ssh_host_ed25519_key'
$cap='OpenSSH.Server~~~~0.0.1.0'
$defaultRule='OpenSSH-Server-In-TCP'
$eventRule='Station12-Operator-SSH'
$reg='HKLM:\SOFTWARE\OpenSSH'
$shellPath=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$trustedSids=@('S-1-5-18','S-1-5-32-544')
if ($Mode -eq 'Preview') {
    'Preview only. No settings changed.'
    "Station: $env:COMPUTERNAME. OpenSSH Server present: $(Test-Path -LiteralPath $sshd)."
    'PrepareImage stages an inactive server. Enroll permits the operator Ethernet and optional Wi-Fi IPs on the wired station via TCP 22, key only.'
    'Verify checks this station locally. Withdraw removes event access. Use locally after closing SSH sessions.'
    return
}
function Assert-RealPath([string]$Path) {
    if ((Test-Path -LiteralPath $Path) -and ((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unexpected reparse point: $Path"
    }
}
function Assert-Private([string]$Path) {
    Assert-RealPath $Path
    $a=Get-Acl -LiteralPath $Path
    $rules=$a.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    if (!$a.AreAccessRulesProtected -or $rules.Count -ne 2 -or $a.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trustedSids) {
        throw "Unexpected owner or inherited permissions: $Path"
    }
    foreach($sid in $trustedSids) {
        if (@($rules | Where-Object { $_.IdentityReference.Value -eq $sid -and $_.AccessControlType -eq 'Allow' -and $_.FileSystemRights -eq 'FullControl' }).Count -ne 1) {
            throw "Unexpected ACL: $Path"
        }
    }
}
function Set-Private([string]$Path) {
    Assert-RealPath $Path
    $folder=Test-Path -LiteralPath $Path -PathType Container
    $acl=if ($folder) {[Security.AccessControl.DirectorySecurity]::new()} else {[Security.AccessControl.FileSecurity]::new()}
    $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
    $acl.SetAccessRuleProtection($true,$false)
    foreach($sid in $trustedSids) {
        $target=[Security.Principal.SecurityIdentifier]::new($sid)
        if($folder){$rule=[Security.AccessControl.FileSystemAccessRule]::new($target,'FullControl','ContainerInherit, ObjectInherit','None','Allow')}
        else {$rule=[Security.AccessControl.FileSystemAccessRule]::new($target,'FullControl','Allow')}
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $Path -AclObject $acl
    Assert-Private $Path
}
function Assert-ImageClean {
    foreach ($path in $stateFile,$identityFile,$authorized) {
        if (Test-Path -LiteralPath $path) {throw "Existing station or trust data: $path. Review before preparing an image."}
    }
    if (Test-Path -LiteralPath $serverDir) {
        if (@(Get-ChildItem -LiteralPath $serverDir -Force -Filter 'ssh_host*').Count) {throw 'Host keys already exist. Preserve this computer and use a clean image.'}
    }
    if (Get-NetFirewallRule -Name $eventRule -ErrorAction SilentlyContinue) {throw 'An event firewall rule is already present.'}
    if ((Get-Service -Name sshd -ErrorAction SilentlyContinue).Status -eq 'Running') {throw 'Existing running SSH server. Use a clean reference.'}
}
function Stop-Server {
    if (Get-Service -Name sshd -ErrorAction SilentlyContinue) {
        Set-Service -Name sshd -StartupType Disabled
        Stop-Service -Name sshd -Force
    }
    Get-NetFirewallRule -Name $defaultRule -ErrorAction SilentlyContinue | Disable-NetFirewallRule
}
function Assert-Disabled {
    $service=Get-Service -Name sshd
    if ($service.Status -ne 'Stopped' -or $service.StartType -ne 'Disabled') {throw 'OpenSSH Server is not stopped and disabled.'}
    if (Get-NetFirewallRule -Name $defaultRule -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Where-Object Enabled -eq 'True') {
        throw 'The general OpenSSH firewall exception is still enabled.'
    }
    if (Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue) {throw 'A TCP 22 listener is already present.'}
}
function Install-StationServer {
    Assert-ImageClean
    $needRestart=$false
    try {
        $feature=Get-WindowsCapability -Online -Name $cap
        if ($feature.State -ne 'Installed') {
            $params=@{Online=$true;Name=$cap}
            if ($Source) {
                if (!(Test-Path -LiteralPath $Source -PathType Container)) {throw 'Supply a matching Windows Features on Demand source directory.'}
                $params.Source=$Source
                $params.LimitAccess=$true
            }
            $result=Add-WindowsCapability @params
            $needRestart=$result.RestartNeeded
        }
    } finally {Stop-Server}
    if ($needRestart) {throw 'Restart the isolated build and run PrepareImage again.'}
    if ((Get-WindowsCapability -Online -Name $cap).State -ne 'Installed') {throw 'OpenSSH.Server was not installed.'}
    foreach($path in $sshd,$generator,(Join-Path $bin 'sftp-server.exe')) {
        if (!(Test-Path -LiteralPath $path -PathType Leaf)) {throw "Missing in-box OpenSSH program: $path"}
    }
    Assert-ImageClean
    Assert-Disabled
    Set-Private $PSCommandPath
    'PASS PrepareImage. OpenSSH Server is installed, stopped and disabled. No event identity, host keys or TCP 22 listener.'
}
$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'Run elevated as the station administrator.'}
function Get-InstalledStationRoot([string]$Path) {
    # Never resolve a supplied folder, sibling kit or shortcut as the current installation.
    $programFiles=[Environment]::GetFolderPath('ProgramFiles')
    foreach ($product in 'StationDesk','StationDesk Field'){
        $homeDir=Join-Path $programFiles $product
        if ($Path -ieq "$homeDir\Station\12-Management.ps1"){return $homeDir}
    }
    return $null
}
$fieldRoot=Get-InstalledStationRoot $PSCommandPath
if ((!$fieldRoot -and $PSCommandPath -ine (Join-Path $station '12-Management.ps1')) -or
    $env:SSH_CONNECTION -or $PSSenderInfo -or (Get-CimInstance Win32_ComputerSystem).PartOfDomain) {
    throw 'Use the local standalone station console and the installed copy in Program Files.'
}
Assert-RealPath ([Environment]::GetFolderPath('ProgramFiles'))
if ($fieldRoot) {
    $fieldFolder=Join-Path $fieldRoot 'Station'
    Assert-RealPath $fieldRoot
    Assert-RealPath $fieldFolder
    if ($Mode -eq 'PrepareImage') {throw 'Use the original image preparation utility on the reference only.'}
}
foreach($path in $station,$PSCommandPath,$serverDir,$config,$authorized,$stateFile,$identityFile,$hostFile,"$hostFile.pub") {Assert-RealPath $path}
foreach($name in '10-Accounts.ps1','11-Restrictions.ps1','UserPolicy-Before.json') {
    $item=Join-Path $station $name
    Assert-RealPath $item
    if (!(Test-Path -LiteralPath $item -PathType Leaf)) {throw "Expected stage 11 file: $item"}
}
if ($Mode -eq 'PrepareImage') {Install-StationServer;return}

function Assert-IP([string]$Address) {
    $ip=$null
    if (![ipaddress]::TryParse($Address,[ref]$ip) -or $ip.AddressFamily -ne 'InterNetwork' -or
        $ip.ToString() -cne $Address -or $ip.GetAddressBytes()[0] -in 0,127 -or $ip.GetAddressBytes()[0] -ge 224) {
        throw "Expected a unicast IPv4 address: $Address"
    }
}
function Get-OperatorAddresses($State) {
    # Older, single-address deployments have no OperatorWifiIP field.
    $addresses=@($State.OperatorIP)
    if ($State.PSObject.Properties['OperatorWifiIP']) {
        if ($State.OperatorWifiIP -isnot [string] -or !$State.OperatorWifiIP -or $State.OperatorWifiIP -eq $State.OperatorIP) {
            throw 'The optional Wi-Fi address must differ from the primary operator address.'
        }
        $addresses+=$State.OperatorWifiIP
    }
    if ($State.OperatorIP -isnot [string]) {throw 'Invalid primary operator address.'}
    foreach ($address in $addresses) {
        Assert-IP $address
        if ($address -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
            $address -match '\.(0|255)$' -or $address -eq $State.Address) {
            throw 'Use reserved, private operator addresses distinct from this station.'
        }
    }
    $addresses
}
function Get-StationNetwork([string]$Alias,[string]$Operator) {
    Assert-IP $Operator
    if (!$Alias -or [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($Alias)) {throw 'Provide one exact Ethernet interface alias.'}
    $adapter=Get-NetAdapter -Name $Alias
    if ($adapter.Status -ne 'Up' -or [int]$adapter.InterfaceType -ne 6 -or $adapter.MacAddress -notmatch '^([a-f0-9]{2}-){5}[a-f0-9]{2}$') {
        throw 'Use an active Ethernet adapter with a valid MAC address.'
    }
    $addresses=@(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $adapter.InterfaceIndex -AddressState Preferred | Where-Object {!$_.SkipAsSource})
    if ($addresses.Count -ne 1 -or $addresses[0].IPAddress -eq $Operator) {throw 'Expected one active booth IPv4 address distinct from the operator.'}
    Assert-IP $addresses[0].IPAddress
    [pscustomobject]@{Address=$addresses[0].IPAddress;Mac=$adapter.MacAddress;Alias=$adapter.Name}
}
function Read-PublicKey([string]$Path) {
    $file=Get-Item -LiteralPath $Path -Force
    if ($file.PSIsContainer -or $file.Length -gt 4096) {throw 'Expected one short Ed25519 public key file.'}
    $line=[IO.File]::ReadAllText($file.FullName).Trim()
    if ($line -cnotmatch '^ssh-ed25519[ \t]+([a-zA-Z0-9+/]{68})(?:[ \t]+[^\r\n]*)?$') {throw 'Expected exactly one OpenSSH Ed25519 public key.'}
    $b64=$Matches[1]
    $raw=[Convert]::FromBase64String($b64)
    if ([BitConverter]::ToString($raw,0,19) -ne '00-00-00-0B-73-73-68-2D-65-64-32-35-35-31-39-00-00-00-20') {throw 'Invalid Ed25519 public-key encoding.'}
    $hash=[Security.Cryptography.SHA256]::Create()
    try {$fp='SHA256:'+[Convert]::ToBase64String($hash.ComputeHash($raw)).TrimEnd('=')} finally {$hash.Dispose()}
    [pscustomobject]@{Line="ssh-ed25519 $b64";Fingerprint=$fp}
}
function Write-ProtectedFile([string]$Path,[string]$Text) {
    $bytes=[Text.UTF8Encoding]::new($false).GetBytes($Text)
    $stream=[IO.File]::Open($Path,'CreateNew','Write','None')
    try {$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)} finally {$stream.Dispose()}
    Set-Private $Path
}
function Get-ServerConfig($State) {
    # Keep the daemon IPv4-only and restricted even if another firewall rule changes.
    $allow=(Get-OperatorAddresses $State | ForEach-Object {"$($State.Admin)@$_"}) -join ' '
    @"
AddressFamily inet
ListenAddress $($State.Address)
Port 22
HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key
AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
AllowUsers $allow
PubkeyAuthentication yes
PasswordAuthentication no
PermitEmptyPasswords no
AuthenticationMethods publickey
AllowTcpForwarding no
AllowAgentForwarding no
Subsystem sftp sftp-server.exe
"@ + [Environment]::NewLine
}
function Get-StationIdentity($State) {
    $key=Read-PublicKey "$hostFile.pub"
    [ordered]@{
        Host=$State.Host;Address=$State.Address;Mac=$State.Mac;Admin=$State.Admin
        HostKey=$key.Line;Fingerprint=$key.Fingerprint;OperatorIP=$State.OperatorIP
    } | ConvertTo-Json
}
function Assert-ServerPolicy {
    $info=Get-CimInstance Win32_Service -Filter "Name='sshd'"
    if ($info.StartName -ne 'LocalSystem' -or [Environment]::ExpandEnvironmentVariables($info.PathName.Trim('"')) -ne $sshd) {
        throw 'Expected the unmodified in-box OpenSSH Server service.'
    }
    if ($null -eq (Get-NetFirewallProfile -PolicyStore ActiveStore) -or
        (Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object {$_.Enabled -ne 'True' -or $_.DefaultInboundAction -eq 'Allow'})) {
        throw 'Enable Windows Firewall and default inbound blocking on every profile first.'
    }
    # Check all enabled inbound allows, including port ranges and generic application rules.
    # Query the effective rule and its associated filters. Legacy COM enumeration
    # can lose package identity and make a packaged app look like every program.
    $rules=Get-NetFirewallRule -PolicyStore ActiveStore -Enabled True -Direction Inbound -Action Allow
    foreach($r in $rules) {
        if ($r.Name -eq $eventRule) {continue}
        $app=Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        if (!$app) {throw "Cannot determine application scope of $($r.Name)."}
        if (($app.Package -and $app.Package -notin 'Any','*') -or
            ($r.PackageFamilyName -and $r.PackageFamilyName -notin 'Any','*')) {continue}
        $program=[Environment]::ExpandEnvironmentVariables([string]$app.Program).Trim('"')
        if ($program -notin '','Any','*',$sshd,'sshd.exe') {continue}
        $ports=Get-NetFirewallPortFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
        if (!$ports) {throw "Cannot determine port scope of $($r.Name)."}
        if ($ports.Protocol -notin 'Any','TCP','6','256','*','') {continue}
        foreach($part in ($ports.LocalPort -join ',').Split(',')) {
            if ($part.Trim() -in '','Any','*','22' -or ($part.Trim() -match '^(\d+)-(\d+)$' -and [int]$Matches[1] -le 22 -and [int]$Matches[2] -ge 22)) {
                $svc=Get-NetFirewallServiceFilter -AssociatedNetFirewallRule $r -PolicyStore ActiveStore
                if ($svc.Service -and $svc.Service -notin 'Any','*','sshd') {continue}
                throw "Another inbound rule may allow SSH: $($r.DisplayName) ($($r.Name)). Review it before enrollment."
            }
        }
    }
}
function Assert-EventRule($State) {
    $expected=@(Get-OperatorAddresses $State | Sort-Object)
    $r=Get-NetFirewallRule -Name $eventRule -PolicyStore ActiveStore
    if (@($r).Count -ne 1) {throw 'Expected one effective SSH firewall rule.'}
    $p=$r|Get-NetFirewallPortFilter
    $a=$r|Get-NetFirewallAddressFilter
    $nic=$r|Get-NetFirewallInterfaceFilter
    $app=$r|Get-NetFirewallApplicationFilter
    if ($r.Enabled -ne 'True' -or $r.Action -ne 'Allow' -or $r.Direction -ne 'Inbound' -or $p.Protocol -notin 'TCP','6' -or
        ($p.LocalPort -join ',') -ne '22' -or ($nic.InterfaceAlias -join ',') -ne $State.Alias -or
        @($a.RemoteAddress).Count -ne $expected.Count -or (($a.RemoteAddress|Sort-Object) -join ',') -cne ($expected -join ',') -or
        ($a.LocalAddress -join ',') -ne $State.Address -or
        [Environment]::ExpandEnvironmentVariables([string]$app.Program) -ne $sshd) {throw 'Effective event firewall rule failed verification.'}
}
function Assert-EnrollmentFiles($State) {
    $net=Get-StationNetwork $State.Alias $State.OperatorIP
    if ($State.Host -ne $env:COMPUTERNAME -or $State.Mac -ne $net.Mac -or $State.Address -ne $net.Address) {throw 'Station or adapter identity changed.'}
    Assert-ServerPolicy
    Assert-EventRule $State
    foreach($p in $stateFile,$identityFile,$config,$authorized,$hostFile) {Assert-Private $p}
    if ([IO.File]::ReadAllText($config) -cne (Get-ServerConfig $State) -or [IO.File]::ReadAllText($identityFile) -cne (Get-StationIdentity $State) -or
        [IO.File]::ReadAllText($authorized) -cne ($State.Key+[Environment]::NewLine) -or
        (Get-ItemPropertyValue $reg DefaultShell) -ne $shellPath) {throw 'SSH configuration changed. Review before continuing.'}
    & $sshd -t -f $config
    if ($LASTEXITCODE -ne 0) {throw 'OpenSSH rejected the configuration.'}
}
function Assert-StationListener($State) {
    $service=Get-Service -Name sshd
    $sockets=@(Get-NetTCPConnection -LocalPort 22 -State Listen -ErrorAction SilentlyContinue)
    if ($service.Status -ne 'Running' -or $service.StartType -ne 'Automatic' -or $sockets.Count -ne 1 -or
        $sockets[0].LocalAddress -ne $State.Address -or $sockets[0].OwningProcess -ne (Get-CimInstance Win32_Service -Filter "Name='sshd'").ProcessId) {
        throw 'The event service does not own exactly one expected SSH listener.'
    }
}
function Test-Enrollment($State) {
    Assert-EnrollmentFiles $State
    Assert-StationListener $State
    & $actions -Action Verify -ServerEndpoint $State.ServerEndpoint
    "PASS SSH. $($State.Host) $($State.Address). Host $((Read-PublicKey "$hostFile.pub").Fingerprint)"
    "Transfer only $identityFile to the operator. Test key authentication from the laptop."
}
function Get-StationBootAge {
    $boot=(Get-CimInstance Win32_OperatingSystem -Property LastBootUpTime -OperationTimeoutSec 3).LastBootUpTime
    if ($boot -isnot [datetime]) {throw 'Missing Windows boot time.'}
    return ([datetime]::UtcNow-$boot.ToUniversalTime()).TotalSeconds
}
function Test-StationBindError($State) {
    # Some builds exit cleanly even when OpenSSH reports a bind error.
    $boot=(Get-CimInstance Win32_OperatingSystem -Property LastBootUpTime -OperationTimeoutSec 3).LastBootUpTime
    $events=Get-WinEvent -FilterHashtable @{LogName='OpenSSH/Admin';StartTime=$boot} -MaxEvents 20 -ErrorAction SilentlyContinue
    foreach ($entry in $events) {
        if ($entry.Message -like "*Server listening on $($State.Address) port 22*") {return $false}
        if ($entry.Message -like "*Bind to port 22 on $($State.Address) failed*") {return $true}
    }
    return $false
}
function Invoke-StationBootRetry([string]$Fingerprint) {
    # Only the Windows boot trigger can request recovery. Never change service
    # configuration, trust, firewall rules or the enrolled listener address here.
    if ($Fingerprint -cnotmatch '^SHA256:[A-Za-z0-9+/]{43}\z') {throw 'Invalid retry identity.'}
    $age=Get-StationBootAge
    if ($age -lt 0 -or $age -ge 120) {return}
    $state=Get-EnrollmentState
    if ($state.Host -cne $env:COMPUTERNAME -or (Read-PublicKey "$hostFile.pub").Fingerprint -cne $Fingerprint) {
        throw 'SSH retry belongs to a different enrollment.'
    }
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while ($age+$timer.Elapsed.TotalSeconds -lt 120) {
        $svc=Get-CimInstance Win32_Service -Filter "Name='sshd'" -OperationTimeoutSec 3
        if ($svc.StartMode -ne 'Auto' -or $svc.DelayedAutoStart -isnot [bool] -or $svc.DelayedAutoStart) {return}
        if ($svc.State -eq 'Running') {
            # A process can report Running briefly before binding its socket.
            if (Get-NetTCPConnection -State Listen -LocalPort 22 -ErrorAction SilentlyContinue) {return}
        } elseif ($svc.State -eq 'Stopped' -and ($svc.ExitCode -gt 0 -or (Test-StationBindError $state))) {
            $net=$null
            try {$net=Get-StationNetwork $state.Alias $state.OperatorIP} catch {}
            if ($net -and $net.Mac -eq $state.Mac -and $net.Address -ceq $state.Address) {
                Assert-EnrollmentFiles $state
                $current=Get-EnrollmentState
                if ($current.Host -cne $state.Host -or $current.Address -cne $state.Address -or
                    $current.Mac -ine $state.Mac -or $current.Alias -cne $state.Alias -or $current.OperatorIP -cne $state.OperatorIP -or
                    [string]$current.OperatorWifiIP -cne [string]$state.OperatorWifiIP -or
                    (Read-PublicKey "$hostFile.pub").Fingerprint -cne $Fingerprint) {
                    throw 'Enrollment changed during boot.'
                }
                if (Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object LocalPort -eq 22) {
                    throw 'TCP 22 already has a listener.'
                }
                $now=Get-CimInstance Win32_Service -Filter "Name='sshd'" -OperationTimeoutSec 3
                if ($now.State -ne 'Stopped' -or $now.StartMode -ne 'Auto' -or $now.DelayedAutoStart -isnot [bool] -or
                    $now.DelayedAutoStart -or $now.ExitCode -ne $svc.ExitCode -or $age+$timer.Elapsed.TotalSeconds -ge 120) {return}
                Start-Service -Name sshd -ErrorAction Stop
                (Get-Service -Name sshd).WaitForStatus('Running',[TimeSpan]::FromSeconds(10))
                Assert-StationListener $state
                return
            }
        } elseif ($svc.State -ne 'Start Pending' -and ($svc.State -ne 'Stopped' -or $age+$timer.Elapsed.TotalSeconds -ge 15)) {return}
        Start-Sleep -Seconds 2
    }
    throw 'No safe SSH retry within the boot window. Check Ethernet and OpenSSH locally.'
}
function Remove-Enrollment($State) {
    # All paths and service names are constants. Only the files owned by this
    # transaction are removable, never a caller-provided directory or pattern.
    Stop-Server
    Get-NetFirewallRule -Name $eventRule -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    Assert-Disabled
    if (Get-Process -Name sshd,sshd-session -ErrorAction SilentlyContinue) {throw 'Close remaining SSH sessions, then retry Withdraw locally.'}
    if (Test-Path -LiteralPath $authorized) {
        if ([IO.File]::ReadAllText($authorized) -cne ($State.Key+[Environment]::NewLine)) {throw 'Operator trust file changed. Service disabled. Review this file locally.'}
        Remove-Item -LiteralPath $authorized -Force
    }
    if (Test-Path -LiteralPath $config) {
        if ([IO.File]::ReadAllText($config) -cne (Get-ServerConfig $State)) {throw 'SSH configuration changed. Service disabled. Review it locally.'}
        Remove-Item -LiteralPath $config -Force
    }
    if (!$State.HadShell) {
        $shell=(Get-ItemProperty -LiteralPath $reg -ErrorAction SilentlyContinue).DefaultShell
        if ($shell -eq $shellPath) {Remove-ItemProperty -LiteralPath $reg -Name DefaultShell}
    }
    & $actions -Action Remove
    foreach($kind in 'rsa','ecdsa','ed25519','dsa') {
        foreach($ext in '','.pub') {
            $item=Join-Path $serverDir ('ssh_host_'+$kind+'_key'+$ext)
            Assert-RealPath $item
            if (Test-Path -LiteralPath $item -PathType Leaf) {Remove-Item -LiteralPath $item -Force}
        }
    }
    if (Test-Path -LiteralPath $identityFile) {Remove-Item -LiteralPath $identityFile -Force}
    Remove-Item -LiteralPath $stateFile -Force
    Assert-ImageClean
    'PASS Withdraw. Event trust and station keys removed. Restart and confirm that the old key cannot connect.'
}
function Get-EnrollmentState {
    Assert-Private $stateFile
    $item=[IO.File]::ReadAllText($stateFile)|ConvertFrom-Json
    if ($item.Version -ne 1 -or $item.MachineGuid -ne (Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Cryptography' MachineGuid)) {
        throw 'State file does not belong to this installation.'
    }
    $item
}
function Set-OperatorSources($State,[string]$Primary,[string]$Wifi) {
    if (!$Primary -or $Primary -cne $State.OperatorIP -or $State.Admin -cne $adminName) {
        throw 'Use the current primary operator IP and enrolled station administrator.'
    }
    $previous=@(Test-Enrollment $State)
    if ($Wifi -ceq [string]$State.OperatorWifiIP) {return $previous}
    $oldJson=[IO.File]::ReadAllText($stateFile)
    $updated=$oldJson | ConvertFrom-Json
    if ($Wifi) {Add-Member -InputObject $updated -NotePropertyName OperatorWifiIP -NotePropertyValue $Wifi -Force}
    else {$updated.PSObject.Properties.Remove('OperatorWifiIP')}
    $newSources=@(Get-OperatorAddresses $updated)
    $newConfig=Get-ServerConfig $updated
    $newJson=$updated | ConvertTo-Json
    $oldSources=@(Get-OperatorAddresses $State)
    $oldConfig=Get-ServerConfig $State
    if (Get-NetTCPConnection -LocalPort 22 -State Established -ErrorAction SilentlyContinue) {
        throw 'Close SSH and SFTP sessions and pause dashboard polling before changing operator access.'
    }
    # Keep both files' protected ACLs, the existing service startup mode and
    # the private host key. Never open the server on an intermediate policy.
    $utf8=[Text.UTF8Encoding]::new($false)
    Stop-Service -Name sshd
    try {
        [IO.File]::WriteAllText($config,$newConfig,$utf8)
        & $sshd -t -f $config
        if ($LASTEXITCODE -ne 0) {throw 'OpenSSH rejected the updated policy.'}
        $null=Set-NetFirewallRule -Name $eventRule -RemoteAddress $newSources
        Assert-EventRule $updated
        [IO.File]::WriteAllText($stateFile,$newJson,$utf8)
        Start-Service -Name sshd
        $result=@(Test-Enrollment (Get-EnrollmentState))
    } catch {
        $reason=$_.Exception.Message
        try {
            Stop-Service -Name sshd
            [IO.File]::WriteAllText($config,$oldConfig,$utf8)
            [IO.File]::WriteAllText($stateFile,$oldJson,$utf8)
            $null=Set-NetFirewallRule -Name $eventRule -RemoteAddress $oldSources
            Assert-EventRule $State
            Start-Service -Name sshd
            $null=Test-Enrollment (Get-EnrollmentState)
        } catch {
            $rollback=$_.Exception.Message
            Stop-Server
            throw "Operator update failed: $reason. SSH disabled for local review. Rollback failed: $rollback"
        }
        throw "Operator update rolled back: $reason"
    }
    $result
}
Assert-RealPath $actions
if ($Mode -eq 'BootRetry') {
    if ($fieldRoot -ine 'C:\Program Files\StationDesk' -or !$principal.Identity.IsSystem -or
        [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0 -or $env:COMPUTERNAME -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {
        throw 'SSH boot recovery runs only on the enrolled client as LocalSystem.'
    }
    if (!(Test-Path -LiteralPath $stateFile -PathType Leaf)) {return}
    $exe=Join-Path $fieldRoot 'StationDesk.Client.exe'
    Assert-RealPath $exe
    $verify=Start-Process -FilePath $exe -ArgumentList '--verify' -WindowStyle Hidden -Wait -PassThru
    if ($verify.ExitCode -ne 0) {throw 'Invalid installed client package.'}
    Invoke-StationBootRetry $ExpectedFingerprint
    return
}
if ($Mode -eq 'Withdraw') {
    if (!(Test-Path -LiteralPath $stateFile)) {
        Assert-ImageClean
        Assert-Disabled
        'Station is already withdrawn.'
        return
    }
    Remove-Enrollment (Get-EnrollmentState)
    return
}
& (Join-Path $station '10-Accounts.ps1') -Check
& (Join-Path $station '11-Restrictions.ps1') -Mode Verify -Tools Standard
$admin=@(Get-LocalUser | Where-Object {$_.SID.Value.EndsWith('-500') -and $_.Enabled})
if ($admin.Count -ne 1 -or $admin[0].Name -notmatch '^[A-Za-z0-9._-]+$') {throw 'Expected one built-in administrator.'}
$adminName=$admin[0].Name.ToLowerInvariant()
if ($Mode -eq 'Verify') {
    Test-Enrollment (Get-EnrollmentState)
    return
}
if ($Mode -eq 'UpdateOperator') {
    if (!$PSBoundParameters.ContainsKey('OperatorWifiIP')) {throw 'Specify -OperatorWifiIP explicitly, using an empty string to remove it.'}
    Set-OperatorSources (Get-EnrollmentState) $OperatorIP $OperatorWifiIP
    return
}
if ($env:COMPUTERNAME -notmatch '^PC-(0[1-9]|1[0-5])$') {throw 'Assign the final PC-01 through PC-15 computer name and reboot before enrollment.'}
if (!$PublicKeyPath -or !$ExpectedFingerprint -or !$OperatorIP -or !$InterfaceAlias) {
    throw 'Enroll requires -OperatorIP, -InterfaceAlias, -PublicKeyPath and -ExpectedFingerprint.'
}
if ($ServerEndpoint) {
    if ($ServerEndpoint -notmatch '^([0-9.]+):([1-9][0-9]{0,4})$' -or [int]$Matches[2] -gt 65535) {throw 'Use IPv4:port for the optional game server endpoint.'}
    Assert-IP $Matches[1]
}
$key=Read-PublicKey $PublicKeyPath
if ($key.Fingerprint -cne $ExpectedFingerprint) {throw 'The operator key differs from the verified fingerprint. No changes were made.'}
$net=Get-StationNetwork $InterfaceAlias $OperatorIP
if (Test-Path -LiteralPath $stateFile) {
    $state=Get-EnrollmentState
    if ($state.OperatorIP -ne $OperatorIP -or [string]$state.OperatorWifiIP -cne $OperatorWifiIP -or
        $state.Alias -ne $net.Alias -or $state.Key -cne $key.Line -or
        $state.ServerEndpoint -ne $ServerEndpoint -or $state.Admin -ne $adminName) {
        throw 'An existing enrollment differs. Review the event identity and withdraw locally before changing it.'
    }
    Test-Enrollment $state
    return
}
Assert-ImageClean
Assert-Disabled
Assert-ServerPolicy
if ((Test-Path -LiteralPath $config) -or !(Test-Path -LiteralPath $actions -PathType Leaf)) {
    throw 'Expected an unused OpenSSH Server and the installed action utility. Existing configuration is never overwritten.'
}
$oldShell=(Get-ItemProperty -LiteralPath $reg -ErrorAction SilentlyContinue).DefaultShell
if ($null -ne $oldShell -and $oldShell -ne $shellPath) {throw 'Existing SSH shell setting differs. Review it first.'}
if (!(Test-Path -LiteralPath $serverDir)) {
    $null=New-Item -ItemType Directory -Path $serverDir
    Set-Private $serverDir
}
$acl=Get-Acl -LiteralPath $serverDir
if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trustedSids) {throw 'Untrusted owner of the SSH configuration directory.'}
foreach ($ace in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
    if ($ace.AccessControlType -eq 'Allow' -and $ace.IdentityReference.Value -notin $trustedSids -and
        !($ace.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and
        ($ace.FileSystemRights -band [Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership')) {
        throw 'Review write access to the SSH configuration directory.'
    }
}
$state=[pscustomobject]@{
    Version=1;MachineGuid=(Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Cryptography' MachineGuid)
    Host=$env:COMPUTERNAME;Admin=$adminName;Address=$net.Address;Mac=$net.Mac;Alias=$net.Alias
    OperatorIP=$OperatorIP;Key=$key.Line;ServerEndpoint=$ServerEndpoint;HadShell=($null -ne $oldShell)
}
if ($OperatorWifiIP) {Add-Member -InputObject $state -NotePropertyName OperatorWifiIP -NotePropertyValue $OperatorWifiIP}
$sources=@(Get-OperatorAddresses $state)
Write-ProtectedFile $stateFile ($state|ConvertTo-Json)
try {
    # No host material or trust files were present before this transaction.
    & $generator -A
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $hostFile -PathType Leaf)) {throw 'Local SSH host key generation failed.'}
    Set-Private $hostFile
    Write-ProtectedFile $config (Get-ServerConfig $state)
    Write-ProtectedFile $authorized ($state.Key+[Environment]::NewLine)
    Write-ProtectedFile $identityFile (Get-StationIdentity $state)
    & $sshd -t -f $config
    if ($LASTEXITCODE -ne 0) {throw 'OpenSSH rejected the station configuration.'}
    if (!(Test-Path -LiteralPath $reg)) {$null=New-Item -Path $reg}
    if (!$state.HadShell) {$null=New-ItemProperty -LiteralPath $reg -Name DefaultShell -Value $shellPath -PropertyType String}
    & $actions -Action Install -ServerEndpoint $ServerEndpoint
    $null=New-NetFirewallRule -Name $eventRule -DisplayName $eventRule -Enabled True -Profile Any -Direction Inbound -Action Allow -Protocol TCP -Program $sshd -InterfaceAlias $net.Alias -LocalAddress $net.Address -RemoteAddress $sources -LocalPort 22
    Assert-EventRule $state
    Set-Service -Name sshd -StartupType Manual
    Start-Service -Name sshd
    $service=Get-Service -Name sshd
    $service.WaitForStatus('Running',[TimeSpan]::FromSeconds(15))
    Set-Service -Name sshd -StartupType Automatic
    Test-Enrollment $state
} catch {
    $failure=$_.Exception.Message
    try {Remove-Enrollment $state}
    catch {throw "Enrollment failed: $failure. Recovery needs local review: $($_.Exception.Message)"}
    throw "Enrollment rolled back: $failure"
}
