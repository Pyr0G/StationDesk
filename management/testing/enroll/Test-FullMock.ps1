$ErrorActionPreference='Stop'
. "$PSScriptRoot\Test-Mock.ps1"
$content=[IO.File]::ReadAllText($file)
$tail=[ScriptBlock]::Create("param([string]`$OperatorWifiIP='')`n"+$content.Substring($content.IndexOf('Assert-RealPath $actions')))
$station=[IO.Path]::Combine($PSScriptRoot,([guid]::NewGuid().ToString('N')))
$serverDir=Join-Path $station 'ssh'
$config=Join-Path $serverDir 'sshd_config'
$authorized=Join-Path $serverDir 'administrators_authorized_keys'
$stateFile=Join-Path $station 'ManagementState.json'
$identityFile=Join-Path $station 'StationIdentity.json'
$hostFile=Join-Path $serverDir 'ssh_host_ed25519_key'
$reg=Join-Path $station 'registry'
$shellPath='FixtureShell'
$trustedSids=@('S-1-5-18','S-1-5-32-544')
$null=[IO.Directory]::CreateDirectory($serverDir)
$null=[IO.Directory]::CreateDirectory($reg)
$eventRule='Station12-Operator-SSH'
$defaultRule='OpenSSH-Server-In-TCP'
$OperatorIP='10.77.40.10'
$InterfaceAlias='Ethernet'
$PublicKeyPath="$PSScriptRoot\fixture.pub"
$ExpectedFingerprint=$native
$ServerEndpoint='10.77.40.10:27015'
$actions=Join-Path $station '12-Actions.ps1'
[IO.File]::WriteAllText($actions,'param($Action,$ServerEndpoint);if($failInstall -and $Action -eq "Install"){throw "Injected error"}')
[IO.File]::WriteAllText("$station\10-Accounts.ps1",'param([switch]$Check);if(!$Check){throw "Check required"}')
[IO.File]::WriteAllText("$station\11-Restrictions.ps1",'param($Mode,$Tools);if($Mode -ne "Verify" -or $Tools -ne "Standard"){throw "Verify required"}')
$script:aclStore=@{}
$script:failInstall=$false
$script:haveRule=$false
$script:sshRunning=$false
$script:start='Disabled'
$script:regValue=$null
$script:aclStore[$serverDir]=[Security.AccessControl.DirectorySecurity]::new()
$script:aclStore[$serverDir].SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
function Set-Acl {param($LiteralPath,$AclObject);$script:aclStore[$LiteralPath]=$AclObject}
function Get-Acl {param($LiteralPath);$script:aclStore[$LiteralPath]}
function Get-LocalUser {[pscustomobject]@{Name='Administrator';SID=[pscustomobject]@{Value='S-1-5-21-99-500'};Enabled=$true}}
function Assert-ServerPolicy {}
function Get-ItemPropertyValue {param($Path,$Name);if($Name -eq 'MachineGuid'){'fake-guid'}else{$script:regValue}}
function Get-ItemProperty {param($LiteralPath);[pscustomobject]@{DefaultShell=$script:regValue}}
function New-ItemProperty {param($LiteralPath,$Name,$Value,$PropertyType);$script:regValue=$Value}
function Remove-ItemProperty {param($LiteralPath,$Name);$script:regValue=$null}
function Get-Service {param($Name);$status=if($script:sshRunning){'Running'}else{'Stopped'};$obj=[pscustomobject]@{Status=$status;StartType=$script:start};$obj|Add-Member -MemberType ScriptMethod -Name WaitForStatus -Value {};return $obj}
function Set-Service {param($Name,$StartupType);$script:start=$StartupType}
function Start-Service {param($Name);$script:sshRunning=$true}
function Stop-Service {param($Name,[switch]$Force);$script:sshRunning=$false}
function Get-Process {param($Name)}
function Get-NetTCPConnection {param($LocalPort,$State);if($script:sshRunning -and ($State -eq 'Listen' -or $script:sessions)){[pscustomobject]@{LocalAddress='10.77.40.101';OwningProcess=24}}}
function Get-CimInstance {param($ClassName,$Filter);[pscustomobject]@{ProcessId=24}}
function Get-NetFirewallRule {param($Name,$PolicyStore);if($Name -eq $eventRule -and $script:haveRule){[pscustomobject]@{Enabled='True';Direction='Inbound';Action='Allow'}}}
function Disable-NetFirewallRule {process{}}
function Remove-NetFirewallRule {process{$script:haveRule=$false}}
function New-NetFirewallRule {param($Name,$RemoteAddress);$script:haveRule=$true;$script:testAddresses=$RemoteAddress}
function Set-NetFirewallRule {
    param($Name,$RemoteAddress)
    if (!$script:haveRule -or $Name -ne $eventRule -or $script:sshRunning) {throw 'Expected existing event rule with SSH stopped.'}
    $script:testAddresses=$RemoteAddress
    if ($script:failRule) {$script:failRule=$false;throw 'Injected rule failure'}
}
function Get-NetFirewallApplicationFilter {[pscustomobject]@{Program='MockServer'}}
function Remove-Item {param($LiteralPath,[switch]$Force);if(!$LiteralPath.StartsWith($station+'\')){throw 'bad mock path'};[IO.File]::Move($LiteralPath,$station+'\mock-retired'+[guid]::NewGuid().ToString('N'))}
function MockKeyGen { [IO.File]::WriteAllText($hostFile,'dummy key file');[IO.File]::Copy($PublicKeyPath,"$hostFile.pub");$global:LASTEXITCODE=0 }
function MockServer {$global:LASTEXITCODE=0}
$sshd='MockServer'
$generator='MockKeyGen'
$oldName=$env:COMPUTERNAME
try {
    $env:COMPUTERNAME='PC-01'
    $Mode='Enroll'
    & $tail
    Check ($script:haveRule -and $script:sshRunning -and $script:start -eq 'Automatic' -and $script:regValue -eq $shellPath) 'mock server activated'
    $before=[IO.File]::ReadAllText($identityFile)
    & $tail
    Check ([IO.File]::ReadAllText($identityFile) -ceq $before) 'repeat enrollment preserves identity'
    $OperatorIP='10.77.40.11'
    Reject {& $tail} 'conflicting operator during re-enrollment'
    $OperatorIP='10.77.40.10'
    $Mode='Verify'
    & $tail
    $originalConfig=[IO.File]::ReadAllText($config)
    $originalState=[IO.File]::ReadAllText($stateFile)
    $Mode='UpdateOperator'
    Reject {& $tail} 'missing Wi-Fi input'
    Reject {& $tail -OperatorWifiIP '10.77.40.101'} 'station address as Wi-Fi input'
    $OperatorIP='10.77.40.12'
    Reject {& $tail -OperatorWifiIP '10.77.40.11'} 'wrong primary operator'
    $OperatorIP='10.77.40.10'
    $script:sessions=$true
    Reject {& $tail -OperatorWifiIP '10.77.40.11'} 'active session during source change'
    $script:sessions=$false
    $script:testAddresses=@('10.77.40.10','Any')
    Reject {& $tail -OperatorWifiIP '10.77.40.11'} 'existing policy drift'
    $script:testAddresses=@('10.77.40.10')
    $script:failRule=$true
    try {& $tail -OperatorWifiIP '10.77.40.11';throw 'Missed injected error'}catch{if($_.Exception.Message -notmatch 'Operator update rolled back: Injected rule failure'){throw}}
    Check ($script:sshRunning -and [IO.File]::ReadAllText($stateFile) -ceq $originalState -and [IO.File]::ReadAllText($config) -ceq $originalConfig -and ($script:testAddresses -join ',') -ceq $OperatorIP) 'failed operator update restored prior policy'
    & $tail -OperatorWifiIP '10.77.40.11'
    & $tail -OperatorWifiIP '10.77.40.11'
    Check ($script:sshRunning -and $script:start -eq 'Automatic' -and [IO.File]::ReadAllText($identityFile) -ceq $before -and ($script:testAddresses -join ',') -ceq '10.77.40.10,10.77.40.11') 'add Wi-Fi in place without key rotation'
    $Mode='Verify'
    & $tail
    $Mode='Enroll'
    Reject {& $tail} 're-enroll cannot silently remove Wi-Fi'
    $Mode='UpdateOperator'
    & $tail -OperatorWifiIP '10.77.40.12'
    Check (($script:testAddresses -join ',') -ceq '10.77.40.10,10.77.40.12') 'replace only Wi-Fi address'
    & $tail -OperatorWifiIP ''
    Check ([IO.File]::ReadAllText($config) -ceq $originalConfig -and ($script:testAddresses -join ',') -ceq $OperatorIP -and !(Get-EnrollmentState).PSObject.Properties['OperatorWifiIP']) 'remove Wi-Fi access'
    $Mode='Withdraw'
    & $tail
    Check (!$script:haveRule -and !$script:sshRunning -and !$script:regValue -and !(Test-Path $stateFile)) 'clean withdrawal'
    & $tail
    $Mode='Enroll'
    & $tail -OperatorWifiIP '10.77.40.11'
    Check (($script:testAddresses -join ',') -ceq '10.77.40.10,10.77.40.11') 'enroll both operator sources'
    $Mode='Withdraw'
    & $tail
    $script:failInstall=$true
    $Mode='Enroll'
    try {& $tail;throw 'Missed injected error'}catch{if($_.Exception.Message -notmatch 'Enrollment rolled back: Injected error'){throw}}
    Check (!$script:haveRule -and !$script:sshRunning -and !$script:regValue -and !(Test-Path $stateFile)) 'failed enrollment rolls back'
} finally {$env:COMPUTERNAME=$oldName}
