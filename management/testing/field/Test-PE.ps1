#requires -Version 5.1
# No real deployment commands or prompts. The manifest tests use a unique local fixture.
$ErrorActionPreference='Stop'
$file=(Resolve-Path -LiteralPath "$PSScriptRoot\..\..\Field\PE.ps1").Path
if ($env:SystemDrive -eq 'X:' -or (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
    throw 'Run this test outside WinPE.'
}
try {& $file -Console; throw 'Missing desktop lockout.'}
catch {if ($_.Exception.Message -notlike 'Use this launcher only in x64 Windows PE*') {throw}}
$errors=$tokens=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors) {throw $errors}
foreach ($node in $ast.EndBlock.Statements) {
    if ($node -is [Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -in 'Assert-PeItem','Get-PeKit','Assert-PeTarget','Start-FieldDeployment') {
        . ([scriptblock]::Create($node.Extent.Text))
    }
}
function Reject-PeCase([scriptblock]$Test,[string]$Label) {
    $failed=$false
    try {& $Test | Out-Null} catch {$failed=$true}
    if (!$failed) {throw "Unsafe acceptance for $Label."}
}

$leaf='pe-check-'+[guid]::NewGuid().ToString('N')
$kit=Join-Path $PSScriptRoot $leaf
$null=New-Item -ItemType Directory -Path $kit
try {
    $null=New-Item -ItemType Directory -Path "$kit\Field","$kit\Station"
    $expected='Field/Station.ps1','Field/StationDesk.ps1','Field/View.xaml',
              'Field/Chrome.ps1','Field/Diagnostics.ps1','Field/PlayerTools.ps1','Field/Notifications.ps1','Field/RemoteDesktop.ps1',
              'Station/12-Management.ps1','Station/Set-StationSshStartup.ps1','Field/Player.cmd','Field/Station.cmd'
    $lines=@(foreach ($name in $expected+@('Field/PE.cmd','Field/PE.ps1','Field/Operator.ps1')) {
        $path=Join-Path $kit $name
        [IO.File]::WriteAllText($path,'test '+$name)
        (Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant()+'  '+$name
    })
    $manifest=Join-Path $kit 'SHA256SUMS.txt'
    [IO.File]::WriteAllLines($manifest,[string[]]$lines)
    if (((Get-PeKit $kit).Keys -join ',') -cne ($expected -join ',')) {throw 'Unexpected station payload.'}
    # Replace the one fixed target path with our disposable fixture *before* extracting
    # the file-copy logic. Hide the real disk check in the child scope.
    & {
        $install=$ast.EndBlock.Statements | Where-Object Name -eq 'Install-PeStation'
        $body=$install.Extent.Text.Replace("'W:\Program Files'",'$fixture')
        if ($body -eq $install.Extent.Text -or $body.Contains('W:')) {throw 'Cannot isolate GUI staging test.'}
        . ([scriptblock]::Create($body))
        function Assert-PeTarget { $script:checks++ }
        $script:checks=0
        $fixture=Join-Path $kit 'Fixture'
        $null=New-Item -ItemType Directory -Path $fixture
        $payload=Get-PeKit $kit
        Install-PeStation $null $payload 6>$null
        if ($script:checks -ne 2) {throw 'Missing target identity checks.'}
        $staged=Join-Path $fixture 'StationDesk Field'
        if (@(Get-ChildItem -LiteralPath $staged -Recurse -File).Count -ne $expected.Count) {throw 'Unexpected files staged.'}
        foreach ($name in $expected) {Assert-PeItem (Join-Path $staged $name) $false $payload[$name]}
        Reject-PeCase {Install-PeStation $null $payload} 'overwrite deployed tools'
    }
    [IO.File]::AppendAllText($manifest,$lines[0]+[Environment]::NewLine)
    Reject-PeCase {Get-PeKit $kit} 'duplicate'
    [IO.File]::WriteAllLines($manifest,[string[]]$lines[1..($lines.Count-1)])
    Reject-PeCase {Get-PeKit $kit} 'missing'
    [IO.File]::WriteAllLines($manifest,[string[]]$lines)
    [IO.File]::WriteAllText("$kit\Field\Station.ps1",'changed')
    Reject-PeCase {Get-PeKit $kit} 'tampered station script'
} finally {
    $dir=Get-Item -LiteralPath $kit -Force
    if ($dir.FullName -cne [IO.Path]::Combine($PSScriptRoot,$leaf) -or $dir.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Unexpected fixture path. Cleanup skipped.'
    }
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}

$media='E:\Event16'
$usb=[pscustomobject]@{Number=3;BusType='USB';UniqueId='media'}
$target=[pscustomobject]@{
    Number=0;UniqueId='SSD';SerialNumber='12345';Guid=[guid]::NewGuid();BusType='NVMe';PartitionStyle='GPT'
    IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;HealthStatus='Healthy'
}
$partition=[pscustomobject]@{PartitionNumber=3;Guid=[guid]::NewGuid()}
$known=[pscustomobject]@{Disk='SSD';Guid=$target.Guid;Partition=$partition.Guid;Media='media';Serial='12345'
    Image='C6F41BFDA6DF5F0985D55CB29E8F9E062ED1634CEE9F6C9305D8383BFE6AFE3A'}
function Update-HostStorageCache {}
function Get-Partition([string]$DriveLetter) {
    switch ($DriveLetter) {'E' {return $usb}; 'W' {return $partition}; default {throw 'Wrong drive.'}}
}
function Get-Disk {
    $objects=@($input)
    if (!$objects.Count) {return @($usb,$target)}
    if ($objects[0] -eq $usb) {return $usb}
    if ($objects[0] -eq $partition) {return $target}
    throw 'Unexpected input.'
}
Assert-PeTarget $known
foreach ($name in 'Guid','Partition','Serial','Disk','Media','Image') {
    $bad=$known.psobject.Copy()
    $bad.$name=([guid]::NewGuid()).ToString()
    Reject-PeCase {Assert-PeTarget $bad} "changed $name"
}
$target.IsReadOnly=$true
Reject-PeCase {Assert-PeTarget $known} 'read-only disk'

# The fake operator always declines shutdown. Never touch machine state.
function Get-PeKit {return @{}}
function Assert-PeItem {}
function Assert-PeTarget {}
function Stop-PeMachine {throw 'Unexpected shutdown request.'}
function Confirm-PeStep([string]$Title) {return $Title[0] -ne '5' -and $Title[0] -ne $script:skip}
function Get-Content {return '{"Disk":"SSD"}'}
function Test-Path {return $script:pending}
function Invoke-PeStage([string]$Mode) {
    $script:trace+=$Mode
    if ($Mode -eq $script:fail) {throw 'Injected failure.'}
}
function Install-PeStation($Record,$Payload) {
    if ($Record.Disk -ne 'SSD') {throw 'Wrong record.'}
    $script:trace+='Install'
}
function Test-PeSteps($SkipStep,$FailStep,$Pending,$Expected,[bool]$ErrorExpected) {
    $script:skip=$SkipStep
    $script:fail=$FailStep
    $script:pending=$Pending
    $script:trace=''
    $failed=$false
    try {Start-FieldDeployment 6>$null} catch {$failed=$true}
    if ($script:trace -cne $Expected -or $failed -ne $ErrorExpected) {
        throw "Unexpected sequence $script:trace, error=$failed."
    }
}
Test-PeSteps '1' '' $false '' $false
Test-PeSteps '2' '' $false 'Inspect' $false
Test-PeSteps '3' '' $false 'InspectDeploy' $true
Test-PeSteps '4' '' $false 'InspectDeployAccounts' $false
Test-PeSteps '' 'Inspect' $false 'Inspect' $true
Test-PeSteps '' 'Deploy' $false 'InspectDeploy' $true
Test-PeSteps '' 'Accounts' $false 'InspectDeployAccounts' $true
Test-PeSteps '' '' $true 'InspectDeployAccounts' $true
Test-PeSteps '' '' $false 'InspectDeployAccountsInstall' $false
'PASS WinPE lockout, kit integrity, disk binding, cancellation and staging order.'
