#Requires -Version 5.1
# One local run against a pinned event release. No live station actions, installs or disk application.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Release,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$ReceiptSHA256,
    [string]$Previous,[ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$PreviousSHA256,
    [string]$DriverArchive,[ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$DriverSHA256,
    [string]$Output,[string]$Python,
    [ValidatePattern('^[0-9A-Fa-f]{40}\z')][string]$RequiredPublisher,
    [switch]$PreviewWindows
)
$ErrorActionPreference='Stop'
if (![Environment]::Is64BitProcess -or [Environment]::OSVersion.Platform -ne 'Win32NT'){throw 'Use 64-bit Windows.'}
if ([bool]$Previous -ne [bool]$PreviousSHA256 -or [bool]$DriverArchive -ne [bool]$DriverSHA256){
    throw 'Supply the previous release or driver package together with its independent SHA-256.'
}
$root=(Resolve-Path -LiteralPath "$PSScriptRoot\..").Path
$studio="$root\management\Studio"
$stage="$root\deployment\18-Rebuild"
$engine=[IO.Path]::Combine([Environment]::SystemDirectory,'WindowsPowerShell\v1.0\powershell.exe')
if (!$Python){$Python=if(Get-Command py.exe -CommandType Application -ErrorAction SilentlyContinue){'py.exe'}else{'python.exe'}}
$py=(Get-Command -CommandType Application $Python -ErrorAction Stop|Select-Object -First 1).Source
$release=(Resolve-Path -LiteralPath $Release).Path
if ($Previous){$Previous=(Resolve-Path -LiteralPath $Previous).Path}
if ($DriverArchive){$DriverArchive=(Resolve-Path -LiteralPath $DriverArchive).Path}
if ($Output){
    $Output=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
    . "$studio\Installation.ps1"
    Assert-AppFolder4 $Output
    if ((Test-Path -LiteralPath $Output) -or $Output.StartsWith("$Release\",[StringComparison]::OrdinalIgnoreCase) -or
        ($Previous -and $Output.StartsWith("$Previous\",[StringComparison]::OrdinalIgnoreCase))){
        throw 'Give a new log folder outside the application packages.'
    }
    $null=New-Item -ItemType Directory -Path $Output
}
$results=[Collections.Generic.List[object]]::new()
function Invoke-DeskTest4 {
    param([string]$Case,[string]$Path,[string[]]$Arguments=@(),[switch]$PythonTest)
    $start=[datetime]::UtcNow
    if ($PythonTest){
        $cmd=$py
        $parameters=@('-B','-m','unittest','-v','tools.test_build_event18','tools.test_stationdesk_review')
    }
    else{$cmd=$engine;$parameters=@('-NoLogo','-NoProfile','-NonInteractive','-ExecutionPolicy','RemoteSigned','-STA','-File',$Path)+$Arguments}
    if ($Output){$log=Join-Path $Output "$Case.log"}
    Write-Host "Running $Case"
    $ErrorActionPreference='Continue'
    $lines=@(& $cmd @parameters 2>&1 |ForEach-Object {
        if ($PythonTest -and $_ -is [Management.Automation.ErrorRecord] -and [string]$_ -ceq 'System.Management.Automation.RemoteException'){''}
        else {[string]$_}
    })
    $exit=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    if ($Output){[IO.File]::WriteAllLines($log,[string[]]$lines,[Text.UTF8Encoding]::new($false))}
    $elapsed=[math]::Round(([datetime]::UtcNow-$start).TotalSeconds,2)
    $ok=$exit -eq 0 -and $lines.Count -gt 0
    # unittest returns zero even if a missing prerequisite skipped tests.
    if ($PythonTest -and (!($lines -cmatch '^Ran [1-9][0-9]* tests? in ') -or !($lines -cmatch '^OK\s*$'))){$ok=$false}
    if (!$PythonTest -and $Case -notlike 'Release*' -and !($lines -cmatch '^PASS\b')){$ok=$false}
    $results.Add([pscustomobject]@{Test=$Case;PlainExitCode=$exit;Passed=$ok;Seconds=$elapsed
        LogSHA256=if($Output){(Get-FileHash -LiteralPath $log).Hash}else{''}})
    if (!$ok){$lines|Select-Object -Last 16|ForEach-Object {Write-Host $_};throw "Failed $Case. Review output before continuing."}
    Write-Host "PASS $Case  $elapsed s"
}
$pin=@('-Release',$Release,'-ReceiptSHA256',$ReceiptSHA256)
$publisher=if($RequiredPublisher){@('-RequiredPublisher',$RequiredPublisher)}else{@()}
$began=[datetime]::UtcNow
$complete=$false
Push-Location -LiteralPath $root
try {
    Invoke-DeskTest4 'StationBindings' "$PSScriptRoot\Test-StationBindings.ps1"
    Invoke-DeskTest4 'Release' "$PSScriptRoot\Test-StudioRelease.ps1" ($pin+@($publisher|Where-Object {$_}))
    Invoke-DeskTest4 'ReceiptRefusal' "$PSScriptRoot\Test-StudioReleaseRefusal.ps1" $pin
    if ($Previous){
        Invoke-DeskTest4 'ReleasePrevious' "$PSScriptRoot\Test-StudioRelease.ps1" @('-Release',$Previous,'-ReceiptSHA256',$PreviousSHA256)
        Invoke-DeskTest4 'Installation' "$studio\Test-Installation.ps1" @('-Release',$Release,'-Previous',$Previous)
    }else{Write-Warning 'Upgrade, repair and rollback require a previous release.'}
    foreach ($role in 'Server','Client'){
        Invoke-DeskTest4 "Pages$role" "$studio\Test-Studio.ps1" @('-Role',$role,'-AppRoot',"$Release\$role\Studio")
        if ($PreviewWindows){Invoke-DeskTest4 "Window$role" "$studio\Test-PreviewWindow.ps1" ($pin+@('-Role',$role))}
    }
    Invoke-DeskTest4 'Room' "$studio\Test-Room.ps1" @('-AppRoot',"$Release\Server\Studio")
    Invoke-DeskTest4 'RoomPools' "$studio\Test-RoomPools.ps1" @('-AppRoot',"$Release\Server\Studio")
    Invoke-DeskTest4 'RoomHistory' "$studio\Test-RoomHistory.ps1" @('-AppRoot',"$Release\Server\Studio")
    Invoke-DeskTest4 'PlayerPicture' "$studio\Test-PlayerPicture.ps1"
    foreach ($case in 'Operations','Controller','Sensors','SshRecovery','VanguardStatus','GpuTelemetry','HwInfoMemory','Games','FirstVideo','Local','Preferences','RiotSetup','Join','Transport','Maintenance','Flexible','Publishing','Servicing','Reports','Capture','FrameStream','AutoCapture','RecordingCleanup','ManagementPing','GameDesk','Withdrawal'){
        $params=@()
        if ($case -eq 'Capture' -and [IO.Directory]::Exists("$Release\Server\Studio\PresentMon")){$params=@('-Source',"$Release\Server\Studio\PresentMon")}
        Invoke-DeskTest4 $case "$studio\Test-$case.ps1" $params
    }
    if ($DriverArchive){
        Invoke-DeskTest4 'DriverPackage' "$studio\Test-DriverPackage.ps1" @('-Archive',$DriverArchive,'-Digest',$DriverSHA256)
    }else{Write-Warning 'No hardware-specific driver ZIP supplied. Only simulated driver tests ran.'}
    foreach ($case in 'Chrome18','CollectGames','GameContent','GameSession18','ImageGames18','Privacy18','SeatGames','StationDesk18'){
        $params=@()
        if ($case -eq 'StationDesk18'){$params=@('-Release',$Release,'-Python',$py)}
        Invoke-DeskTest4 $case "$stage\Test-$case.ps1" $params
    }
    Invoke-DeskTest4 'CloneIdentity' "$root\deployment\14-Generalization\Test-CloneIdentity.ps1"
    Invoke-DeskTest4 'LabIdentity' "$root\deployment\15-WinPE\Test-LabIdentity.ps1"
    Invoke-DeskTest4 'WinPE' -PythonTest
    Invoke-DeskTest4 'Field' "$PSScriptRoot\Test-Project.ps1"
    Invoke-DeskTest4 'ReleaseAfter' "$PSScriptRoot\Test-StudioRelease.ps1" ($pin+@($publisher|Where-Object {$_}))
    $complete=$true
    Write-Host "PASS $($results.Count) local checks. Record live and physical acceptance separately."
} finally {
    Pop-Location
    if ($Output){
        $run=[ordered]@{
            Scope='Local tests only'
            StartedUTC=$began.ToString('o');FinishedUTC=[datetime]::UtcNow.ToString('o')
            ReceiptSHA256=$ReceiptSHA256;PreviousSHA256=$PreviousSHA256;DriverSHA256=$DriverSHA256
            RequiredPublisher=$RequiredPublisher;PreviewWindows=[bool]$PreviewWindows;FieldTests=$true
            Completed=$complete;Results=$results.ToArray()
        }
        [IO.File]::WriteAllText("$Output\Results.json",($run|ConvertTo-Json -Depth 6),[Text.UTF8Encoding]::new($false))
    }
}
