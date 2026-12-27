# Windows PowerShell 5.1. All writes are under a fresh subfolder next to this test.
. (Join-Path $PSScriptRoot '..\..\Laptop\Kit\Setup-Event.ps1')
# Check the production security descriptors before mocking filesystem persistence.
foreach ($directory in $false,$true) {
    $descriptor = New-PrivateAccess $directory
    $rules = @($descriptor.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    if (!$descriptor.AreAccessRulesProtected -or $rules.Count -ne 2 -or
        $descriptor.GetSecurityDescriptorSddlForm('All') -cne $descriptor.GetSecurityDescriptorSddlForm('Access')) {
        throw 'Expected a protected DACL only, without owner, group or audit changes.'
    }
    $flags = if ($directory) {'ContainerInherit, ObjectInherit'} else {'None'}
    foreach ($principal in $CurrentSid.Value,'S-1-5-18') {
        $matching = @($rules | Where-Object { $_.IdentityReference.Value -eq $principal })
        if ($matching.Count -ne 1 -or $matching[0].IsInherited -or $matching[0].AccessControlType -ne 'Allow' -or
            $matching[0].FileSystemRights -ne 'FullControl' -or $matching[0].InheritanceFlags -ne $flags -or
            $matching[0].PropagationFlags -ne 'None') {throw 'Unexpected operator or SYSTEM permissions.'}
    }
}
Write-Output 'Pass operator-only and SYSTEM DACLs for directories and files'
# The host sandbox imposes extra access rules. Stub filesystem ACL writes and verification.
function Set-PrivatePath([string]$Path) { Assert-PlainPath $Path }
function Assert-PrivatePath([string]$Path) { Assert-PlainPath $Path }
$ErrorActionPreference='Stop'
$RootDir = Join-Path $PSScriptRoot ('temp-' + [guid]::NewGuid().ToString('N'))
$EventDir = Join-Path $RootDir 'Event'
$Media = Join-Path $RootDir 'Media'
function Get-LocalEndpoints { return @{ Addresses=@('10.77.40.10','192.168.10.11'); Macs=@('002233445566') } }
function Test-Agent { throw 'Tests must never access the operator agent.' }
function Test-AgentIdentity { throw 'Tests must never list the operator agent.' }
function Assert-True([bool]$Value,[string]$Label) { if (-not $Value) { throw "Fail: $Label" }; Write-Output "Pass $Label" }
function Assert-Throws([scriptblock]$Test,[string]$Label) { $ok=$false; try { $null = & $Test } catch { $ok = $true }; Assert-True $ok $Label }
function Read-Host { if (!$script:Answers.Count) { throw 'Unexpected prompt.' }; return $script:Answers.Dequeue() }
function Set-EventIdentity([bool]$Load) { if ($Load) { throw 'No agent access in tests.' } }
function Get-FakeKey([byte]$Value) {
    $b=[Convert]::FromBase64String('AAAAC3NzaC1lZDI1NTE5AAAAIA==') + [byte[]](, $Value * 32)
    return 'ssh-ed25519 ' + [Convert]::ToBase64String($b)
}
function Confirm-Directory([string]$Path) {
    [void][IO.Directory]::CreateDirectory($Path)
    Set-PrivatePath $Path
    Assert-PrivatePath $Path
}
function Write-Envelope([string]$Path,[bool]$Protected) {
    # PUBLIC ENVELOPE ONLY. This is not a private key.
    $name = if ($Protected) { 'aes256-ctr' } else { 'none' }
    $kdf = if ($Protected) { 'bcrypt' } else { 'none' }
    $bytes = [Text.Encoding]::ASCII.GetBytes('openssh-key-v1') + [byte[]]@(0,0,0,0,$name.Length) + [Text.Encoding]::ASCII.GetBytes($name) + [byte[]]@(0,0,0,$kdf.Length) + [Text.Encoding]::ASCII.GetBytes($kdf) + [byte[]](,0 * 20)
    [IO.File]::WriteAllLines($Path,[string[]]@('-----BEGIN OPENSSH PRIVATE KEY-----',[Convert]::ToBase64String($bytes)),$Utf8)
}
# Exercise New-Event without a real secret or agent. Limit all mocks to this scope.
& {
    $RootDir = Join-Path $RootDir 'creation'
    $EventDir = Join-Path $RootDir 'Event'
    $script:Answers = [Collections.Queue]::new()
    $Keygen = 'Write-TestEnvelope'
    function Test-Client { return $true }
    function Write-TestEnvelope {
        $target = $args[([array]::IndexOf($args,'-f') + 1)]
        if (!(Test-Path -LiteralPath (Join-Path (Split-Path -Parent $target) 'roster.json'))) { throw 'Preflight missing.' }
        Write-Envelope $target $true
        [IO.File]::WriteAllText("$target.pub",((Get-FakeKey 0x11)+' StationDesk'),$Utf8)
        $script:LASTEXITCODE = 0
    }
    function Set-PrivatePath([string]$Path) {
        Assert-PlainPath $Path
        if ($blockWrite -and [IO.Path]::GetFileName($Path) -eq 'roster.json') {throw 'Simulated ACL failure'}
    }
    foreach ($blockWrite in $true,$false) {
        $script:Answers.Enqueue('10.77.40.10')
        $script:Answers.Enqueue('')
        if ($blockWrite) {
            try { New-Event; throw 'Unexpected success.' }
            catch { if ($_.Exception.Message -ne 'Simulated ACL failure') {throw} }
            Assert-True (@(Get-ChildItem -LiteralPath $RootDir -Force).Count -eq 0) 'file ACL failure leaves no event'
        } else {
            $script:Answers.Enqueue('n')
            New-Event
            Assert-True ((Read-Roster).ServerEndpoint -ceq '' -and (Read-Roster).Seats.Count -eq 0) 'create event without a CS2 endpoint'
        }
    }
}
Confirm-Directory $EventDir
Confirm-Directory $Media
$key = Join-Path $EventDir 'operator_ed25519'
Write-Envelope $key $false
Assert-Throws { Assert-ProtectedKey $key } 'unencrypted key refused'
Write-Envelope $key $true
Assert-ProtectedKey $key
[IO.File]::WriteAllText("$key.pub",((Get-FakeKey 0x11)+' StationDesk'),$Utf8)
$fp=Get-EventFingerprint
Assert-True ($fp.StartsWith('SHA256:')) 'public key fingerprint'
$fp2 = & $Keygen -l -E sha256 -f "$key.pub"
Assert-True ($fp2.Contains($fp)) 'fingerprint matches Windows OpenSSH'
$r = [pscustomobject]@{OperatorIP='10.77.40.10';ServerEndpoint='10.77.40.20:27015';Seats=@()}
Save-Roster $r $EventDir
Assert-True ((Read-Roster).Seats.Count -eq 0) 'save zero seats'
$hostPub=Get-FakeKey 0x12
$a=[pscustomobject]@{Host='PC-01';Address='10.77.40.101';Mac='08-00-27-AA-BB-11';Admin='administrator';HostKey=$hostPub;Fingerprint=(Get-KeyFingerprint $hostPub);OperatorIP='10.77.40.10'}
$identityFile = Join-Path $Media 'PC-01.json'
[IO.File]::WriteAllText($identityFile,($a|ConvertTo-Json),$Utf8)
$script:Answers=[Collections.Queue]::new()
$script:Answers.Enqueue($Media)
$script:Answers.Enqueue('PC-01')
Import-Seats
$r = Read-Roster
Assert-True ($r.Seats.Count -eq 1 -and $r.Seats[0].Group -eq 'A') 'import, atomically replace roster'
Assert-Throws { Convert-StationIdentity $a $r } 'duplicate identity'
$a.Host='PC-11';$a.Mac='08-00-27-AA-BB-12';$a.Address='10.77.40.111'
Assert-Throws { Convert-StationIdentity $a $r } 'duplicate host key'
$a.HostKey = Get-FakeKey 0x13
Assert-Throws { Convert-StationIdentity $a $r } 'fingerprint mismatch'
$a.Fingerprint=Get-KeyFingerprint $a.HostKey
foreach ($ip in @('10.77.40.10','10.77.40.20','192.168.10.11','8.8.8.8','127.0.0.1','10.77.40.101','10.77.40.255','010.77.40.11')) {
    $a.Address=$ip
    Assert-Throws { Convert-StationIdentity $a $r } "refuse address $ip"
}
$a.Address='10.77.40.111'
$a.Mac='00-22-33-44-55-66'
Assert-Throws { Convert-StationIdentity $a $r } 'operator MAC'
$a.Mac='08-00-27-AA-BB-12'
$a.Admin='user'
Assert-Throws { Convert-StationIdentity $a $r } 'player cannot administer'
$a.Admin='administrator'
$entry=Convert-StationIdentity $a $r
$r.Seats+=@($entry)
Save-Roster $r $EventDir
Assert-True ((Read-Roster).Seats[1].Group -eq 'Extra') 'extra seat routing'
$script:Answers.Enqueue($Media)
Export-Enrollment
$exportPath=(Get-ChildItem -LiteralPath $Media -Directory).FullName
Assert-True (((Get-ChildItem -LiteralPath $exportPath -Name|Sort-Object) -join ',') -ceq 'Enroll.txt,Event.ini,operator_ed25519.pub') 'public-only export'
$guide=[IO.File]::ReadAllText((Join-Path $exportPath 'Enroll.txt'))
Assert-True ($guide.Contains('Set-StationSshStartup.ps1 -Seat PC-NN -Mode Apply') -and
    $guide.Contains('restart and a cold boot')) 'export includes the station startup step and both boot tests'
Assert-True (([IO.File]::ReadAllLines((Join-Path $exportPath 'Event.ini')) -join ',') -ceq 'OperatorIP=10.77.40.10,ServerEndpoint=10.77.40.20:27015') 'two-line event defaults'
$r = Read-Roster
$r | Add-Member -NotePropertyName OperatorWifiIP -NotePropertyValue ''
Assert-Roster $r
foreach ($bad in @($null,42,@('10.77.40.12'),'10.77.40.10','10.77.40.111','8.8.8.8','10.77.40.12/24')) {
    $r.OperatorWifiIP=$bad
    Assert-Throws {Assert-Roster $r} 'refuse malformed, nonprivate or conflicting reserved Wi-Fi address'
}
$script:Answers.Enqueue('10.77.40.12')
Edit-OperatorWifi
$r = Read-Roster
Assert-True ($r.OperatorWifiIP -ceq '10.77.40.12' -and $r.Seats.Count -eq 2) 'add Wi-Fi to an existing event'
$wifiMedia = Join-Path $RootDir 'WifiMedia'
Confirm-Directory $wifiMedia
$wifiExport = Export-Enrollment -Destination $wifiMedia
Assert-True (([IO.File]::ReadAllLines((Join-Path $wifiExport 'Event.ini')) -join ',') -ceq 'OperatorIP=10.77.40.10,ServerEndpoint=10.77.40.20:27015,OperatorWifiIP=10.77.40.12') 'optional third line after original defaults'
Assert-True ([IO.File]::ReadAllText((Join-Path $wifiExport 'Enroll.txt')).Contains("-OperatorWifiIP '10.77.40.12'")) 'manual command includes the optional Wi-Fi source'
Assert-True ([IO.File]::ReadAllText((Join-Path $wifiExport 'operator_ed25519.pub')) -ceq [IO.File]::ReadAllText("$key.pub")) 'same operator public key on Wi-Fi'
$script:Answers.Enqueue('CLEAR')
Edit-OperatorWifi
Assert-True ((Get-OperatorWifi (Read-Roster)) -ceq '') 'clear Wi-Fi without creating another event'
$script:Answers.Enqueue('PC-01')
$script:Answers.Enqueue('RETIRE PC-01')
Remove-Seat
Assert-True ((Read-Roster).Seats.Count -eq 1) 'retire only one seat'
$script:Answers.Enqueue('ARCHIVE')
Move-EventArchive
$archive=(Get-ChildItem -LiteralPath $RootDir -Directory -Filter 'Archive-*').Name
$script:Answers.Enqueue($archive)
$script:Answers.Enqueue('RESTORE')
Restore-EventArchive
Assert-True ((Read-Roster).Seats.Count -eq 1) 'archive and resume'
Write-Output 'All wizard tests passed.'
# Production opts are tested using Windows OpenSSH -G, which prints the configuration without connecting.
function Test-Agent {return $true}
function Test-AgentIdentity {return $true}
$script:TestEthernet=[pscustomobject]@{Type='Ethernet';Address='10.77.40.10'}
$script:TestWifi=[pscustomobject]@{Type='Wireless80211';Address='10.77.40.12'}
$script:Adapters=@($script:TestEthernet)
$script:ExpectedBind='10.77.40.10'
function Get-OperatorAdapters {return $script:Adapters}
function Invoke-VerifiedClient([string]$Tool,[string[]]$TerminalArgs,[ref]$ExitStatus) {
    $script:Ran++
    $files=$Tool -like '*sftp.exe'
    $a=$TerminalArgs
    $opt=@($a|Where-Object {$_ -like 'UserKnownHostsFile=*'})[0].Split('=')[1]
    if (!(Test-Path -LiteralPath $opt) -or [IO.File]::ReadAllText((Resolve-Path $opt).Path).Trim() -cne ('pc-11,10.77.40.111 '+$entry.HostKey)) {throw 'Wrong pin'}
    if ($files) {
        if ((Get-Location).Path -ne "$RootDir\Transfers" -or $a[2] -ne 'none' -or $a[3] -ne '-S' -or $a[4] -ne "$Bin\ssh.exe"){throw 'Unexpected file transfer options'}
        $a=@($a[0..2]) + @($a[5..($a.Count-1)])
    } elseif((Get-Location).Path -cne $EventDir -or '-t' -notin $a){throw 'Wrong terminal directory'}
    # Keep the terminal options intact for ssh -G. Quiet mode avoids a TTY
    # warning on piped CI input. Check both exit status and parsed settings.
    $p=& "$Bin\ssh.exe" -G -q @a
    if($LASTEXITCODE -ne 0){throw 'OpenSSH rejected configuration'}
    foreach($line in 'hostkeyalias pc-11','user administrator','hostname 10.77.40.111',"bindaddress $script:ExpectedBind",'batchmode yes','identitiesonly yes','stricthostkeychecking true','passwordauthentication no','forwardagent no','clearallforwardings yes','hostkeyalgorithms ssh-ed25519') {
        if ($line -notin $p){throw "Missing SSH setting $line"}
    }
    $ExitStatus.Value=0
}
$script:Ran=0
$script:Answers.Enqueue('PC-02')
Assert-Throws {Open-StationTerminal $false} 'unknown station'
$script:Answers.Enqueue('PC-11')
$script:Answers.Enqueue('SSH PC-12')
Open-StationTerminal $false
Assert-True ($script:Ran -eq 0) 'wrong confirmation cancels'
$script:Answers.Enqueue('PC-11')
$script:Answers.Enqueue('SSH PC-11')
Open-StationTerminal $false
Assert-True ($script:Ran -eq 1) 'single station SSH selection, pin and native parsed options'
$script:Answers.Enqueue('PC-11')
$script:Answers.Enqueue('SFTP PC-11')
Open-StationTerminal $true
Assert-True ($script:Ran -eq 2) 'SFTP transfer directory and pin isolation'
Assert-True (@(Get-ChildItem $EventDir -Filter 'verified-*.host').Count -eq 0) 'temporary pins removed'
$log=@(Get-Content "$RootDir\Audit\actions.jsonl")
Assert-True ($log.Count -eq 4 -and ($log -join '') -notmatch 'ssh-ed25519|SHA256:|PRIVATE KEY') 'session log without key material'
$script:Adapters=@([pscustomobject]@{Type='Wireless80211';Address='10.77.40.10'})
Assert-True ((Get-ActiveOperator (Read-Roster)).ConnectionType -ceq 'Wi-Fi') 'single-address event supports its reserved IP on Wi-Fi'
Set-OperatorWifi -Address '10.77.40.12' -ExpectedFingerprint $fp -OperatorIP '10.77.40.10'
Assert-True ($null -eq (Get-ActiveOperator (Read-Roster))) 'primary address on Wi-Fi rejected for a dual-address event'
$script:Adapters=@($script:TestWifi,$script:TestEthernet)
Assert-True ((Get-ActiveOperator (Read-Roster)).ConnectionType -ceq 'Ethernet') 'Ethernet preferred even if Wi-Fi appears first'
$script:Adapters=@($script:TestWifi)
$script:ExpectedBind='10.77.40.12'
foreach ($protocol in 'SSH','SFTP') {
    $script:Answers.Enqueue('PC-11')
    $script:Answers.Enqueue("$protocol PC-11")
    Open-StationTerminal ($protocol -eq 'SFTP')
}
Assert-True ($script:Ran -eq 4) 'both SSH and SFTP use the Wi-Fi source with pinned host verification'
$script:Adapters=@([pscustomobject]@{Type='Ethernet';Address='10.77.40.12'},[pscustomobject]@{Type='Tunnel';Address='10.77.40.10'})
$script:Answers.Enqueue('PC-11')
$script:Answers.Enqueue('SSH PC-11')
Assert-Throws {Open-StationTerminal $false} 'reject wrong adapter type or unreserved address'
Assert-True ($script:Ran -eq 4 -and @(Get-ChildItem $EventDir -Filter 'verified-*.host').Count -eq 0) 'no client or leftover pin without a matching source'
Write-Output 'All terminal tests passed.'
