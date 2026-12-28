#requires -Version 5.1
# Read trusted menu functions only. No WinPE entry point, native process or real COM object.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest

$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\Menu.ps1",[ref]$null,[ref]$errors)
if ($errors.Count) {throw ($errors -join ' ')}
$names='Assert-StationIPv4','Open-StationRule','Close-StationRule','Test-StationLink','Invoke-StationLinkAction',
    'Assert-StationLoadRoot','Assert-StationSession'
$allowed=$names+'New-Object','Start-Sleep','Read-Host','Write-Host','Write-Warning','Assert-StationKit',
    'Read-StationAddress','Find-StationServer','Invoke-StationProbe','Invoke-StationDeployment','Where-Object',
    'Test-Path','Invoke-FakeMeasure'
$measureCall='& "$ram\StationNet.exe" measure $server $localIP $seat | Out-Host'
foreach ($name in $names) {
    $fn=@($ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq $name
    })
    if ($fn.Count -ne 1) {throw "Expected one definition of $name."}
    # Replace the exact native invocation before checking and loading the in-memory function.
    $code=$fn[0].Extent.Text.Replace($measureCall,'Invoke-FakeMeasure $server $localIP $seat')
    $block=[scriptblock]::Create($code)
    foreach ($node in $block.Ast.FindAll({param($n)
        $n -is [Management.Automation.Language.CommandAst] -or
        $n -is [Management.Automation.Language.InvokeMemberExpressionAst]
    },$true)) {
        if ($node -is [Management.Automation.Language.CommandAst]) {
            if ($node.GetCommandName() -notin $allowed) {throw "Unexpected command $node"}
        } elseif ($node.Member.Extent.Text -notin 'TryParse','ToString','GetAddressBytes','NewGuid','Add','Remove','Clear') {
            throw "Unexpected method $node"
        }
    }
    . $block
}

$ram='X:\StationNet'
$started='fixture.started'
$applied='fixture.applied'
$manifestHash='fixture'
$laptop='192.0.2.1'
$discovered=$laptop
$trace=[Collections.Generic.List[string]]::new()
$prompts=[Collections.Generic.List[string]]::new()
$messages=[Collections.Generic.List[string]]::new()
$rules=[pscustomobject]@{Active=$null;Name='';Unavailable=$false;FailRemove=$false}
$rules | Add-Member ScriptMethod Add {
    param($rule)
    if ($this.Active) {throw 'Overlapping firewall rules.'}
    $this.Active=$rule
    $this.Name=$rule.Name
    $trace.Add($rule.LocalPorts)
}
$rules | Add-Member ScriptMethod Remove {
    param($name)
    if ($this.FailRemove) {return} # Simulate a successful COM call leaving the rule in place.
    if (!$this.Active -or $name -cne $this.Active.Name) {throw 'Removed the wrong rule.'}
    $this.Active=$null
    $this.Name=''
    $trace.Add('close')
}
function New-Object([string]$ComObject) {
    if ($rules.Unavailable) {$trace.Add('unavailable'); throw 'COM unavailable.'}
    if ($ComObject -eq 'HNetCfg.FWPolicy2') {return @{Rules=$rules;CurrentProfileTypes=6}}
    if ($ComObject -eq 'HNetCfg.FWRule') {return @{}}
    throw "Unexpected object $ComObject."
}
function Start-Sleep {}
function Write-Host { $messages.Add($args[0]) }
function Write-Warning {}
function Read-Host {$prompts.Add($args[0]); return $answers.Dequeue()}
function Read-StationAddress {$prompts.Add('local IPv4'); return $station}
function Test-Path([string]$LiteralPath) {
    if ($LiteralPath -notin $started,$applied) {throw "Unexpected path $LiteralPath."}
    return $LiteralPath -eq $Marker
}
function Assert-StationKit($Root,$ExpectedManifest) {
    if ($Root -ne $ram -or $ExpectedManifest -cne $manifestHash) {throw 'Wrong kit.'}
    if ($Measure) {$trace.Add('verify')}
    if ($FailKit) {throw 'Kit checksum failed.'}
}
function Assert-TestRule($Port,$Remote) {
    $rule=$rules.Active
    if (!$rule.Name -or !$rule.Enabled -or $rule.Profiles -ne 6 -or $rule.Protocol -ne 17 -or
        $rule.Direction -ne 1 -or $rule.Action -ne 1 -or
        $rule.InterfaceTypes -ne 'Lan' -or $rule.ApplicationName -ne "$ram\StationNet.exe" -or
        $rule.LocalPorts -ne $Port -or $rule.RemoteAddresses -ne $Remote) {throw "Unexpected scope for UDP $Port."}
}
function Find-StationServer($LocalIP) {
    if ($LocalIP -ne $station) {throw 'Wrong discovery interface.'}
    if ($rules.Active) {Assert-TestRule '47832' 'LocalSubnet'}
    $trace.Add('find')
    return $discovered
}
function Invoke-StationProbe($Server,$LocalIP,$Seat,$Mode) {
    if ($Server -ne $laptop -or $LocalIP -ne $station -or $Seat -cne $Replies[0]) {throw 'Wrong probe target.'}
    if ($rules.Active) {Assert-TestRule '47831' $laptop}
    $trace.Add($Mode)
    if ($failProbe) {throw 'Simulated probe failure.'}
}
function Invoke-FakeMeasure($Server,$LocalIP,$Seat) {
    if ($Server -ne $laptop -or $LocalIP -ne $station -or $Seat -cne $Replies[0]) {throw 'Wrong measurement target.'}
    if ($rules.Active) {Assert-TestRule '47831' $laptop}
    $trace.Add('measure')
    if ($FailMeasure) {throw 'Simulated measurement error.'}
}
function Invoke-StationDeployment($Selection,$Link,$Lease) {
    if ($Selection.Stamp -ne 'fixture' -or $Link.Seat -cne $Replies[0] -or $Link.LocalIP -ne $station -or
        $Link.Server -ne $laptop -or $Link.Unicast -ne ($Replies[1] -eq 'TCP')) {throw 'Wrong deployment arguments.'}
    if ($rules.Active -and $Lease.Name -cne $rules.Active.Name) {throw 'Lost the firewall lease.'}
    $trace.Add('deploy')
}

