#requires -Version 5.1
# StationDesk operator setup. Run in the same unelevated account as the dashboard.
[CmdletBinding(DefaultParameterSetName='Menu')]
param(
    [Parameter(ParameterSetName='Menu')][switch]$Check,
    [Parameter(ParameterSetName='Quick')][ValidateSet('Create','LoadKey','UnloadKey')][string]$QuickAction
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$RootDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'StationDesk'
$EventDir = Join-Path $RootDir 'Event'
$Bin = Join-Path $env:SystemRoot 'System32\OpenSSH'
$Keygen = Join-Path $Bin 'ssh-keygen.exe'
$AgentTool = Join-Path $Bin 'ssh-add.exe'
$Utf8 = [System.Text.UTF8Encoding]::new($false,$true)
$CurrentSid = [Security.Principal.WindowsIdentity]::GetCurrent().User

function Assert-PlainPath([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2).Contains(':')) { throw 'Use an absolute local path with a drive letter.' }
    $p = [IO.Path]::GetFullPath($Path)
    if ($p.StartsWith('\\')) { throw 'Network paths are not supported.' }
    if (([IO.DriveInfo]::new($p.Substring(0,3))).DriveType -eq 'Network') { throw 'Use a local or removable drive.' }
    while ($p) {
        if ([IO.Directory]::Exists($p) -or [IO.File]::Exists($p)) {
            if (([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Links and junctions are not allowed in $p." }
        }
        $p = [IO.Path]::GetDirectoryName($p)
    }
}
function Get-PrivateAccess([System.IO.FileSystemInfo]$Item) {
    # Never request or submit audit data. The operator needs only the owner and DACL.
    return $Item.GetAccessControl([Security.AccessControl.AccessControlSections]'Owner, Access')
}
function New-PrivateAccess([bool]$Directory) {
    # Persist a fresh DACL only. Windows PowerShell 5.1 Set-Acl can request
    # SeSecurityPrivilege while applying a complete security descriptor.
    if ($Directory) {
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $inher = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    } else {
        $acl = [Security.AccessControl.FileSecurity]::new()
        $inher = [Security.AccessControl.InheritanceFlags]::None
    }
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($sid in @($CurrentSid,[Security.Principal.SecurityIdentifier]::new('S-1-5-18'))) {
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl',$inher,'None','Allow'))
    }
    return $acl
}
function Set-PrivatePath([string]$Path) {
    Assert-PlainPath $Path
    $item = Get-Item -LiteralPath $Path -Force
    $original = Get-PrivateAccess $item
    if ($original.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $CurrentSid.Value) { throw "The current operator must own $Path." }
    $acl = New-PrivateAccess $item.PSIsContainer
    try { $item.SetAccessControl($acl) }
    catch { throw "Cannot set private access on $($item.Name). $($_.Exception.GetBaseException().Message)" }
    Assert-PrivatePath $Path
}
function Assert-PrivatePath([string]$Path) {
    Assert-PlainPath $Path
    $acl = Get-PrivateAccess (Get-Item -LiteralPath $Path -Force)
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $CurrentSid.Value) { throw "Check ownership on $Path." }
    $hasOperator = $false
    foreach ($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -notin @($CurrentSid.Value,'S-1-5-18')) {
            throw "Unexpected access to $Path. Review permissions under your operator account."
        }
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -eq $CurrentSid.Value) { $hasOperator = $true }
    }
    if (!$hasOperator) { throw "No operator access rule on $Path." }
}
function Read-LocalJson([string]$Path) {
    Assert-PlainPath $Path
    $f = Get-Item -LiteralPath $Path -Force
    if ($f.PSIsContainer -or $f.Length -gt 65536 -or $f.Length -lt 2) { throw 'Expected a JSON file of 2 to 65536 bytes.' }
    $content = [IO.File]::ReadAllText($f.FullName,$Utf8)
    if (-not $content.TrimStart().StartsWith('{')) { throw 'Expected a JSON object.' }
    try { return (ConvertFrom-Json -InputObject $content -ErrorAction Stop) } catch { throw 'Malformed JSON. Select the station identity or roster file.' }
}
function Get-PropertyText($Object, [string]$Name) {
    if (-not $Object.PSObject.Properties[$Name] -or $Object.$Name -isnot [string]) { throw "Expected a text value for $Name." }
    return $Object.$Name
}
function Assert-IPv4([string]$Value) {
    $address = $null
    if ($Value -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
        -not [Net.IPAddress]::TryParse($Value,[ref]$address) -or $address.ToString() -cne $Value -or
        $Value -notmatch '^\d+\.\d+\.\d+\.\d+$' -or $Value -match '\.(0|255)$') { throw 'Use a private IPv4 address with a final octet from 1 through 254.' }
}
function Assert-Endpoint([string]$Value) {
    if ($Value -eq '') { return }
    if ($Value -notmatch '^([^:]+):([1-9][0-9]{0,4})$' -or [int]$Matches[2] -gt 65535) { throw 'Use a private IPv4 address and a port from 1 through 65535.' }
    Assert-IPv4 $Matches[1]
}
function Get-KeyFingerprint([string]$Public) {
    if ($Public -cnotmatch '^ssh-ed25519 ([A-Za-z0-9+/]{68})\z') { throw 'Expected an Ed25519 public key.' }
    $blob = [Convert]::FromBase64String($Matches[1])
    if ($blob.Length -ne 51 -or [Convert]::ToBase64String($blob,0,19) -cne 'AAAAC3NzaC1lZDI1NTE5AAAAIA==') { throw 'Malformed Ed25519 public key.' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return 'SHA256:' + [Convert]::ToBase64String($sha.ComputeHash($blob)).TrimEnd('=') } finally { $sha.Dispose() }
}
function Get-LocalEndpoints {
    $addresses = @()
    $macs = @()
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        $macs += $nic.GetPhysicalAddress().ToString()
        foreach ($ip in $nic.GetIPProperties().UnicastAddresses) {
            if ($ip.Address.AddressFamily -eq 'InterNetwork') { $addresses += $ip.Address.ToString() }
        }
    }
    return @{Addresses=$addresses; Macs=$macs}
}
function Get-Team([string]$Name) {
    if ($Name -cnotmatch '^PC-(0[1-9]|1[0-5])\z') { throw 'Seat names must be PC-01 through PC-15.' }
    $n = [int]$Name.Substring(3)
    if ($n -le 5) { return 'A' }
    if ($n -le 10) { return 'B' }
    return 'Extra'
}
function Get-OperatorWifi($Roster) {
    # Existing single-address events have no Wi-Fi property.
    if (!$Roster.PSObject.Properties['OperatorWifiIP']) {return ''}
    $wifi = Get-PropertyText $Roster 'OperatorWifiIP'
    if ($wifi) {
        Assert-IPv4 $wifi
        if ($wifi -ceq $Roster.OperatorIP) {throw 'Use a distinct Wi-Fi address, or leave it empty for a single address.'}
    }
    return $wifi
}
function Assert-Roster($Roster) {
    Assert-IPv4 (Get-PropertyText $Roster 'OperatorIP')
    $wifi = Get-OperatorWifi $Roster
    Assert-Endpoint (Get-PropertyText $Roster 'ServerEndpoint')
    if ($Roster.Seats -isnot [array] -or $Roster.Seats.Count -gt 15) { throw 'The roster needs a Seats array of up to 15 entries.' }
    $local = Get-LocalEndpoints
    $disallowed = @($local.Addresses) + @($Roster.OperatorIP,$wifi,$Roster.ServerEndpoint.Split(':')[0])
    $seen = @{}
    foreach ($s in $Roster.Seats) {
        foreach ($field in @('Host','Group','Address','Mac','Admin','HostKey')) { $null = Get-PropertyText $s $field }
        if ($s.Group -cne (Get-Team $s.Host)) { throw "Wrong group for $($s.Host)." }
        Assert-IPv4 $s.Address
        if ($disallowed -contains $s.Address -or $local.Macs -contains $s.Mac.Replace('-','') -or $s.Host -eq $env:COMPUTERNAME) { throw "The laptop and game server cannot be seats." }
        if ($s.Mac -cnotmatch '^[0-9A-F][02468ACE](-[0-9A-F]{2}){5}\z' -or $s.Mac -eq '00-00-00-00-00-00') { throw 'Expected an uppercase unicast Ethernet MAC address.' }
        if ($s.Admin -cnotmatch '^[a-z][a-z0-9._-]{0,19}\z' -or $s.Admin -eq 'user') { throw 'Invalid administrator name.' }
        $null = Get-KeyFingerprint $s.HostKey
        foreach ($field in @('Host','Address','Mac','HostKey')) {
            $id = $field + '=' + $s.$field
            if ($seen.ContainsKey($id)) { throw "Conflicting $field for $($s.Host). Verify the seats and retire the obsolete identity first." }
            $seen[$id] = $true
        }
    }
}
function Read-Roster {
    Assert-PrivatePath $EventDir
    $path = Join-Path $EventDir 'roster.json'
    Assert-PrivatePath $path
    $roster = Read-LocalJson $path
    Assert-Roster $roster
    return $roster
}
function Save-Roster($Roster,[string]$Directory) {
    Assert-Roster $Roster
    Assert-PrivatePath $Directory
    $path = Join-Path $Directory 'roster.json'
    $temp = Join-Path $Directory ('roster-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $json = ConvertTo-Json -InputObject $Roster -Depth 5
    [IO.File]::WriteAllText($temp,$json,$Utf8)
    try {
        Assert-Roster (Read-LocalJson $temp)
        if ([IO.File]::Exists($path)) {
            Assert-PrivatePath $path
            $backup = $temp + '.bak'
            [IO.File]::Replace($temp,$path,$backup)
            if ([IO.File]::Exists($backup)) { [IO.File]::Delete($backup) }
        } else { [IO.File]::Move($temp,$path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Assert-ProtectedKey([string]$Path) {
    Assert-PrivatePath $Path
    # Inspect only the public OpenSSH envelope marker. No passphrase is passed through PowerShell.
    $reader = [IO.File]::OpenText($Path)
    try {
        $magic = $reader.ReadLine()
        $header = $reader.ReadLine()
        if ($magic -cne '-----BEGIN OPENSSH PRIVATE KEY-----' -or $header.Length -lt 52) { throw 'Unexpected event key format.' }
        $prefix = [Text.Encoding]::ASCII.GetString([Convert]::FromBase64String($header.Substring(0,52)))
        if ($prefix -cnotmatch '^openssh-key-v1\x00\x00\x00\x00\x0aaes256-ctr\x00\x00\x00\x06bcrypt') {
            throw 'The event key must have a nonempty passphrase. Generate a fresh protected key.'
        }
    } finally { $reader.Dispose() }
}
function Get-EventFingerprint {
    Assert-PrivatePath $EventDir
    $path = Join-Path $EventDir 'operator_ed25519.pub'
    Assert-PrivatePath $path
    $public = [IO.File]::ReadAllText($path,$Utf8).Trim()
    if ($public -cnotmatch '^(ssh-ed25519 [A-Za-z0-9+/]{68})(?: StationDesk)?\z') { throw 'Unexpected operator public key format.' }
    return Get-KeyFingerprint $Matches[1]
}
function Test-Client {
    foreach ($exe in @('ssh.exe','ssh-keygen.exe','ssh-add.exe','sftp.exe')) {
        if (-not [IO.File]::Exists((Join-Path $Bin $exe))) {
            Write-Host "Missing Windows OpenSSH client component $exe. Install OpenSSH Client in Windows Optional Features." -ForegroundColor Yellow
            return $false
        }
    }
    return $true
}
function Test-Agent {
    $service = Get-Service -Name 'ssh-agent' -ErrorAction SilentlyContinue
    if (-not $service -or $service.Status -ne 'Running') {
        Write-Host 'The Windows OpenSSH Authentication Agent is stopped.' -ForegroundColor Yellow
        Write-Host 'To enable it, first note the current startup type, then run in a separate elevated Windows PowerShell window.'
        Write-Host '  Get-Service ssh-agent | Select-Object Status,StartType'
        Write-Host '  Set-Service ssh-agent -StartupType Manual   # only if Disabled'
        Write-Host '  Start-Service ssh-agent'
        Write-Host 'After unloading the event key, restore the previous state if you changed it and no other work depends on it.'
        return $false
    }
    return $true
}
function Test-AgentIdentity([string]$Fingerprint) {
    $p = [Diagnostics.ProcessStartInfo]::new()
    $p.FileName = $AgentTool
    $p.EnvironmentVariables.Remove('SSH_AUTH_SOCK')
    $p.EnvironmentVariables['SSH_ASKPASS_REQUIRE'] = 'never'
    $p.Arguments = '-l -E sha256'
    $p.UseShellExecute = $false
    $p.RedirectStandardOutput = $true
    $p.RedirectStandardError = $true
    $p.CreateNoWindow = $true
    $proc = [Diagnostics.Process]::Start($p)
    try {
        $outReader = $proc.StandardOutput.ReadToEndAsync()
        $errReader = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(6000)) { $proc.Kill(); throw 'The local authentication agent timed out.' }
        $result = $outReader.GetAwaiter().GetResult()
        $err = $errReader.GetAwaiter().GetResult()
        if ($proc.ExitCode -eq 1 -and ($result + $err) -match 'no identities') { return $false }
        if ($proc.ExitCode -ne 0) { throw 'Cannot query the Windows SSH agent. Check the service and your operator account.' }
        return $result -cmatch ('(?m)^\d+\s+' + [regex]::Escape($Fingerprint) + '\s+')
    } finally { $proc.Dispose() }
}
function Set-EventIdentity([bool]$Load) {
    if (-not (Test-Client) -or -not (Test-Agent)) { throw 'The agent must be available to manage the event key.' }
    $fingerprint = Get-EventFingerprint
    $key = Join-Path $EventDir 'operator_ed25519'
    if ($Load) { Assert-ProtectedKey $key }
    if ((Test-AgentIdentity $fingerprint) -ne $Load) {
        if ($Load) { & $AgentTool $key } else { & $AgentTool -d "$key.pub" }
        if ($LASTEXITCODE -ne 0 -or (Test-AgentIdentity $fingerprint) -ne $Load) { throw 'Could not verify the requested agent operation.' }
    }
    if ($Load) { Write-Host "Event key available in the agent. $fingerprint" -ForegroundColor Green }
    else { Write-Host "Event key absent from the agent. $fingerprint" -ForegroundColor Green }
}
function New-Event {
    if (-not (Test-Client)) { return }
    Assert-PlainPath $EventDir
    if (Test-Path -LiteralPath $EventDir) { throw 'An Event directory already exists. Archive it before creating a new event.' }
    Write-Host 'Choose the reserved operator IPv4 address. For two addresses, enter Ethernet first and use W later for Wi-Fi.'
    Write-Host 'If this laptop hosts CS2, use the address reachable by the players in the server endpoint.'
    $ip = (Read-Host 'Operator IPv4').Trim()
    Assert-IPv4 $ip
    $server = (Read-Host 'CS2 IPv4:port, or Enter to disable Join').Trim()
    Assert-Endpoint $server
    if ((Get-LocalEndpoints).Addresses -notcontains $ip) { Write-Host 'That IP is not currently bound to this laptop. Verify the booth adapter before connecting.' -ForegroundColor Yellow }
    $roster = [pscustomobject]@{OperatorIP=$ip; ServerEndpoint=$server; Seats=@()}
    if (-not [IO.Directory]::Exists($RootDir)) { [void][IO.Directory]::CreateDirectory($RootDir) }
    $working = Join-Path $RootDir ('New-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($working)
    $key = Join-Path $working 'operator_ed25519'
    try {
        Set-PrivatePath $working
        # Check both inherited and explicit file permissions before asking the operator for a secret.
        Save-Roster $roster $working
        Set-PrivatePath (Join-Path $working 'roster.json')
        Write-Host 'Enter a fresh nonempty passphrase at both OpenSSH prompts. Keep it in your password manager.' -ForegroundColor Cyan
        & $Keygen -q -t ed25519 -a 64 -Z aes256-ctr -f $key -C StationDesk
        if ($LASTEXITCODE -ne 0) { throw 'OpenSSH did not finish key generation.' }
        Set-PrivatePath $key
        Assert-ProtectedKey $key
        Set-PrivatePath "$key.pub"
        [IO.Directory]::Move($working,$EventDir)
    } finally {
        # Only the three files created by this invocation can be discarded after failure.
        if ([IO.Directory]::Exists($working)) {
            foreach ($f in @($key,"$key.pub",(Join-Path $working 'roster.json'))) {
                if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) }
            }
            if ([IO.Directory]::GetFileSystemEntries($working).Length -eq 0) { [IO.Directory]::Delete($working,$false) }
        }
    }
    Write-Host ('Event created. Operator key ' + (Get-EventFingerprint)) -ForegroundColor Green
    if ((Read-Host 'Load the event key into the Windows SSH agent now? [y/N]') -eq 'y') { Set-EventIdentity $true }
}
function Read-LocalPath([string]$Prompt) {
    $inputPath = (Read-Host $Prompt).Trim().Trim('"')
    if (-not $inputPath) { throw 'Cancelled.' }
    Assert-PlainPath $inputPath
    return [IO.Path]::GetFullPath($inputPath)
}
function Set-OperatorWifi {
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Address,
        [Parameter(Mandatory)][string]$ExpectedFingerprint,
        [Parameter(Mandatory)][string]$OperatorIP
    )
    # Called under the setup mutex. Reload so a GUI edit cannot discard newly trusted seats.
    $r = Read-Roster
    Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
    if ($r.OperatorIP -cne $OperatorIP -or (Get-EventFingerprint) -cne $ExpectedFingerprint) {
        throw 'Event changed. Refresh first.'
    }
    if ((Get-OperatorWifi $r) -ceq $Address) {return}
    if ($Address) {
        $r | Add-Member -NotePropertyName OperatorWifiIP -NotePropertyValue $Address -Force
    } else {
        $r.PSObject.Properties.Remove('OperatorWifiIP')
    }
    Save-Roster $r $EventDir
}
function Edit-OperatorWifi {
    $r = Read-Roster
    $fp = Get-EventFingerprint
    Write-Host "Primary $($r.OperatorIP)   Optional Wi-Fi $(Get-OperatorWifi $r)"
    Write-Host 'This edits the laptop only. Export a fresh setup and update each station, including removal of any old address.' -ForegroundColor Yellow
    $address = (Read-Host 'Reserved Wi-Fi IPv4, CLEAR to remove it, or Enter to cancel').Trim()
    if (!$address) {return}
    if ($address -ceq 'CLEAR') {$address=''}
    Set-OperatorWifi -Address $address -ExpectedFingerprint $fp -OperatorIP $r.OperatorIP
    Write-Host 'Operator addresses saved. Reopen StationDesk and export setup with option 3.' -ForegroundColor Green
}
function Get-ClientEnrollmentGuide([string]$Fingerprint,[string]$Primary,[string]$Secondary,[string]$Endpoint) {
    'StationDesk 4.1   /   Public station enrollment'
    'Keep the private event key on the server. Use this folder only for the current event.'
    'Compare the entire fingerprint with Deployment on the server, in person.'
    $Fingerprint
    "Operator Ethernet   $Primary"
    if ($Secondary) {"Operator Wi-Fi   $Secondary"}
    if ($Endpoint) {"CS2 server   $Endpoint"}
    ''
    '1. Leave the local User desktop open. Check the physical seat label and wired connection.'
    '2. Open StationDesk Client from Start. Choose Deployment and Open administrator tools.'
    '3. Approve UAC locally. Review public folder and select this folder. Verify the addresses and fingerprint.'
    '4. Check the seat, Ethernet adapter, IP and MAC. Choose Set up, enroll and verify once.'
    '5. If enrolled already, use Verify and export. Use Repair delayed startup only after reviewing the result.'
    '6. Bring the public seat identity to StationDesk Server. Open Deployment and Inspect folder.'
    '7. Compare the entire station fingerprint, seat label, IP and MAC in person before trusting that seat.'
    '8. Check the User desktop and reachability after two full cold starts. Allow time for delayed SSH startup.'
    'Stop on any mismatch. Never copy passwords or the private event key to the station.'
}
function Export-Enrollment([string]$Destination,[switch]$StationDeskClient) {
    $r = Read-Roster
    Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
    $fp = Get-EventFingerprint
    if ($PSBoundParameters.ContainsKey('Destination')) {
        Assert-PlainPath $Destination
        $dir = [IO.Path]::GetFullPath($Destination)
    } else { $dir = Read-LocalPath 'Existing local or USB folder for public enrollment material' }
    if (-not [IO.Directory]::Exists($dir)) { throw 'Select an existing directory.' }
    $output = Join-Path $dir ('Station-Enrollment-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if (Test-Path -LiteralPath $output) { throw 'A folder with this name already exists.' }
    [void][IO.Directory]::CreateDirectory($output)
    [IO.File]::Copy((Join-Path $EventDir 'operator_ed25519.pub'), (Join-Path $output 'operator_ed25519.pub'),$false)
    $wifi = Get-OperatorWifi $r
    $lines = @("OperatorIP=$($r.OperatorIP)","ServerEndpoint=$($r.ServerEndpoint)")
    if ($wifi) {$lines += "OperatorWifiIP=$wifi"}
    [IO.File]::WriteAllLines((Join-Path $output 'Event.ini'),[string[]]$lines,$Utf8)
    $serverPart = ''
    if ($r.ServerEndpoint) { $serverPart = " -ServerEndpoint '$($r.ServerEndpoint)'" }
    $wifiPart = ''
    if ($wifi) { $wifiPart = " -OperatorWifiIP '$wifi'" }
    $instructions = if ($StationDeskClient) {
        @(Get-ClientEnrollmentGuide $fp $r.OperatorIP $wifi $r.ServerEndpoint)
    } else { @(
        'Station enrollment - public material only'
        'Compare this key fingerprint in person with the laptop before enrolling.'
        $fp
        "Operator address: $($r.OperatorIP)"
        if ($wifi) {"Also confirm the reserved operator Wi-Fi address: $wifi. Use a station kit that supports both addresses."}
        ''
        'If the field GUI is installed, open C:\Program Files\StationDesk Field\Field\Station.cmd.'
        'Finish & check Windows, then use Enroll & export. Delayed startup is included.'
        'On the laptop use Trust stations, compare the full station fingerprint, then use Roster & tests.'
        'Check the player desktop and SSH after two full cold starts. See Field-Guide.md.'
        ''
        if (!$wifi) {
        'Console alternative for stations without the field GUI'
        'Finish stages 10 and 11. Cold boot to User.'
        'In C:\Program Files\Station Maintenance, right-click 12-Station.cmd and choose Run as administrator.'
        'Choose 1 to enroll. Confirm the wired station adapter, all operator IPs and optional CS2 server.'
        'Verify the operator fingerprint on the laptop, then export the station identity back to this drive.'
        'On the laptop, use option 4 and compare the entire host fingerprint with the station console at the seat.'
        ''
        } else {
            'Both addresses require Field v3. Do not use the single-address Stage 16 console.'
            'For existing seats, use Verify station and Update laptop access locally. Keep the existing host pin.'
        }
        'Manual alternative in elevated Windows PowerShell 5.1'
        'Check the wired adapter name using Get-NetAdapter. Replace Ethernet and the USB path below.'
        if ($wifi) {"Set-Location -LiteralPath 'C:\Program Files\StationDesk Field\Station'"}
        else {"Set-Location -LiteralPath 'C:\Program Files\Station Maintenance'"}
        ".\12-Management.ps1 -Mode Enroll -OperatorIP '$($r.OperatorIP)'$wifiPart -InterfaceAlias 'Ethernet' -PublicKeyPath 'D:\$([IO.Path]::GetFileName($output))\operator_ed25519.pub' -ExpectedFingerprint '$fp'$serverPart"
        'Copy StationIdentity.json from Station Maintenance back to trusted media under a unique name, e.g. PC-01.json.'
        'Import that file on the laptop. Compare its entire host fingerprint with the station console at the seat.'
        ''
        'After manual enrollment, on the enrolled station only'
        'Keep its reserved Ethernet address. From the verified station kit in local Administrator PowerShell,'
        if ($wifi) {
            'replace PC-NN with the actual seat label and run .\Set-StationSshStartup.ps1 -Seat PC-NN -Mode Apply -Field'
            'Open Station.cmd, verify the station and select Enable RDP if required.'
        } else {
            'replace PC-NN with the actual seat label and run .\Set-StationSshStartup.ps1 -Seat PC-NN -Mode Apply'
            'Use the operator guide for the manual steps if the kit predates this helper.'
        }
        'Test a restart and a cold boot with Ethernet connected. Allow a few minutes for delayed SSH startup.'
        'After each boot use T on the laptop and verify hostname and whoami. Keep the existing host pin.'
    ) }
    [IO.File]::WriteAllLines((Join-Path $output 'Enroll.txt'),[string[]]$instructions,$Utf8)
    if ($PSBoundParameters.ContainsKey('Destination')) { return $output }
    Write-Host "Public files exported to $output" -ForegroundColor Green
    Write-Host 'After enrollment follow Enroll.txt for delayed SSH startup and the two boot checks.'
    Write-Host "Operator fingerprint $fp"
}
function Convert-StationIdentity($Identity,$Roster) {
    $hostName = Get-PropertyText $Identity 'Host'
    if ((Get-PropertyText $Identity 'OperatorIP') -cne $Roster.OperatorIP) { throw 'Operator IP differs from this event.' }
    $entry = [pscustomobject]@{
        Host=$hostName
        Address=(Get-PropertyText $Identity 'Address')
        Group=(Get-Team $hostName)
        Mac=(Get-PropertyText $Identity 'Mac')
        Admin=(Get-PropertyText $Identity 'Admin')
        HostKey=(Get-PropertyText $Identity 'HostKey')
    }
    $fingerprint = Get-KeyFingerprint $entry.HostKey
    if ((Get-PropertyText $Identity 'Fingerprint') -cne $fingerprint) { throw 'The station public key and fingerprint do not match.' }
    $candidate = [pscustomobject]@{OperatorIP=$Roster.OperatorIP; OperatorWifiIP=(Get-OperatorWifi $Roster)
        ServerEndpoint=$Roster.ServerEndpoint; Seats=@($Roster.Seats)+@($entry)}
    Assert-Roster $candidate
    return $entry
}
function Import-Seats {
    $roster = Read-Roster
    $path = Read-LocalPath 'Path to one identity JSON file or a directory containing only seat JSON files'
    if ([IO.Directory]::Exists($path)) { $items = @([IO.Directory]::GetFiles($path,'*.json') | Sort-Object) }
    else { $items = @($path) }
    if ($items.Count -eq 0 -or $items.Count -gt 15) { throw 'Select a folder containing 1 to 15 station files.' }
    foreach ($item in $items) {
        try {
            $s = Convert-StationIdentity (Read-LocalJson $item) $roster
            Write-Host "`n$($s.Host)  $($s.Address)  $($s.Mac)  Team $($s.Group)" -ForegroundColor Cyan
            Write-Host "Station key  $(Get-KeyFingerprint $s.HostKey)" -ForegroundColor Yellow
            Write-Host 'Check the entire SHA256 fingerprint on the physical station, together with the adapter and seat label.'
            $answer = Read-Host "Type $($s.Host) to trust the match, Enter to skip, or Q to finish"
            if ($answer -eq 'q') { break }
            if ($answer.Trim() -ine $s.Host) { Write-Host 'Skipped.'; continue }
            $roster.Seats = @( (@($roster.Seats)+@($s)) | Sort-Object Host )
            Save-Roster $roster $EventDir
            Write-Host "Trusted $($s.Host). Reload the roster in StationDesk." -ForegroundColor Green
        } catch {
            Write-Host "Skipped $([IO.Path]::GetFileName($item)). $($_.Exception.Message)" -ForegroundColor Yellow
            $roster = Read-Roster
        }
    }
}
function Show-Seats {
    $r = Read-Roster
    Write-Host "Operator   $($r.OperatorIP)    CS2   $($r.ServerEndpoint)    Seats   $($r.Seats.Count)"
    $wifi = Get-OperatorWifi $r
    if ($wifi) {Write-Host "Wi-Fi      $wifi"}
    Write-Host "Event key  $(Get-EventFingerprint)"
    foreach ($s in $r.Seats) {
        Write-Host "$($s.Host)  $($s.Address)  $($s.Mac)  $($s.Group)  $(Get-KeyFingerprint $s.HostKey)"
    }
}
function Remove-Seat {
    $r = Read-Roster
    Show-Seats
    $name = (Read-Host 'Retire a seat by hostname').Trim().ToUpperInvariant()
    if (@($r.Seats | Where-Object Host -eq $name).Count -ne 1) { throw 'Select one current seat.' }
    Write-Host 'Close active sessions and the dashboard first. Removing trust here cannot revoke the station-side operator key.' -ForegroundColor Yellow
    Write-Host 'Before returning a PC, run withdrawal on it and verify access fails. If lost, isolate the station and revoke access locally.'
    if ((Read-Host "Type RETIRE $name to forget its local identity") -cne "RETIRE $name") { return }
    $r.Seats = @($r.Seats | Where-Object Host -ne $name)
    Save-Roster $r $EventDir
    Write-Host "Retired $name. Reopen StationDesk to reload trust." -ForegroundColor Green
}
function Move-EventArchive {
    Assert-PrivatePath $EventDir
    Write-Host 'Use only after closing the dashboard and active sessions, withdrawing every station and checking access is gone.' -ForegroundColor Yellow
    Write-Host 'The archive retains the encrypted event key and roster under your local operator account. It is not a revocation mechanism.'
    if ((Read-Host 'Type ARCHIVE to unload the event key and archive this event') -cne 'ARCHIVE') { return }
    Set-EventIdentity $false
    $archive = Join-Path $RootDir ('Archive-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if (Test-Path -LiteralPath $archive) { throw 'Archive path collision. Retry in a moment.' }
    [IO.Directory]::Move($EventDir,$archive)
    Write-Host "Archived under $archive. Retain or securely dispose of this protected directory under the event handover policy." -ForegroundColor Green
}
function Restore-EventArchive {
    Assert-PlainPath $EventDir
    if (Test-Path -LiteralPath $EventDir) { throw 'An existing event cannot be overwritten. Archive it first.' }
    $options = @(Get-ChildItem -LiteralPath $RootDir -Directory | Where-Object Name -Match '^Archive-\d{8}-\d{6}$' | Sort-Object Name -Descending)
    if (-not $options.Count) { throw 'No local archive found.' }
    foreach ($item in $options) { Write-Host $item.Name }
    $name = Read-Host 'Enter the exact archive name for the same event only'
    $matchesFound = @($options | Where-Object Name -CEQ $name)
    if ($matchesFound.Count -ne 1) { throw 'Choose one listed archive.' }
    $archive = $matchesFound[0].FullName
    Assert-PrivatePath $archive
    Assert-ProtectedKey (Join-Path $archive 'operator_ed25519')
    Assert-PrivatePath (Join-Path $archive 'operator_ed25519.pub')
    $storedRoster = Join-Path $archive 'roster.json'
    Assert-PrivatePath $storedRoster
    $roster = Read-LocalJson $storedRoster
    Assert-Roster $roster
    Write-Host "Restore $($roster.Seats.Count) seats for $($roster.OperatorIP). Only resume an interrupted event with unchanged, verified hosts." -ForegroundColor Yellow
    Write-Host 'Do not reuse old keys for a new event or restore compromised keys. Recheck each identity before loading the event key.'
    if ((Read-Host 'Type RESTORE to continue') -cne 'RESTORE') { return }
    [IO.Directory]::Move($archive,$EventDir)
    Show-Seats
}
function Get-OperatorAdapters {
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne 'Up') {continue}
        foreach ($ip in $nic.GetIPProperties().UnicastAddresses) {
            if ($ip.Address.AddressFamily -eq 'InterNetwork' -and $ip.DuplicateAddressDetectionState -eq 'Preferred') {
                [pscustomobject]@{Type=$nic.NetworkInterfaceType.ToString(); Address=$ip.Address.ToString()}
            }
        }
    }
}
function Get-ActiveOperator($Roster) {
    $primary = Get-PropertyText $Roster 'OperatorIP'
    Assert-IPv4 $primary
    $wifi = Get-OperatorWifi $Roster
    if (!$wifi) {$wifi=$primary}
    $wireless = $null
    foreach ($adapter in Get-OperatorAdapters) {
        if ($adapter.Address -ceq $primary -and $adapter.Type -in @('Ethernet','Ethernet3Megabit','FastEthernetFx','FastEthernetT','GigabitEthernet')) {
            return [pscustomobject]@{Address=$primary; ConnectionType='Ethernet'}
        }
        if ($adapter.Address -ceq $wifi -and $adapter.Type -eq 'Wireless80211') {
            $wireless = [pscustomobject]@{Address=$wifi; ConnectionType='Wi-Fi'}
        }
    }
    return $wireless
}
function Get-TerminalOptions($Roster,$Seat,[string]$Pin,[bool]$Files) {
    if ($Pin -cnotmatch '^verified-[0-9a-f]{32}\.host\z') {throw 'Invalid event host file.'}
    $source = Get-ActiveOperator $Roster
    if (!$source) {throw 'Connect Ethernet or Wi-Fi with the reserved operator address for that adapter.'}
    $base = if ($Files) {'../Event/'} else {'./'}
    $options = @('-4','-F','none')
    if ($Files) { $options += @('-S',(Join-Path $Bin 'ssh.exe')) }
    foreach ($option in @(
        "User=$($Seat.Admin)",'Port=22',"BindAddress=$($source.Address)",
        "HostKeyAlias=$($Seat.Host.ToLowerInvariant())",'HostKeyAlgorithms=ssh-ed25519',
        'StrictHostKeyChecking=yes',"UserKnownHostsFile=$base$Pin",'GlobalKnownHostsFile=none',
        'UpdateHostKeys=no','VerifyHostKeyDNS=no','CheckHostIP=no',
        "IdentityFile=$($base)operator_ed25519.pub",'IdentitiesOnly=yes','BatchMode=yes',
        'PreferredAuthentications=publickey','PasswordAuthentication=no','KbdInteractiveAuthentication=no',
        'ForwardAgent=no','ForwardX11=no','ClearAllForwardings=yes','ConnectTimeout=6','ConnectionAttempts=1'
    )) { $options += @('-o',$option) }
    if (!$Files) { $options += '-t' }
    $options += $Seat.Address
    return $options
}
function Write-TerminalEvent([string]$Seat,[string]$Action,[string]$Outcome) {
    $audit=Join-Path $RootDir 'Audit'
    Assert-PlainPath $audit
    [void][IO.Directory]::CreateDirectory($audit)
    $log=Join-Path $audit 'actions.jsonl'
    Assert-PlainPath $log
    $row=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');actor=$env:USERNAME;host=$Seat;action=$Action;outcome=$Outcome}
    [IO.File]::AppendAllText($log,((ConvertTo-Json -InputObject $row -Compress)+[Environment]::NewLine),$Utf8)
}
function Invoke-VerifiedClient([string]$Tool,[string[]]$TerminalArgs,[ref]$ExitStatus) {
    & $Tool @TerminalArgs
    $ExitStatus.Value=$LASTEXITCODE
}
function New-VerifiedPin($Seat) {
    $pin='verified-'+[guid]::NewGuid().ToString('N')+'.host'
    $file=Join-Path $EventDir $pin
    $line=$Seat.Host.ToLowerInvariant()+','+$Seat.Address+' '+$Seat.HostKey+[char]10
    # Set owner explicitly even where the default file owner is Administrators.
    $security=New-PrivateAccess $false
    $security.SetOwner($CurrentSid)
    $stream=[IO.FileStream]::new($file,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,
        [IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$security)
    try {
        try {$bytes=$Utf8.GetBytes($line); $stream.Write($bytes,0,$bytes.Length)} finally {$stream.Dispose()}
        Assert-PrivatePath $file
        if ([IO.File]::ReadAllText($file,$Utf8) -cne $line) {throw 'Pin verification failed.'}
        return $pin
    } catch { [IO.File]::Delete($file); throw }
}
function Open-StationTerminal([bool]$Files) {
    if (!(Test-Client) -or !(Test-Agent)) {throw 'Review prerequisites first.'}
    $r=Read-Roster
    if (!$r.Seats.Count) {throw 'Trust a station first.'}
    Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
    $fp=Get-EventFingerprint
    if (!(Test-AgentIdentity $fp)) {throw 'Load your event key with option 2 first.'}
    $action=if ($Files) {'SFTP'} else {'SSH'}
    Write-Host "Trusted stations   $($r.Seats.Host -join ', ')"
    $name=(Read-Host 'Select one station by name or press Enter to cancel').Trim().ToUpperInvariant()
    if (!$name) {return}
    $selected=@($r.Seats | Where-Object Host -CEQ $name)
    if ($selected.Count -ne 1) {throw 'Choose one verified station.'}
    $seat=$selected[0]
    Write-Host "$action   $name   $($seat.Address)   $($seat.Mac)   $(Get-KeyFingerprint $seat.HostKey)"
    Write-Host 'Full administrator access. Dashboard protection does not restrict this terminal.' -ForegroundColor Yellow
    if ((Read-Host "Type $action $name to open the session") -cne "$action $name") {return}
    $again=Read-Roster
    if ((ConvertTo-Json $r -Depth 6 -Compress) -cne (ConvertTo-Json $again -Depth 6 -Compress) -or (Get-EventFingerprint) -cne $fp) {throw 'Event changed. Review it again.'}
    $work=$EventDir
    $tool=Join-Path $Bin 'ssh.exe'
    if ($Files) {
        $tool=Join-Path $Bin 'sftp.exe'
        $work=Join-Path $RootDir 'Transfers'
        Assert-PlainPath $work
        [void][IO.Directory]::CreateDirectory($work)
        Assert-PlainPath $work
    }
    $pin=New-VerifiedPin $seat
    $file=Join-Path $EventDir $pin
    try {
        $options=Get-TerminalOptions $r $seat $pin $Files
        $original=$Host.UI.RawUI.WindowTitle
        Push-Location -LiteralPath $work
        try {
            $Host.UI.RawUI.WindowTitle="Station Desk  |  $action  |  $name  $($seat.Address)"
            Write-TerminalEvent $name $action 'start'
            $result='interrupted'
            try {
                $exitStatus=-1
                Invoke-VerifiedClient $tool $options ([ref]$exitStatus)
                $result="exit-$exitStatus"
                if ($exitStatus -ne 0) {throw 'Connection ended with an error. After a reboot allow time for delayed SSH startup. Check the physical seat, reserved addresses, key and local sshd status before retrying.'}
            } finally {Write-TerminalEvent $name $action $result}
        } finally {Pop-Location; $Host.UI.RawUI.WindowTitle=$original}
    } finally {if ([IO.File]::Exists($file)) {[IO.File]::Delete($file)}}
}
function Show-Preflight {
    Write-Host "Windows PowerShell $($PSVersionTable.PSVersion)    Operator $env:USERNAME"
    if (Test-Client) { Write-Host 'Windows OpenSSH client installed.' }
    if (Test-Agent) { Write-Host 'Local OpenSSH agent running.' }
    if ([IO.Directory]::Exists($EventDir)) {
        Show-Seats
        Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
        $r = Read-Roster
        $source = Get-ActiveOperator $r
        if ($source) {Write-Host "Active operator  $($source.ConnectionType)  $($source.Address)"}
        else {Write-Host 'No reserved operator address is active on Ethernet or Wi-Fi.' -ForegroundColor Yellow}
        if (Test-Agent) { Write-Host "Event key loaded  $(Test-AgentIdentity (Get-EventFingerprint))" }
    }
}
function Get-SetupMutexName {return ('Local\StationDesk-Setup-' + $CurrentSid.Value)}
function Start-Setup {
    if (-not [Environment]::Is64BitProcess) { throw 'Run this wizard in 64-bit Windows PowerShell.' }
    # Keep agent operations on the Windows service in this console only.
    $env:SSH_AUTH_SOCK = $null
    $env:SSH_ASKPASS_REQUIRE = 'never'
    if ($Check) { Show-Preflight; return }
    $mutex = [Threading.Mutex]::new($false,(Get-SetupMutexName))
    $acquired = $false
    try {
        try { $acquired = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $acquired = $true }
        if (-not $acquired) { throw 'A setup wizard is already active. Close it before reopening.' }
        Write-Host 'StationDesk   /   Operator setup' -ForegroundColor Cyan
        Write-Host "Private workspace   $EventDir"
        Write-Host 'Run as the same standard operator who uses the dashboard. Never copy the private event folder onto setup media.'
        # Keep key generation and passphrase entry in the native console.
        if ($QuickAction) {
            if (!(Test-Client)) {throw 'Review the OpenSSH client prerequisites.'}
            switch ($QuickAction) {
                'Create'    {New-Event}
                'LoadKey'   {Set-EventIdentity $true}
                'UnloadKey' {Set-EventIdentity $false}
            }
            return
        }
        try { Show-Preflight } catch { Write-Host $_.Exception.Message -ForegroundColor Yellow }
        while ($true) {
            Write-Host ''
            Write-Host '  1  Create event          2  Load key for shift     3  Export public setup'
            Write-Host '  4  Trust stations        5  Review roster          6  Retire station'
            Write-Host '  7  Unload event key      8  Archive event          9  Resume archive'
            Write-Host '  T  PowerShell via SSH    F  File transfer via SFTP'
            Write-Host '  W  Set Wi-Fi address     P  Check prerequisites    Q  Exit'
            $choice = Read-Host 'Choose an action'
            if ($null -eq $choice -or $choice -eq 'q') { return }
            try {
                switch ($choice.Trim()) {
                    '1' { New-Event }
                    '2' { Set-EventIdentity $true }
                    '3' { Export-Enrollment }
                    '4' { Import-Seats }
                    '5' { Show-Seats }
                    '6' { Remove-Seat }
                    '7' { Set-EventIdentity $false }
                    '8' { Move-EventArchive }
                    '9' { Restore-EventArchive }
                    't' { Open-StationTerminal $false }
                    'f' { Open-StationTerminal $true }
                    'w' { Edit-OperatorWifi }
                    'p' { Show-Preflight }
                    default { Write-Host 'Choose a listed action.' }
                }
            } catch { Write-Host $_.Exception.Message -ForegroundColor Yellow }
        }
    } finally { if ($acquired) { $mutex.ReleaseMutex() }; $mutex.Dispose() }
}
if ($MyInvocation.InvocationName -ne '.') {
    if (!$QuickAction) {Start-Setup; return}
    $result=0
    try {Start-Setup}
    catch {Write-Host $_.Exception.Message -ForegroundColor Yellow; $result=1}
    $null=Read-Host 'Press Enter to close this console, then refresh the field setup window'
    exit $result
}
