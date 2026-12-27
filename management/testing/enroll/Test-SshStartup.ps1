#requires -Version 5.1
$ErrorActionPreference='Stop'
# Extract only the policy. Never run the station entry point or its service helpers.
$file=(Resolve-Path -LiteralPath "$PSScriptRoot\..\..\Station\Set-StationSshStartup.ps1").Path
$tokens=$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors)
if ($errors) {throw $errors}
$policy=@($ast.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Invoke-StartupPolicy'
})
if ($policy.Count -ne 1) {throw 'Expected one top-level Invoke-StartupPolicy function.'}
. ([scriptblock]::Create($policy[0].Extent.Text))

function Get-VerifiedDelay {
    $script:trace+='R'
    $script:reads++
    if ($script:reads -eq $script:failRead) {throw 'Injected verification failure.'}
    return $script:delayed
}
function Set-Delay([bool]$Delayed) {
    $script:trace+=[string][int]$Delayed
    $script:delayed=$Delayed
}
function Test-PolicyCase([string]$Action,[bool]$Initial,[int]$FailAt,[bool]$ExpectError,
                         [string]$ExpectedTrace,[bool]$Final) {
    $script:delayed=$Initial
    $script:failRead=$FailAt
    $script:reads=0
    $script:trace=''
    $failure=$null
    try {$actual=Invoke-StartupPolicy -Mode $Action} catch {$failure=$_.Exception.Message}
    $case="$Action initial=$Initial failRead=$FailAt"
    if (($null -ne $failure) -ne $ExpectError -or $script:trace -cne $ExpectedTrace -or $script:delayed -ne $Final -or
        (!$ExpectError -and ($actual -isnot [bool] -or $actual -ne $Final))) {
        throw "$case failed. Calls=$script:trace final=$script:delayed error=$failure"
    }
    "PASS $case"
}

# R reads the setting, 1 enables the delay, 0 removes it. Verify after rollback.
Test-PolicyCase Inspect $false 0 $false 'R'     $false
Test-PolicyCase Inspect $true  0 $false 'R'     $true
Test-PolicyCase Inspect $true  1 $true  'R'     $true
Test-PolicyCase Check   $false 0 $true  'R'     $false
Test-PolicyCase Check   $true  0 $false 'R'     $true
Test-PolicyCase Apply   $false 1 $true  'R'     $false
Test-PolicyCase Restore $true  1 $true  'R'     $true
Test-PolicyCase Apply   $true  0 $false 'R'     $true
Test-PolicyCase Restore $false 0 $false 'R'     $false
Test-PolicyCase Apply   $false 0 $false 'R1R'   $true
Test-PolicyCase Restore $true  0 $false 'R0R'   $false
Test-PolicyCase Apply   $false 2 $true  'R1R0R' $false
Test-PolicyCase Restore $true  2 $true  'R0R1R' $true
