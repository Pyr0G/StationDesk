#requires -Version 5.1
# Read and evaluate only the pure identity comparison. Never invoke the deployment entry point.
$ErrorActionPreference='Stop'
$tokens=$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\Invoke-Generalize.ps1",[ref]$tokens,[ref]$errors)
if ($errors) {throw $errors}
$defs=@($ast.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -eq 'Test-CloneIdentity'
})
if ($defs.Count -ne 1) {throw 'Expected one clone identity check.'}
. ([scriptblock]::Create($defs[0].Extent.Text))
$fixture=@{
    ReferenceUuid='00001111-2222-4333-8444-555566667777'
    ReferenceMac='080027AABB11'
    CloneUuid='11223344-5566-4788-9911-aabbccddeeff'
    CloneMac='080027AABB12'
    GuestUuid='11223344-5566-4788-9911-AABBCCDDEEFF'
    GuestMac='08-00-27-AA-BB-12'
}
$swapped='44332211-6655-8847-9911-aabbccddeeff'
function Assert-IdentityCase([string]$Field,[string]$Value,[bool]$Expected) {
    $values=$fixture.Clone()
    $values[$Field]=$Value
    if ((Test-CloneIdentity @values) -ne $Expected) {throw "Unexpected clone identity result for $Field."}
}
if (!(Test-CloneIdentity @fixture)) {throw 'Expected an exact match.'}
Assert-IdentityCase GuestUuid $swapped $true
Assert-IdentityCase GuestMac '08:00:27:aa:bb:12' $true
Assert-IdentityCase GuestMac $fixture.CloneMac $true
Assert-IdentityCase GuestUuid $fixture.ReferenceUuid $false
Assert-IdentityCase GuestUuid 'ffffffff-1111-2222-3333-444455556666' $false
Assert-IdentityCase ReferenceUuid $fixture.CloneUuid $false
Assert-IdentityCase ReferenceUuid $swapped $false
Assert-IdentityCase ReferenceMac $fixture.CloneMac $false
Assert-IdentityCase GuestMac $fixture.ReferenceMac $false
Assert-IdentityCase GuestMac '08:00-27-AA-BB-12' $false
Assert-IdentityCase ReferenceMac '1234567890ab' $false
foreach ($key in $fixture.Keys) {
    Assert-IdentityCase $key '' $false
    Assert-IdentityCase $key 'bad' $false
    if ($key -like '*Uuid') {
        Assert-IdentityCase $key '00000000-0000-0000-0000-000000000000' $false
        Assert-IdentityCase $key 'ffffffff-ffff-ffff-ffff-ffffffffffff' $false
    }
}
'PASS Offline clone UUID and MAC checks'
