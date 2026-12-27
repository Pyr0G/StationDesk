#requires -Version 5.1
# Run on the VirtualBox host before taking a snapshot, or on a fresh full copy.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_-]+$')][string]$VM,
    [string]$Python='python.exe',
    [string]$SourceIds
)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){
    throw 'Use x64 Windows PowerShell 5.1 on the VirtualBox host.'
}
$vb=Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
function Get-OfflineDisk {
    $info=& $vb showvminfo $VM --machinereadable
    if($LASTEXITCODE -or $info -notcontains 'VMState="poweroff"' -or
       $info -notcontains 'cableconnected1="off"' -or $info -notcontains '"SATA-1-0"="emptydrive"'){
        throw 'Expected a powered-off test VM with disconnected cable and empty DVD drive.'
    }
    $line=@($info | Where-Object {$_ -match '^"SATA-0-0"="[A-Za-z]:\\\\.*\.vdi"$'})
    if($line.Count -ne 1){throw 'Expected one local VDI at SATA 0:0.'}
    $path=($line[0] -replace '^"SATA-0-0"="|"$','').Replace('\\','\')
    $file=Get-Item -LiteralPath $path -Force
    if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Unexpected disk file type.'
    }
    return $file.FullName
}
$disk=Get-OfflineDisk
$deployment=Split-Path -Parent $PSScriptRoot
$settings=@(& "$deployment\11-Restrictions\11-Restrictions.ps1" -Mode Preview -Tools Standard |
    Where-Object {$_ -isnot [string]})
if($settings.Count -ne 46){throw 'Review the Stage 11 Standard profile.'}
$extra=@()
if ($PSBoundParameters.ContainsKey('SourceIds')) {
    if (!$SourceIds -or $SourceIds -notmatch '^[A-Za-z]:\\.+\.ids\z' -or
        (Test-Path -LiteralPath $SourceIds)) {throw 'Use a new private local .ids file.'}
    $tempIds=Join-Path ([IO.Path]::GetTempPath()) ('source-'+[guid]::NewGuid().ToString('N')+'.ids')
    $extra=@('--source-ids',$tempIds)
}
$expected=[IO.Path]::GetTempFileName()
try {
    [IO.File]::WriteAllText($expected, ($settings | ConvertTo-Json -Compress))
    & $Python -B "$PSScriptRoot\verify_seal.py" $disk --policies $expected --manifest "$deployment\13-PreCapture\Reference.sha256" @extra
    $result=$LASTEXITCODE
    if($result -notin 0,2){throw 'Offline verification failed.'}
    if((Get-OfflineDisk) -ne $disk){throw 'VM configuration changed during verification.'}
    if ($extra.Count) {[IO.File]::Copy($tempIds,$SourceIds,$false)}
} finally {
    if ($extra.Count -and [IO.File]::Exists($tempIds)) {Remove-Item -LiteralPath $tempIds -Force}
    Remove-Item -LiteralPath $expected -Force
}
if($result -eq 2){exit 2}
