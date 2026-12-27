#Requires -Version 5.1
# Exercise one preview entry point only. This smoke check never passes a command to a live dashboard.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}\z')][string]$ReceiptSHA256,
    [Parameter(Mandatory)][ValidateSet('Server','Client')][string]$Role,
    [ValidateSet('Preview','Main')][string]$Entry='Preview',
    [ValidatePattern('^[a-fA-F0-9]{40}\z')][string]$RequiredPublisher)
$ErrorActionPreference='Stop'
if (![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){
    throw 'Run this window test from a signed-in Windows desktop. Use the launcher --verify check in a service session.'
}
$params=@{Release=$Release;ReceiptSHA256=$ReceiptSHA256}
if ($RequiredPublisher){$params.RequiredPublisher=$RequiredPublisher}
$verified=@(& "$PSScriptRoot\Test-StudioRelease.ps1" @params)
$manifest=@($verified|Where-Object Role -eq $Role)
if ($verified.Count -ne 2 -or $manifest.Count -ne 1 -or $manifest[0].Manifest -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid receipt.'}
$folder=(Resolve-Path -LiteralPath "$Release\$Role").Path
$file=if ($Entry -eq 'Preview'){'Preview.exe'}else{"StationDesk.$Role.exe"}
$expected=if ($Role -eq 'Server'){'Management server'}else{'Station client'}
$title="StationDesk   /   $expected   /   4.1   /   "+$manifest[0].Manifest.Substring(0,12)
$start=@{FilePath="$folder\$file";WorkingDirectory=$folder;PassThru=$true;WindowStyle='Hidden'}
if ($Entry -eq 'Main'){$start.ArgumentList='--preview'}
$parent=Start-Process @start
$child=$null;$launch=[datetime]::UtcNow
try {
    do {
        if ($parent.HasExited){throw "Preview exited early. Exit code $($parent.ExitCode)."}
        Start-Sleep -Milliseconds 250
        if (!$child){
            $rows=@(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($parent.Id) AND Name='powershell.exe'")
            if ($rows.Count -gt 1){throw 'Ambiguous preview process.'}
            if ($rows.Count -eq 1){
                $row=$rows[0]
                if ($row.ExecutablePath -ine "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -or
                    !$row.CommandLine.EndsWith(('-File "'+"$folder\Studio\App.ps1"+'" -Role '+$Role+' -Preview'),[StringComparison]::OrdinalIgnoreCase)){
                    throw 'Unexpected child process or live mode.'
                }
                $child=Get-Process -Id $row.ProcessId
                $null=$child.Handle
            }
        }
        if ($child){
            if ($child.HasExited){throw "The preview window process exited with code $($child.ExitCode)."}
            $child.Refresh()
            if ($child.MainWindowHandle -and $child.MainWindowTitle -ceq $title -and $child.Responding){break}
        }
        if (([datetime]::UtcNow-$launch).TotalSeconds -gt 35){throw 'Expected isolated preview did not open.'}
    } while ($true)
    $elapsed=[int]([datetime]::UtcNow-$launch).TotalMilliseconds
} finally {
    if ($child -and !$child.HasExited){
        $child.Refresh()
        if ($child.MainWindowTitle -ceq $title){$null=$child.CloseMainWindow()}
    }
}
if (!$parent.WaitForExit(15000) -or $parent.ExitCode -ne 0){throw 'Isolated preview did not exit cleanly.'}
[pscustomobject][ordered]@{
    Role=$Role;Launcher=$file;LauncherSHA256=(Get-FileHash -LiteralPath "$folder\$file").Hash
    Manifest=$manifest[0].Manifest;Receipt=$ReceiptSHA256;LaunchUTC=$launch.ToString('o')
    ElapsedMs=$elapsed;Responsive=$true;ExitCode=$parent.ExitCode;Scope='Preview launch and clean exit only'
}
