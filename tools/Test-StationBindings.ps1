#Requires -Version 5.1
# No elevated entry points, service control, account changes or real signing operations.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath "$PSScriptRoot\..").Path
$src="$root\management"
. "$PSScriptRoot\Studio-Publisher.ps1"
function Expect-Failure4([scriptblock]$Action,[string]$Expected) {
    try {& $Action|Out-Null} catch {
        if ($_.Exception.Message -notlike $Expected){throw}
        return
    }
    throw "Expected a refusal matching $Expected"
}
$checked=0
foreach ($section in 'tools','management\Studio','management\Station','management\Laptop\Kit','management\Field','deployment\18-Rebuild','deployment\16-DeploymentMedia','deployment\10-Accounts'){
    foreach ($file in Get-ChildItem -LiteralPath "$root\$section" -Filter '*.ps1' -Recurse -File){
        $tokens=$errors=$null
        $null=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
        if ($errors){throw "Unusable PowerShell source in $($file.Name) at $($errors[0].Extent.StartLineNumber). $($errors[0].Message)"}
        $checked++
    }
}
"PASS Parsed $checked Windows PowerShell inputs including the committed-image verifier."
foreach($row in @(
    @{Name='Get-InstalledStationRoot';File='12-Management.ps1'},
    @{Name='Get-InstalledDelayCore';File='Set-StationSshStartup.ps1'}
)){
    $tokens=$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile("$src\Station\$($row.File)",[ref]$tokens,[ref]$errors)
    $functions=@($ast.EndBlock.Statements|Where-Object {$_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq $row.Name})
    if ($functions.Count -ne 1 -or $errors.Count){throw 'Missing station setup path checks.'}
    . ([scriptblock]::Create($functions[0].Extent.Text))
}
$programFiles=[Environment]::GetFolderPath('ProgramFiles')
foreach($product in 'StationDesk','StationDesk Field'){
    $app="$programFiles\$product"
    $core="$app\Station\12-Management.ps1"
    if ((Get-InstalledStationRoot $core) -cne $app -or (Get-InstalledDelayCore "$app\Station") -cne $core){throw "Wrong path binding for $product"}
    "PASS Both station helpers independently resolve $product."
}
foreach($bad in "$programFiles\StationDesk.previous-1234\Station","$programFiles\StationDesk\Field",
    "$programFiles\StationDesk\Station\..\Station","$programFiles\StationDesk\Station.old","$env:TEMP\StationDesk\Station"){
    if (Get-InstalledStationRoot "$bad\12-Management.ps1"){throw 'Accepted a misplaced helper.'}
    Expect-Failure4 {Get-InstalledDelayCore $bad} '*installed station tool*'
}
'PASS Moved, previous, unrelated and unnormalized station paths refused.'
foreach($url in 'http://time.certum.pl','http://time.certum.pl/','https://timestamp.example.test/rfc3161'){
    Assert-SigningTimestamp4 ([uri]$url)
}
foreach($url in 'file:///local','http://example.test/','http://time.certum.pl.evil.test/','http://time.certum.pl/custom',
    'https://user@example.test/','https://example.test/t?extra=1','https://example.test/a#fragment','https://example.test/a b'){
    Expect-Failure4 {Assert-SigningTimestamp4 ([uri]$url)} '*RFC 3161*'
}
'PASS Timestamp selection rejects foreign HTTP, credentials, query strings, fragments and raw whitespace.'
$base=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$leaf='sd-binding-'+[guid]::NewGuid().ToString('N')
$temp=[IO.Path]::Combine($base,$leaf)
$null=New-Item -ItemType Directory -Path $temp
try {
    foreach ($rel in 'Station\12-Management.ps1','Station\Set-StationSshStartup.ps1','Field\Station.ps1'){
        $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$temp\$rel"))
        [IO.File]::Copy("$src\$rel","$temp\$rel",$false)
    }
    $original=@(Get-ChildItem -LiteralPath $temp -Recurse -File|Get-FileHash|Select-Object -ExpandProperty Hash)
    Set-StudioScriptSignatures4 $temp Client $null
    $order=[Collections.Generic.List[string]]::new()
    # Pure byte mutation simulates the change of digest at each dependency.
    # No key or external signer is used. No signature is generated.
    function Add-PublisherSignature4([string]$File,$Publisher) {
        if ($Publisher -cne 'test-only' -or !$File.StartsWith($temp+'\') -or ![IO.File]::Exists($File)){throw 'Only fixture inputs are permitted.'}
        $order.Add([IO.Path]::GetFileName($File))
        [IO.File]::AppendAllText($File,[Environment]::NewLine+'# disposable fixture',[Text.Encoding]::ASCII)
    }
    Set-StudioScriptSignatures4 $temp Client 'test-only'
    if (($order -join '|') -cne '12-Management.ps1|Set-StationSshStartup.ps1|Station.ps1'){throw 'Station helper processing order changed.'}
    $core=(Get-FileHash -LiteralPath "$temp\Station\12-Management.ps1").Hash
    $delay=(Get-FileHash -LiteralPath "$temp\Station\Set-StationSshStartup.ps1").Hash
    $setup=[IO.File]::ReadAllText("$temp\Field\Station.ps1")
    $startup=[IO.File]::ReadAllText("$temp\Station\Set-StationSshStartup.ps1")
    $image='CA16E2A8909401D7F4DD07C898EA4389B1A8FC4EFAC7CC3062A1E3B1470396F8'
    if ($core -in $original -or $delay -in $original -or !$startup.Contains($core) -or !$setup.Contains($core) -or
        !$setup.Contains($delay) -or !$startup.Contains($image) -or !$setup.Contains($image)){throw 'Station verifier references are invalid.'}
    Expect-Failure4 {Set-StudioScriptSignatures4 $temp Client 'test-only'} '*helper changed*'
    'PASS Nested verifier binding, immutable maintenance reference and changed-source refusal on test data.'
} finally {
    $dir=Get-Item -LiteralPath $temp -Force
    if ($dir.FullName -cne [IO.Path]::Combine($base,$leaf) -or $dir.Name -cnotmatch '^sd-binding-[0-9a-f]{32}\z' -or
        ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Check temporary test directory.'}
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}
