$ErrorActionPreference='Stop'
. "$PSScriptRoot\Test-Mock.ps1"
$file=(Resolve-Path "$PSScriptRoot\..\..\Station\12-Station.ps1").Path
$errors=$tokens=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors) {throw $errors}
$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$true)|ForEach-Object {
    . ([scriptblock]::Create($_.Extent.Text))
}
$utf8=[Text.UTF8Encoding]::new($false,$true)
$publicName='operator_ed25519.pub'
$seat='PC-01'
$homeDir=Join-Path $PSScriptRoot ([guid]::NewGuid().ToString('N'))
$folder=Join-Path $homeDir 'Station-Enrollment-20261220-123456'
$null=[IO.Directory]::CreateDirectory($folder)
$identityFile=Join-Path $homeDir 'StationIdentity.json'
[IO.File]::Copy("$hostFile.pub",(Join-Path $folder $publicName))
[IO.File]::WriteAllLines((Join-Path $folder 'Event.ini'),@('OperatorIP=10.77.40.10','ServerEndpoint=10.77.40.10:27015'))
$material=Get-OperatorMaterial $homeDir
Check ($material.Operator -eq '10.77.40.10' -and $material.Endpoint -eq '10.77.40.10:27015' -and $material.Fingerprint -ceq $native) 'operator key and event data'
Check ((Get-OperatorMaterial (Join-Path $folder $publicName)).Fingerprint -ceq $native) 'manual public key path'
Reject {Get-LocalPath '\\server\event\kit.pub'} 'network path'
Reject {Get-LocalPath 'D:\x\kit.pub:anotherstream'} 'named stream'
Reject {Assert-EventIP '203.0.113.1'} 'public address'
Reject {Assert-EventIP '10.77.40.255'} 'broadcast address'
function Get-NetAdapter {[pscustomobject]@{Name='Ethernet';InterfaceType=6;Status='Up';MacAddress='AA-BB-CC-DD-EE-FF';InterfaceIndex=2}}
function Read-Host {param($Prompt);if(!$script:inputs.Count){throw "Unexpected prompt $Prompt"};return $script:inputs.Dequeue()}
$core={param($Mode,$OperatorIP,$InterfaceAlias,$PublicKeyPath,$ExpectedFingerprint,$ServerEndpoint)
    if ($Mode -ne 'Enroll' -or $OperatorIP -ne '10.77.40.10' -or $InterfaceAlias -ne 'Ethernet' -or $ExpectedFingerprint -cne $native -or $ServerEndpoint -ne '10.77.40.10:27015'){throw 'wrong inputs'}
    $script:state.OperatorIP=$OperatorIP
    [IO.File]::WriteAllText($identityFile,(Get-StationIdentity $script:state),$utf8)
}
$script:inputs=[Collections.Generic.Queue[string]]::new()
foreach($i in @('1',$homeDir,'','','')){$script:inputs.Enqueue($i)}
Start-StationEnrollment
Check (!(Test-Path $identityFile)) 'no trust before explicit acknowledgement'
foreach($i in @('1',$homeDir,'','','PC-01','')){$script:inputs.Enqueue($i)}
Start-StationEnrollment
$export=Join-Path $folder 'PC-01.json'
Check (([IO.File]::ReadAllText($export)|ConvertFrom-Json).Fingerprint -ceq $native) 'public station JSON export'
$script:inputs.Enqueue('')
Export-StationIdentity $folder
Check ($script:inputs.Count -eq 0) 'repeat export accepted'
[IO.File]::WriteAllText($export,'old')
$script:inputs.Enqueue('')
Reject {Export-StationIdentity $folder} 'overwrite refused'
