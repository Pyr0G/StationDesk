#requires -Version 5.1
# Build the small, read-only companion disc for the isolated WinPE guests.
[CmdletBinding(DefaultParameterSetName='Restore')]
param(
    [Parameter(Mandatory)][string]$Output,
    [Parameter(Mandatory)][string]$SourceIds,
    [Parameter(Mandatory,ParameterSetName='Capture')][switch]$CaptureOnly,
    [Parameter(Mandatory,ParameterSetName='Restore')][ValidatePattern('^[0-9a-fA-F]{64}\z')][string]$ExpectedSHA256
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\LabIdentity.ps1"
$source=Read-LabSource (Resolve-Path -LiteralPath $SourceIds).Path
$Output=[IO.Path]::GetFullPath($Output)
if($Output -notmatch '^[A-Za-z]:\\.+\.iso$' -or (Test-Path -LiteralPath $Output) -or
   !(Test-Path -LiteralPath (Split-Path -Parent $Output) -PathType Container)){
    throw 'Select an unused local ISO name in an existing directory.'
}
$oscdimg=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe'
$deployment=Split-Path -Parent $PSScriptRoot
$media=Join-Path ([IO.Path]::GetTempPath()) ('stage15-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $media
try {
    $files=@('LabIdentity.ps1','Capture-Windows.ps1','Capture.cmd')
    if (!$CaptureOnly) {
        if (!$ExpectedSHA256) {throw 'Restore requires a verified image digest.'}
        $files+=@('Apply-LabImage.ps1','Stage-LabAccounts.ps1','Apply.cmd','Stage.cmd','Test-LabBoot.ps1')
        Copy-Item -LiteralPath "$deployment\10-Accounts\10-Accounts.ps1" -Destination $media
        Copy-Item -LiteralPath "$deployment\13-PreCapture\Reference.sha256" -Destination $media
        Set-Content -LiteralPath "$media\Expected.sha256" -Value $ExpectedSHA256.ToUpperInvariant() -Encoding ASCII
    }
    Set-Content -LiteralPath "$media\Source.ids" -Value "$($source.Disk) $($source.Partition)" -Encoding ASCII
    foreach($name in $files){
        if($name.EndsWith('.cmd')){
            $text=[IO.File]::ReadAllText("$PSScriptRoot\$name") -replace '\r?\n', [Environment]::NewLine
            [IO.File]::WriteAllText("$media\$name",$text,[Text.Encoding]::ASCII)
        }else{Copy-Item -LiteralPath "$PSScriptRoot\$name" -Destination $media}
    }
    & $oscdimg -u2 -udfver102 -lSTAGE15TOOLS $media $Output
    if($LASTEXITCODE -or !(Test-Path -LiteralPath $Output)){throw 'Failed to build tools disc.'}
    Get-FileHash -LiteralPath $Output -Algorithm SHA256
} finally {
    $dir=Get-Item -LiteralPath $media -Force
    if($dir.FullName -ne $media -or $dir.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected temporary path.'}
    Remove-Item -LiteralPath $media -Recurse -Force
}
