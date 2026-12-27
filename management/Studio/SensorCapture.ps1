#Requires -Version 5.1
# Shared provider validation, managed logon capture and legacy timed captures.
[CmdletBinding()]
param([string]$CaptureId,[switch]$Automatic)
. "$PSScriptRoot\AutoCapture.ps1"
function Get-FrameProvider4 {
    return @{Name='PresentMon-2.6.1-x64.exe';Version='2.6.1'
        Hash='809C339627136CB618B1C702A330045614D90BED42A9A4C74F0D817D8142845A'
        License='4C949341B1893C8C6AD82F7FB4EEDF622CD1FD9C22A9AF8F19B2DAC19D1947B6'}
}
function Confirm-FrameProvider4([string]$Folder) {
    $spec=Get-FrameProvider4
    $exe="$Folder\$($spec.Name)"
    if (!(Test-StudioSensorPath $exe -BuildInput) -or !(Test-StudioSensorPath "$Folder\LICENSE.txt" -BuildInput) -or
        [IO.FileInfo]::new($exe).Length -ne 980320 -or [IO.FileInfo]::new("$Folder\LICENSE.txt").Length -gt 4096 -or
        (Get-FileHash -LiteralPath $exe).Hash -cne $spec.Hash -or (Get-FileHash -LiteralPath "$Folder\LICENSE.txt").Hash -cne $spec.License){
        throw 'Use the verified Intel PresentMon 2.6.1 x64 console release with its original LICENSE.txt.'
    }
    $signature=Get-AuthenticodeSignature -LiteralPath $exe
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.GetNameInfo('SimpleName',$false) -cne 'Intel Corporation'){
        throw 'Cannot validate the Intel signature. Check the original release and Windows trust.'
    }
    return $exe
}
function New-SensorTransfer4([string]$Folder) {
    $exe=Confirm-FrameProvider4 $Folder
    $doc=[ordered]@{Binary=[Convert]::ToBase64String((Read-StudioGameBytes $exe 1MB))
                   License=[Convert]::ToBase64String((Read-StudioGameBytes "$Folder\LICENSE.txt" 4096))}
    $bytes=[Text.Encoding]::ASCII.GetBytes(($doc|ConvertTo-Json -Compress))
    return @{Bytes=$bytes;Hash=Get-StudioGameHash $bytes;Tag='sensor'}
}
function Install-SensorPackage4([string]$File,[string]$Hash) {
    $raw=Read-StudioGameBytes $File 2MB
    if ((Get-StudioGameHash $raw) -cne $Hash){throw 'Sensor transfer changed.'}
    $item=[Text.Encoding]::ASCII.GetString($raw)|ConvertFrom-Json
    $bin=[Convert]::FromBase64String($item.Binary)
    $license=[Convert]::FromBase64String($item.License)
    $spec=Get-FrameProvider4
    if ((Get-StudioGameHash $bin) -cne $spec.Hash -or (Get-StudioGameHash $license) -cne $spec.License){throw 'Unapproved provider or license.'}
    Save-FrameProvider4 $bin $license
    return "Verified Intel PresentMon $($spec.Version)."
}
function Save-FrameProvider4([byte[]]$Bin,[byte[]]$License) {
    $spec=Get-FrameProvider4
    $root=Get-StationData4 Sensors -Create
    $folder="$root\Intel-$($spec.Version)"
    if (![IO.Directory]::Exists($folder)){
        $stage="$root\incoming-$([guid]::NewGuid().ToString('N'))"
        $null=New-Item -ItemType Directory -Path $stage
        try {
            Write-StudioGameBytes "$stage\$($spec.Name)" $bin
            Write-StudioGameBytes "$stage\LICENSE.txt" $license
            $null=Confirm-FrameProvider4 $stage
            [IO.Directory]::Move($stage,$folder)
        } finally {
            if ([IO.Directory]::Exists($stage)){
                Assert-StudioGamePath $stage -Folder
                foreach($name in $spec.Name,'LICENSE.txt'){if ([IO.File]::Exists("$stage\$name")){[IO.File]::Delete("$stage\$name")}}
                [IO.Directory]::Delete($stage,$false)
            }
        }
    }
    $null=Confirm-FrameProvider4 $folder
}
function Get-FrameRecord4([string]$Root) {
    $file="$Root\capture.json"
    if (![IO.File]::Exists($file)){return}
    $row=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $file 1024))|ConvertFrom-Json
    if ($row.Id -cnotmatch '^[0-9a-f]{32}\z' -or $row.State -cnotin 'Starting','Capturing','Finished','Stopped','Failed' -or
        $row.At -notmatch '^[1-9][0-9]{9}\z'){throw 'Invalid capture record. Check this station locally.'}
    return $row
}
function Set-FrameRecord4([string]$Root,[string]$Id,[string]$State) {
    $record=@{Id=$Id;State=$State;At=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()}
    $file="$Root\capture.json"
    $bytes=[Text.Encoding]::ASCII.GetBytes(($record|ConvertTo-Json -Compress))
    # A status poll can briefly hold the record while the worker publishes a heartbeat.
    for ($attempt=0;;$attempt++){
        try {Write-StudioGameBytes $file $bytes -Replace:([IO.File]::Exists($file));break}
        catch [IO.IOException]{if ($attempt -ge 4){throw};Start-Sleep -Milliseconds 50}
    }
}
function Get-FrameState4 {
    $root=Get-StationData4 Sensors
    $spec=Get-FrameProvider4
    $folder="$root\Intel-$($spec.Version)"
    if (![IO.Directory]::Exists($folder)){return 'Not cached'}
    if (!(Test-StudioSensorPath "$folder\$($spec.Name)") -or (Get-FileHash -LiteralPath "$folder\$($spec.Name)").Hash -cne $spec.Hash){return 'Provider changed'}
    if (Test-AutoCapture4 $root){return Get-AutoState4 "$root\Automatic"}
    $record=Get-FrameRecord4 $root
    if (!$record){return 'Ready'}
    if ($record.State -in 'Starting','Capturing'){
        $age=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-$record.At
        if ($age -lt 0 -or $age -gt 630){return 'Interrupted'}
        if ($record.State -eq 'Capturing'){return "Capturing   /   $([math]::Max(0,600-$age)) s left"}
    }
    return $record.State
}
function Get-FrameArguments4([string]$Id,[switch]$Stop,[switch]$Continuous) {
    if ($Id -cnotmatch '^[0-9a-f]{32}\z'){throw 'Invalid capture ID.'}
    $mode="--session_name StationDesk_$Id"
    if ($Stop){return "$mode --terminate_existing_session"}
    $names='--process_name cs2.exe --process_name VALORANT-Win64-Shipping.exe --process_name FortniteClient-Win64-Shipping.exe'
    $options="$mode $names --qpc_time --output_stdout --no_console_stats"
    if ($Continuous){return $options}
    return "$options --timed 600 --terminate_after_timed"
}
function Stop-FrameSession4([string]$Exe,[string]$Id) {
    $stop=Start-Process -FilePath $Exe -ArgumentList (Get-FrameArguments4 $Id -Stop) -WindowStyle Hidden -PassThru -WorkingDirectory ([IO.Path]::GetDirectoryName($Exe))
    try {if (!$stop.WaitForExit(6000) -or $stop.ExitCode -ne 0){throw 'Check the managed capture locally. Stop was not confirmed.'}}
    finally {$stop.Dispose()}
}
function Write-FrameCapture4([string]$Exe,[string]$Id,[string]$Root) {
    # PresentMon 2.6.1 locks --output_file until exit. Own the CSV so the
    # station can read completed rows while the same ETW session is running.
    $start=[Diagnostics.ProcessStartInfo]::new($Exe,(Get-FrameArguments4 $Id))
    $start.WorkingDirectory=[IO.Path]::GetDirectoryName($Exe)
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $start.RedirectStandardOutput=$true
    $start.RedirectStandardError=$true
    $path="$Root\PresentMon.csv"
    Assert-StudioGamePath $path -MissingOK
    $file=[IO.FileStream]::new($path,'CreateNew','Write','Read',1,$true)
    $proc=$null
    try {
        $proc=[Diagnostics.Process]::Start($start)
        # Drain both pipes concurrently. Copy bytes without PowerShell's
        # text conversion, extra buffering, or per-frame script callbacks.
        $csv=$proc.StandardOutput.BaseStream.CopyToAsync($file,16384)
        $err=$proc.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null,8192)
        if ($proc.WaitForExit(1400) -or $csv.IsFaulted -or $err.IsFaulted){throw 'PresentMon exited early.'}
        Set-FrameRecord4 $Root $Id Capturing
        $timer=[Diagnostics.Stopwatch]::StartNew()
        while (!$proc.WaitForExit(500)){
            if ($csv.IsFaulted -or $err.IsFaulted){throw 'Capture stream failed.'}
            if ($timer.ElapsedMilliseconds -ge 615000){throw 'Capture timeout.'}
        }
        if (![Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($csv,$err),3000) -or $proc.ExitCode -ne 0){
            throw 'Capture did not finish cleanly.'
        }
        $file.Flush()
    } finally {
        try {
            if ($proc -and !$proc.HasExited){Stop-FrameSession4 $Exe $Id}
        } finally {
            if ($proc){$proc.Dispose()}
            $file.Dispose()
        }
    }
}
function Invoke-FrameCapture4([switch]$Stop) {
    $gate=[Threading.Mutex]::new($false,'Global\StationDesk-FrameCapture')
    $held=$false
    try {
        try {$held=$gate.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if (!$held){throw 'Another capture request is being reviewed.'}
        $spec=Get-FrameProvider4
        $root=Get-StationData4 Sensors
        if (Test-AutoCapture4 $root){return Invoke-AutoControl4 $root -Stop:$Stop}
        $exe=Confirm-FrameProvider4 "$root\Intel-$($spec.Version)"
        $prior=Get-FrameRecord4 $root
        if ($prior -and $prior.State -in 'Capturing','Starting'){
            $oldName="StationDesk-Frames-$($prior.Id)"
            $old=Get-ScheduledTask -TaskName $oldName -ErrorAction SilentlyContinue
            if ($old -and $old.State -in 'Running','Queued'){
                if (!$Stop){throw 'A capture is already running.'}
                if ($prior.State -ne 'Capturing'){throw 'Capture is still starting. Refresh and retry.'}
                Stop-FrameSession4 $exe $prior.Id
                for ($i=0;$i -lt 20;$i++){
                    Start-Sleep -Milliseconds 250
                    $record=Get-FrameRecord4 $root
                    if ($record.Id -ceq $prior.Id -and $record.State -in 'Finished','Failed','Stopped'){
                        Set-FrameRecord4 $root $prior.Id Stopped
                        return 'Stopped the StationDesk frame session.'
                    }
                }
                throw 'Stop sent. Refresh to confirm the final capture state.'
            }
            if ($old){Unregister-ScheduledTask -InputObject $old -Confirm:$false}
            Set-FrameRecord4 $root $prior.Id Failed
        }
        if ($Stop){
            if ($prior -and $prior.State -in 'Starting','Capturing','Failed'){Set-FrameRecord4 $root $prior.Id Stopped}
            return 'No active StationDesk frame capture.'
        }
        if ([IO.DriveInfo]::new('C:\').AvailableFreeSpace -lt 3GB){throw 'Allow 3 GiB of free space before capture.'}
        if ([IO.File]::Exists("$root\PresentMon.csv")){
            if (!$prior){throw 'Archive the existing unmanaged capture first.'}
            Assert-StudioGamePath "$root\PresentMon.csv"
            [IO.File]::Delete("$root\PresentMon.csv")
        }
        $id=[guid]::NewGuid().ToString('N')
        $name="StationDesk-Frames-$id"
        $path='C:\Program Files\StationDesk\Studio\SensorCapture.ps1'
        if ($PSScriptRoot -ine [IO.Path]::GetDirectoryName($path) -or !(Test-StudioSensorPath $path)){throw 'Use the installed client.'}
        $engine=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $a=New-ScheduledTaskAction -Execute $engine -Argument ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$path+'" -CaptureId '+$id)
        $who=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 12) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Set-FrameRecord4 $root $id Starting
        $task=Register-ScheduledTask -TaskName $name -Action $a -Principal $who -Settings $settings
        try {$null=Start-ScheduledTask -InputObject $task}
        catch {Unregister-ScheduledTask -InputObject $task -Confirm:$false;Set-FrameRecord4 $root $id Failed;throw}
        for($i=0;$i -lt 80;$i++) {
            Start-Sleep -Milliseconds 300
            $status=Get-FrameRecord4 $root
            if ($status.Id -cne $id){throw 'Frame capture changed during startup.'}
            if ($status.State -eq 'Capturing'){return 'Ten-minute frame capture started. Start one game locally to measure it.'}
            if ($status.State -eq 'Failed'){throw 'Capture failed. Check the Intel console, ETW access and station policy.'}
        }
        throw 'Capture start pending. Refresh status before retrying.'
    } finally {if($held){$gate.ReleaseMutex()};$gate.Dispose()}
}
if ($MyInvocation.InvocationName -eq '.'){return}
$ErrorActionPreference='Stop'
if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio' -or (!$Automatic -and $CaptureId -cnotmatch '^[a-f0-9]{32}\z') -or
    [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-18'){exit 11}
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\SeatMap.ps1"
function Test-StudioSensorPath([string]$Path,[switch]$BuildInput) {
    Assert-StudioGamePath $Path
    return $true
}
$root=Get-StationData4 Sensors
if ($Automatic){
    . "$PSScriptRoot\FrameStream.ps1"
    . "$PSScriptRoot\RecordingCleanup.ps1"
    Invoke-AutoWorker4 $root
    return
}
$record=Get-FrameRecord4 $root
if ($record.Id -cne $CaptureId -or $record.State -cne 'Starting' -or [math]::Abs([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-$record.At) -gt 60){exit 12}
try {
    $spec=Get-FrameProvider4
    $exe=Confirm-FrameProvider4 "$root\Intel-$($spec.Version)"
    if (Get-Process -Name cs2,VALORANT,VALORANT-Win64-Shipping,FortniteClient-Win64-Shipping -ErrorAction SilentlyContinue){throw 'Start capture before play.'}
    Write-FrameCapture4 $exe $CaptureId $root
    Set-FrameRecord4 $root $CaptureId Finished
} catch {Set-FrameRecord4 $root $CaptureId Failed;exit 13}
finally {
    Unregister-ScheduledTask -TaskName "StationDesk-Frames-$CaptureId" -Confirm:$false -ErrorAction SilentlyContinue
}
