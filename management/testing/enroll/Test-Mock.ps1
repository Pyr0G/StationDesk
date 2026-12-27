$ErrorActionPreference='Stop'
$file=(Resolve-Path "$PSScriptRoot\..\..\Station\12-Management.ps1").Path
$errors=$tokens=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors) {throw $errors}
$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$true)|ForEach-Object {
    . ([scriptblock]::Create($_.Extent.Text))
}
function Check([bool]$result,[string]$message){if (!$result) {throw $message};"PASS $message"}
function Reject([scriptblock]$probe,[string]$msg) {
    $rejected=$false
    try {& $probe|Out-Null} catch {$rejected=$true}
    Check $rejected $msg
}
$hostFile=Join-Path $PSScriptRoot 'fixture'
$data=[byte[]](0,0,0,11,115,115,104,45,101,100,50,53,53,49,57,0,0,0,32)+(1..32)
$line='ssh-ed25519 '+[Convert]::ToBase64String($data)
[IO.File]::WriteAllText("$hostFile.pub",$line+' test public fixture')
$kp=Read-PublicKey "$hostFile.pub"
$native=(& "$env:WINDIR\System32\OpenSSH\ssh-keygen.exe" -lf "$hostFile.pub" -E sha256).Split(' ')[1]
Check ($kp.Line -ceq $line -and $kp.Fingerprint -ceq $native) 'fingerprint matches Windows OpenSSH'
$state=[pscustomobject]@{Host='PC-01';Admin='administrator';Mac='AA-BB-CC-DD-EE-FF';Address='10.77.40.101';Alias='Ethernet';OperatorIP='10.77.40.10';Key=$kp.Line}
$identity=(Get-StationIdentity $state)|ConvertFrom-Json
Check ($identity.Fingerprint -ceq $native -and $identity.Host -eq 'PC-01' -and $identity.HostKey -ceq $line) 'public identity JSON'
$conf=Get-ServerConfig $state
Check ($conf -match 'AllowUsers administrator@10.77.40.10' -and $conf -match 'PasswordAuthentication no' -and $conf -match 'AddressFamily inet' -and $conf -match 'AuthenticationMethods publickey') 'SSH policy'
foreach ($test in @('10.0.0.01','127.0.0.1','0.0.0.0','224.1.1.1','1.2.3.4;echo hello','::1','')) {Reject {Assert-IP $test} "malformed address $test"}
function Get-NetAdapter {param($Name);[pscustomobject]@{Name=$Name;InterfaceIndex=2;InterfaceType=6;MacAddress='AA-BB-CC-DD-EE-FF';Status='Up'}}
function Get-NetIPAddress {param($AddressFamily,$InterfaceIndex,$AddressState);[pscustomobject]@{IPAddress='10.77.40.101';SkipAsSource=$false}}
$net=Get-StationNetwork 'Ethernet' '10.77.40.10'
Check ($net.Address -eq $state.Address -and $net.Mac -eq $state.Mac) 'wired adapter identity'
Reject {Get-StationNetwork '*net' '10.77.40.10'} 'wildcards'
Reject {Get-StationNetwork 'Ethernet' '10.77.40.101'} 'self-target'
[IO.File]::WriteAllLines("$hostFile-bad.pub",@($line,$line))
Reject {Read-PublicKey "$hostFile-bad.pub"} 'multiple keys'
$sshd='C:\Windows\System32\OpenSSH\sshd.exe'
$eventRule='Station12-Operator-SSH'
function Get-CimInstance {param($ClassName,$Filter);[pscustomobject]@{StartName='LocalSystem';PathName='"%SystemRoot%\System32\OpenSSH\sshd.exe"'}}
function Get-NetFirewallProfile {param($PolicyStore);[pscustomobject]@{Enabled='True';DefaultInboundAction='Block'}}
function Get-NetFirewallRule {param($PolicyStore,$Enabled,$Direction,$Action);$testRules}
function Get-NetFirewallApplicationFilter {param($PolicyStore,$AssociatedNetFirewallRule);[pscustomobject]@{Program=$AssociatedNetFirewallRule.ApplicationName;Package='Any'}}
function Get-NetFirewallPortFilter {param($PolicyStore,$AssociatedNetFirewallRule);[pscustomobject]@{Protocol=$AssociatedNetFirewallRule.Protocol;LocalPort=$AssociatedNetFirewallRule.LocalPorts}}
function Get-NetFirewallServiceFilter {param($PolicyStore,$AssociatedNetFirewallRule);[pscustomobject]@{Service='Any'}}
$testRules=@([pscustomobject]@{Enabled=$true;Direction=1;Action=1;Protocol=6;Name='other';ApplicationName='C:\Other.exe';LocalPorts='*'})
Assert-ServerPolicy
'PASS unrelated application allowed'
$testRules[0].ApplicationName=''
foreach($ports in '22','1-23','80,22','*','') {$testRules[0].LocalPorts=$ports;Reject {Assert-ServerPolicy} "broad rule ($ports)"}
function Get-NetFirewallRule {param($Name,$PolicyStore);[pscustomobject]@{Enabled='True';Direction='Inbound';Action='Allow'}}
function Get-NetFirewallPortFilter {[pscustomobject]@{Protocol='TCP';LocalPort='22'}}
function Get-NetFirewallAddressFilter {[pscustomobject]@{RemoteAddress='10.77.40.10';LocalAddress='10.77.40.101'}}
function Get-NetFirewallInterfaceFilter {[pscustomobject]@{InterfaceAlias='Ethernet'}}
function Get-NetFirewallApplicationFilter {[pscustomobject]@{Program=$sshd}}
Assert-EventRule $state
'PASS narrow firewall rule'
$identityBefore=Get-StationIdentity $state
Add-Member -InputObject $state -NotePropertyName OperatorWifiIP -NotePropertyValue '10.77.40.11'
Check ((Get-StationIdentity $state) -ceq $identityBefore) 'unchanged public identity for two operator addresses'
Check (((Get-ServerConfig $state) -split '\r?\n') -ccontains 'AllowUsers administrator@10.77.40.10 administrator@10.77.40.11') 'exact user and source restrictions for both addresses'
Reject {Assert-EventRule $state} 'missing second source'
$testAddresses=@('10.77.40.11','10.77.40.10')
function Get-NetFirewallAddressFilter {[pscustomobject]@{RemoteAddress=$testAddresses;LocalAddress='10.77.40.101'}}
Assert-EventRule $state
'PASS exact firewall pair in reverse order'
$testAddresses+='10.77.40.12'
Reject {Assert-EventRule $state} 'unexpected third source'
$testAddresses=@('10.77.40.10','Any')
Reject {Assert-EventRule $state} 'wildcard in place of Wi-Fi source'
$testAddresses=@('10.77.40.10','10.77.40.10')
Reject {Assert-EventRule $state} 'duplicate source'
foreach ($invalid in '','10.77.40.10','10.77.40.101','10.77.40.0','172.32.0.5','127.0.0.1','10.77.40.255','10.77.40.11/24','10.77.40.011','8.8.8.8','10.77.40.10 administrator@*') {
    $state.OperatorWifiIP=$invalid
    Reject {Get-ServerConfig $state} "invalid Wi-Fi address [$invalid]"
}
$state.OperatorWifiIP=@('10.77.40.11','10.77.40.12')
Reject {Get-ServerConfig $state} 'multiple addresses in Wi-Fi field'
$state.PSObject.Properties.Remove('OperatorWifiIP')
$testAddresses='10.77.40.10'
Check ((Get-ServerConfig $state) -ceq $conf) 'single-address config preserved'
$state.OperatorIP='10.77.40.11'
Reject {Assert-EventRule $state} 'different operator'
