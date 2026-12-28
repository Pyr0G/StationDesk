#Requires -Version 5.1
# Build disposable unsigned packages and exercise them without any event data.
[CmdletBinding()]
param([string]$Python = 'python.exe')
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
    throw 'Use x64 Windows PowerShell 5.1.'
}
$root = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$pythonExe = (Get-Command $Python -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$null = Get-Command node.exe -CommandType Application -ErrorAction Stop
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$work = Join-Path $temp ('stationdesk-checkout-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $work
Push-Location -LiteralPath $root
try {
    & $pythonExe -B .github\scripts\check_repository.py
    if ($LASTEXITCODE) { throw 'Source inventory failed.' }
    & .\deployment\Network\MenuTests.ps1
    & .\management\Studio\Test-NetworkRunner.ps1
    & .\management\Studio\Test-NetworkKit.ps1
    & .\management\Studio\Test-NetworkUsb.ps1
    & $pythonExe -B deployment\Network\test_media.py
    if ($LASTEXITCODE) { throw 'Synthetic network media tests failed.' }
    & $pythonExe -B deployment\Network\test_transport.py
    if ($LASTEXITCODE) { throw 'Loopback deployment tests failed.' }
    $apps = Join-Path $work 'Apps'
    $engine = Join-Path $PSHOME 'powershell.exe'
    $options = @('-NoLogo','-NoProfile','-NonInteractive','-STA','-ExecutionPolicy','RemoteSigned','-File')
    & $engine @options .\tools\Build-Studio.ps1 -Output $apps -PresetSource "$root\management\Presets\CS2" -PresetManifestHash E272DD052D129C10F2127E89FC7C0690C2AA2B40C218F4E076793C3EB9C91394
    if ($LASTEXITCODE) { throw 'StationDesk build failed.' }
    & $engine @options .\management\Studio\Test-NetworkDeployment.ps1 -AppRoot "$apps\Server\Studio"
    if ($LASTEXITCODE) { throw 'Embedded network deployment tests failed.' }
    # This digest binds the tests to this run. It does not approve an event release.
    $hash = (Get-FileHash -LiteralPath "$apps\Release.json" -Algorithm SHA256).Hash
    & $engine @options .\tools\Test-StationDesk.ps1 -Release $apps -ReceiptSHA256 $hash -Python $pythonExe
    if ($LASTEXITCODE) { throw 'Checkout tests failed.' }
} finally {
    Pop-Location
    $dir = Get-Item -LiteralPath $work -Force
    if ($dir.FullName -ne $work -or $dir.Name -notmatch '^stationdesk-checkout-[a-f0-9]{32}$' -or
        ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected test directory. Cleanup skipped.'
    }
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}
