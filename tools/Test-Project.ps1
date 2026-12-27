#Requires -Version 5.1
# Check account previews and the station helpers with Windows OpenSSH Client.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
    throw 'Use 64-bit Windows PowerShell 5.1.'
}
$root = Split-Path -Parent $PSScriptRoot
$ps = Join-Path $PSHOME 'powershell.exe'
$scripts = @(& git -C $root -c core.quotepath=false ls-files --cached --others --exclude-standard -- '*.ps1' |
    Where-Object { Test-Path -LiteralPath (Join-Path $root $_) -PathType Leaf } |
    Sort-Object -Unique)
if ($LASTEXITCODE -ne 0 -or !$scripts.Count) { throw 'No PowerShell scripts in the worktree found.' }
foreach ($path in $scripts) {
    $tokens = $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile((Join-Path $root $path), [ref]$tokens, [ref]$errors)
    if ($errors) { throw "$path line $($errors[0].Extent.StartLineNumber) - $($errors[0].Message)" }
}
"PASS Parsed $($scripts.Count) PowerShell scripts in the worktree."

# Dot-source Preview only in a child so its in-memory XML never reaches disk.
Push-Location -LiteralPath $root
try {
    & $ps -NoProfile -NonInteractive -Command {
        $ErrorActionPreference = 'Stop'
        $account = '.\deployment\10-Accounts\10-Accounts.ps1'
        foreach ($number in 1..15) {
            $seat = 'PC-{0:00}' -f $number
            $doc = $null
            . $account -Preview -ComputerName $seat | Out-Null
            $logon = $doc.unattend.settings[1].component[1].AutoLogon
            if ($doc.unattend.settings[0].component[0].ComputerName -cne $seat -or
                $logon.Domain -cne $seat -or $logon.Username -cne 'User' -or
                $doc.SelectSingleNode("//*[local-name()='Password' or local-name()='AdministratorPassword']")) {
                throw "Incorrect account preview for $seat."
            }
        }
        foreach ($bad in 'PC-00','PC-16','PC-1','PC-01x','SERVER') {
            try { . $account -Preview -ComputerName $bad | Out-Null }
            catch [System.Management.Automation.ParameterBindingException] { continue }
            throw "Unexpectedly accepted seat $bad."
        }
        'PASS Account previews, seat boundaries and password-free XML.'
    }
    if ($LASTEXITCODE -ne 0) { throw 'Account preview tests failed.' }
} finally { Pop-Location }

# Some suites generate fixtures beside themselves. Copy only their sources into
# a unique scratch directory, preserving relative paths to the production code.
$tests = 'actions\Tests.ps1','enroll\Test-Mock.ps1','enroll\Test-FullMock.ps1','enroll\Test-Menu.ps1',
         'enroll\Test-SshStartup.ps1','enroll\Test-BootRetry.ps1','wizard\Test-Setup.ps1','field\Test-PE.ps1','field\Test-Station.ps1','field\Test-SshRetryTask.ps1',
         'field\Test-Operator.ps1','field\Test-Chrome.ps1','field\Test-Notifications.ps1',
         'field\Test-RemoteDesktop.ps1','field\Test-Diagnostics.ps1'
$files = @('Station\12-Actions.ps1','Station\12-Player.ps1','Station\12-Management.ps1','Station\12-Station.ps1',
           'Station\Set-StationSshStartup.ps1',
           'Field\PE.ps1','Field\Station.ps1','Field\Operator.ps1',
           'Studio\ChromePolicy.ps1','Field\Chrome.ps1','Field\Diagnostics.ps1','Field\Notifications.ps1','Field\RemoteDesktop.ps1',
           'Laptop\Kit\Setup-Event.ps1')
$files += $tests | ForEach-Object { "testing\$_" }
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$leaf = 'station-check-' + [guid]::NewGuid().ToString('N')
$work = Join-Path $temp $leaf
$null = New-Item -ItemType Directory -Path $work
try {
    foreach ($file in $files) {
        $dest = Join-Path $work $file
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dest))
        Copy-Item -LiteralPath (Join-Path $root "management\$file") -Destination $dest
    }
    foreach ($test in $tests) {
        "Running $test"
        & $ps -STA -NoProfile -NonInteractive -File (Join-Path $work "testing\$test")
        if ($LASTEXITCODE -ne 0) { throw "$test failed." }
    }
} finally {
    $dir = Get-Item -LiteralPath $work -Force
    if ($dir.FullName -ne [IO.Path]::Combine($temp,$leaf) -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected scratch path. Cleanup skipped.'
    }
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}
'PASS Account previews and offline station checks.'
