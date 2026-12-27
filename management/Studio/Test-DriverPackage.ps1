#Requires -Version 5.1
# A read-only check on a real, operator-supplied signed package. No installer is run.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Archive,[Parameter(Mandatory)][string]$Digest)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Drivers.ps1"
$source=(Resolve-Path -LiteralPath $Archive).Path
$base=[IO.Path]::GetTempPath().TrimEnd('\')
$work=Join-Path $base ('DriverTests-'+[guid]::NewGuid().ToString('N'))
if(Test-Path -LiteralPath $work){throw 'Use a new fixture.'}
$null=[IO.Directory]::CreateDirectory($work)
function Reject-DriverTest4([scriptblock]$Body,[string]$Expected) {
    try {$null=&$Body}
    catch {if ($_.Exception.Message -like $Expected){return};throw}
    throw "Expected a package refusal for $Expected"
}
try {
    $meta=Read-DriverArchive4 $source $work $Digest
    if ([IO.Directory]::GetFileSystemEntries($work).Length -ne 0){throw 'Review left extracted files.'}
    "PASS Windows verified $($meta.Signer) / $($meta.Provider) $($meta.Version) and signed catalog members"
    $copy=Export-DriverRecovery4 $source $Digest $work
    if ((Get-FileHash -LiteralPath "$($copy.Path)\Device.zip").Hash -cne $Digest -or
        ![IO.File]::Exists("$($copy.Path)\Files\$($meta.Inf)") -or ![IO.File]::Exists("$($copy.Path)\READ-ME.txt")){
        throw 'Missing verified recovery files.'
    }
    Reject-DriverTest4 {Export-DriverRecovery4 $source ('0'*64) $work} '*independent*'
    'PASS independent driver ZIP recovery copy and verified loose files'
    $folder="$work\Inspection"
    $null=Expand-DriverArchive4 $source $folder $Digest
    $inf="$folder\$($meta.Inf)"
    [IO.File]::Delete("$folder\driver.json")
    $payload=@(Get-ChildItem -LiteralPath $folder -File -Filter '*.sys' -Recurse|Where-Object Length -gt 8192|Select-Object -First 1)
    if (!$payload.Count){throw 'Supply a test package with a SYS file.'}
    Reject-DriverTest4 {New-DriverArchive4 $inf $meta.Hardware 'Other provider' $meta.Build $meta.Source "$work\Wrong.zip"} '*provider*'
    $file=[IO.File]::Open($payload[0].FullName,'Open','ReadWrite','None')
    try {
        $at=[long]($file.Length/2)
        $file.Position=$at
        $old=$file.ReadByte()
        $file.Position=$at
        $file.WriteByte($old -bxor 1)
    } finally {$file.Dispose()}
    Reject-DriverTest4 {New-DriverArchive4 $inf $meta.Hardware $meta.Provider $meta.Build $meta.Source "$work\Test.zip"} '*catalog*'
    if ((Get-FileHash -LiteralPath $source).Hash -cne $Digest){throw 'Source changed.'}
    'PASS wrong provider and changed SYS refused before packaging, source preserved'
} finally {
    $target=(Resolve-Path -LiteralPath $work).Path
    if ($target -ine $work -or [IO.Path]::GetDirectoryName($target) -ine $base -or [IO.Path]::GetFileName($target) -cnotmatch '^DriverTests-[a-f0-9]{32}\z'){throw 'Unexpected test path.'}
    Remove-Item -LiteralPath $target -Force -Recurse
}