function Test-Link([string[]]$Replies,[string]$Expected,[string]$Reject,[switch]$Deploy,[switch]$FailProbe,
    [switch]$Measure,[int]$ExitCode,[switch]$FailMeasure,[switch]$FailKit,[string]$Marker) {
    $answers=[Collections.Generic.Queue[string]]::new($Replies)
    $trace.Clear()
    $prompts.Clear()
    $messages.Clear()
    $LASTEXITCODE=$ExitCode
    $selection=if ($Deploy) {@{Stamp='fixture'}}
    try {Invoke-StationLinkAction $selection -Measure:$Measure}
    catch {
        if (!$Reject -or $_.Exception.Message -notlike "*$Reject*") {throw}
        $Reject=''
    }
    if ($Reject) {throw "Expected rejection with '$Reject'."}
    if ($Measure -and ($messages -match '\bpass(ed)?\b')) {throw 'The menu reported a pass for a RAM test.'}
    if ($answers.Count -or $rules.Active -or ($trace -join ' ') -cne $Expected) {
        throw "Unexpected steps '$trace' for '$Replies'. Expected '$Expected'."
    }
}

function Test-StationKitPaths {
    $errors=$null
    $prep=[Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\Prepare-Key.ps1",[ref]$null,[ref]$errors)
    if ($errors.Count) {throw ($errors -join ' ')}
    $parameters=@($prep.ParamBlock.Parameters | ForEach-Object {$_.Name.VariablePath.UserPath})
    if (($parameters -join ',') -cne 'DriveLetter,Copy' -or
        !$prep.Extent.Text.Contains('$name=''StationNet''') -or
        !$prep.Extent.Text.Contains('$destination=Join-Path $root $name')) {
        throw 'Only the StationNet USB folder should be available.'
    }
    Assert-StationLoadRoot 'D:\StationNet'
    Assert-StationLoadRoot 'e:\stationnet'
    foreach ($root in 'X:\StationNet','D:\Other\StationNet','D:\StationNet\Test','D:\StationNetTest',
        'E:\StationNetLong','D:\StationNetTCP','E:\StationNetFlight') {
        $blocked=$false
        try {Assert-StationLoadRoot $root} catch {$blocked=$true}
        if (!$blocked) {throw "Unexpected USB root accepted: $root"}
    }
    Assert-StationSession "Deploy $manifestHash" $manifestHash
    foreach ($record in '','RamOnly fixture','Deploy other','Unknown fixture') {
        $blocked=$false
        try {Assert-StationSession $record $manifestHash} catch {$blocked=$true}
        if (!$blocked) {throw 'Bad session record accepted.'}
    }
}
Test-StationKitPaths

function Test-StationMenu {
    # Exercise the actual dispatch loop with all disk, account and power operations mocked.
    $loop=@($ast.EndBlock.Statements | Where-Object {$_ -is [Management.Automation.Language.WhileStatementAst]})
    if ($loop.Count -ne 1) {throw 'Expected one StationNet menu.'}
    $code=$loop[0].Extent.Text.Replace('& X:\Windows\System32\wpeutil.exe shutdown','Invoke-FakeShutdown')
    $code=$code.Replace('& "$ram\Deploy-Network.ps1"','Invoke-FakeInstall')
    $menu=[scriptblock]::Create($code)
    $safe='Test-Path','Write-Host','Write-Warning','Read-Host','Assert-StationKit','Invoke-FakeInstall',
        'Invoke-FakeShutdown','Invoke-StationLinkAction'
    foreach ($node in $menu.Ast.FindAll({param($n)
        $n -is [Management.Automation.Language.CommandAst] -or
        $n -is [Management.Automation.Language.InvokeMemberExpressionAst]
    },$true)) {
        if ($node -isnot [Management.Automation.Language.CommandAst] -or $node.GetCommandName() -notin $safe) {
            throw "Unexpected menu call $node"
        }
    }
    function Invoke-FakeShutdown {$trace.Add('shutdown')}
    function Invoke-FakeInstall($Mode,$Selection) {
        $trace.Add($Mode)
        if ($Mode -eq 'Inspect') {$Selection.Stamp='fixture'}
        if ($Mode -eq 'Accounts' -and $state.AccountsSucceed) {$state.Marker=''}
    }
    function Test-Path([string]$LiteralPath) {
        if ($LiteralPath -notin $started,$applied) {throw "Unexpected menu path $LiteralPath."}
        return $LiteralPath -eq $state.Marker
    }
    $state=@{Marker='';AccountsSucceed=$false}
    $done=$Measure=$FailKit=$FailMeasure=$FailProbe=$false
    $LASTEXITCODE=0
    $station='192.0.2.11'
    $Replies=@('PC-01','')
    $answers=[Collections.Generic.Queue[string]]::new([string[]]@(
        '1','7','4','5','6','PC-01',$laptop,'','2','3','PC-01','',$laptop,'','Q'))
    $trace.Clear()
    $messages.Clear()
    & $menu
    $choices=@($messages -match '^\d  ' | Select-Object -Unique)
    if ($answers.Count -or ($trace -join ' ') -cne 'verify measure Inspect Inspect auto deploy' -or
        $choices.Count -ne 3 -or !($choices -match '^6  Test multicast 2 GiB \(uncapped, RAM only\)$')) {
        throw "Unexpected initial menu choices or actions: $choices / $trace"
    }
    $state.Marker=$applied
    $answers=[Collections.Generic.Queue[string]]::new([string[]]@('6','3','2','4','5','Q'))
    $trace.Clear()
    $messages.Clear()
    & $menu
    if ($answers.Count -or ($trace -join ' ') -cne 'Accounts' -or ($messages -match '^[2356]  ')) {
        throw "Wrong options after installation: $trace"
    }
    $state.AccountsSucceed=$true
    $answers=[Collections.Generic.Queue[string]]::new([string[]]@('4','6','3','2','5'))
    $trace.Clear()
    $messages.Clear()
    & $menu
    if ($answers.Count -or ($trace -join ' ') -cne 'Accounts shutdown' -or
        ($messages -match '^[236]  ') -or !($messages -match '^5  Power off')) {
        throw "Wrong actions after verified account setup: $trace"
    }
    $state.Marker=$started
    $trace.Clear()
    $blocked=$false
    try {& $menu} catch {$blocked=$_.Exception.Message -like 'STOP. Deployment started*'}
    if (!$blocked -or $trace.Count) {throw 'Interrupted deployment allowed menu actions.'}
}
Test-StationMenu

foreach ($i in 1..15) {
    $station="192.0.2.$(10+$i)"
    Test-Link @(('PC-{0:00}' -f $i),'','','YES') '47832 find close 47831 auto deploy close' -Deploy
}
Test-Link @('PC-15','TCP',$laptop) 'tcp deploy' -Deploy
Test-Link @() '' 'Inspect the deployment disk first'
Test-Link @('PC-02','',$laptop,'') 'auto deploy' -Deploy
Test-Link @('PC-02','',$laptop,'yes') 'auto deploy' -Deploy
Test-Link @('PC-02','','','') 'find auto deploy' -Deploy
Test-Link @('PC-02','',$laptop,'YES') '47831 auto deploy close' -Deploy
Test-Link @('PC-01','','YES') 'verify 47832 find close verify 47831 measure close' -Measure
Test-Link @('PC-15',$laptop,'') 'verify measure' -Measure
Test-Link @('PC-07',$laptop,'YES') 'verify 47831 measure close' 'No passing measurement' -Measure -ExitCode 1
Test-Link @('PC-07',$laptop,'YES') 'verify 47831 measure close' 'Simulated measurement error' -Measure -FailMeasure
Test-Link @('PC-07',$laptop,'YES') 'verify' 'Kit checksum failed' -Measure -FailKit
Test-Link @('PC-07',$station,'') '' 'different' -Measure
Test-Link @('PC-16') '' 'Invalid seat' -Measure
Test-Link @() '' 'cannot deploy' -Measure -Deploy
Test-Link @('PC-01','239.1.1.1') '' 'IPv4' -Measure
foreach ($marker in $started,$applied) {
    Test-Link @('PC-07',$laptop,'YES') 'verify 47831 close' 'already started' -Measure -Marker $marker
}
$discovered=$null
Test-Link @('PC-03','','YES',$laptop) 'verify 47832 find close verify 47831 measure close' -Measure
Test-Link @('PC-03','','YES','') 'verify 47832 find close' 'cancelled' -Measure
Test-Link @('PC-03','','','YES',$laptop) '47832 find close 47831 auto deploy close' -Deploy
Test-Link @('PC-03','','','YES','') '47832 find close' 'cancelled' -Deploy
Test-Link @('PC-16') '' 'Invalid seat' -Deploy
Test-Link @('PC-01','UDP') '' 'Unknown transport' -Deploy
Test-Link @('PC-01','','239.1.1.1') '' 'IPv4' -Deploy
Test-Link @('PC-01','TCP','') '' 'cancelled' -Deploy
Test-Link @('PC-01','TCP','239.1.1.1') '' 'IPv4' -Deploy
Test-Link @('PC-01','TCP',$station) '' 'different' -Deploy
Test-Link @('PC-04','',$laptop,'YES') '47831 auto close' 'Simulated probe failure' -Deploy -FailProbe
$rules.Unavailable=$true
Test-Link @('PC-05','',$laptop,'YES') 'unavailable auto deploy' -Deploy
Test-Link @('PC-05',$laptop,'YES') 'verify unavailable measure' -Measure
$rules.Unavailable=$false

$lease=@{}
if (!(Open-StationRule $lease $laptop)) {throw 'Failed to open the simulated data rule.'}
$rules.FailRemove=$true
$failed=$false
try {Close-StationRule $lease} catch {$failed=$true}
if (!$failed -or !$rules.Active -or $lease.Name -cne $rules.Active.Name) {throw 'Cleanup failure was lost.'}
$rules.FailRemove=$false
Close-StationRule $lease
if ($rules.Active -or $lease.Count) {throw 'Retry did not clear the lease.'}
'PASS simulated receiver menu for 15 seats, one 2 GiB multicast test, deployment, discovery, TCP fallback, consent, rule scope and cleanup.'
