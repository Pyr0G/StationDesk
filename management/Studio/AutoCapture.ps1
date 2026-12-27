# Automatic game telemetry for an enrolled PC. The user can read the samples,
# but only administrators can configure the task or the Program Files data.
function Test-AutoSeat4 {
    $pc=[Environment]::MachineName
    if ($pc -cnotmatch '^PC-(?:0[1-9]|1[0-5])\z'){return $false}
    $dir='C:\Program Files\Station Maintenance'
    if (![IO.File]::Exists("$dir\ManagementState.json")) {return $false}
    $m=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes "$dir\ManagementState.json" 16384)).TrimStart([char]0xfeff)|ConvertFrom-Json
    $id=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes "$dir\StationIdentity.json" 16384)).TrimStart([char]0xfeff)|ConvertFrom-Json
    return ($m.Host -ceq $pc -and $id.Host -ceq $pc -and $m.Mac -and $m.Mac -eq $id.Mac -and
        $m.Address -and $m.Address -eq $id.Address -and $m.OperatorIP -and $m.OperatorIP -eq $id.OperatorIP -and
        $id.Fingerprint -cmatch '^SHA256:[A-Za-z0-9+/]{43}\z')
}
function Test-AutoPlayer4 {
    $pc=[Environment]::MachineName
    for ($i=0;$i -lt 3;$i++) {
        try {return ((Get-CimInstance Win32_ComputerSystem -Property UserName -OperationTimeoutSec 3 -ErrorAction Stop).UserName -ieq "$pc\User")}
        catch {if ($i -eq 2){throw};Start-Sleep -Milliseconds 300}
    }
}
function Test-AutoCapture4([string]$Root) {
    $path="$Root\Automatic\enabled"
    if (![IO.File]::Exists($path)){return $false}
    if ([Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $path 64)) -cne "StationDesk-$([Environment]::MachineName)"){
        throw 'Unexpected automatic sensor configuration.'
    }
    return $true
}
function Get-AutoState4([string]$Folder) {
    $row=Get-FrameRecord4 $Folder
    if (!$row){return 'Automatic / waiting'}
    if ($row.State -in 'Starting','Capturing'){
        $age=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-$row.At
        if ($age -lt -2 -or $age -gt 45){return 'Interrupted'}
        if ($row.State -eq 'Capturing'){return 'Automatic / active'}
        return 'Automatic / starting'
    }
    if ($row.State -eq 'Stopped'){return 'Automatic / paused'}
    return 'Failed'
}

function Get-AutoTaskSpec4 {
    $pc=[Environment]::MachineName
    if ($pc -cnotmatch '^PC-(?:0[1-9]|1[0-5])\z'){throw 'Check station name.'}
    $player=Get-LocalUser -Name User -ErrorAction Stop
    return @{
        Enabled=$player.Enabled
        Name="StationDesk-GameSensors-$pc"
        Description="StationDesk game telemetry for $pc at User sign-in"
        User="$pc\User"
        Sid=$player.SID.Value
        Engine="$([Environment]::SystemDirectory)\WindowsPowerShell\v1.0\powershell.exe"
        Arguments='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk\Studio\SensorCapture.ps1" -Automatic'
    }
}
function Get-AutoTask4($Spec) {
    # Never start, replace or remove a task just because its name matches.
    $all=@(Get-ScheduledTask -ErrorAction Stop | Where-Object {$_.TaskPath -ceq '\' -and $_.TaskName -eq $Spec.Name})
    if (!$all.Count){return}
    $t=$all[0]
    $action=@($t.Actions)[0]
    $trigger=@($t.Triggers)[0]
    if ($all.Count -ne 1 -or $t.Description -cne $Spec.Description -or
        $t.Principal.UserId -notin 'S-1-5-18','SYSTEM','NT AUTHORITY\SYSTEM' -or
        $t.Principal.LogonType -ne 'ServiceAccount' -or $t.Principal.RunLevel -ne 'Highest' -or
        @($t.Actions).Count -ne 1 -or $action.Execute -ine $Spec.Engine -or
        $action.Arguments -cne $Spec.Arguments -or $action.WorkingDirectory -or
        @($t.Triggers).Count -ne 1 -or $trigger.CimClass.CimClassName -ne 'MSFT_TaskLogonTrigger' -or
        $trigger.UserId -notin $Spec.User,$Spec.Sid -or !$trigger.Enabled -or $trigger.Repetition.Interval -or
        $trigger.StartBoundary -or $trigger.EndBoundary -or !$t.Settings.Enabled -or
        $t.Settings.MultipleInstances -ne 'IgnoreNew' -or !$t.Settings.AllowDemandStart -or
        $t.Settings.DisallowStartIfOnBatteries -or $t.Settings.StopIfGoingOnBatteries -or
        [xml.xmlconvert]::ToTimeSpan($t.Settings.ExecutionTimeLimit).TotalSeconds -ne 0){
        throw 'Unexpected game sensor task. Review Task Scheduler locally.'
    }
    return $t
}

function Assert-AutoIdle4([string]$Root) {
    $provider=Get-FrameProvider4
    $exe="$Root\Intel-$($provider.Version)\$($provider.Name)"
    foreach ($p in Get-CimInstance Win32_Process -Filter "Name='$($provider.Name)'" -OperationTimeoutSec 4 -ErrorAction Stop) {
        if ($p.ExecutablePath -ieq $exe -and $p.CommandLine -cmatch '\s--session_name StationDesk_([a-f0-9]{32})\s' -and
            $p.CommandLine.EndsWith((Get-FrameArguments4 $Matches[1] -Continuous))) {
            throw 'A managed PresentMon process is still running. Check Monitoring before retrying.'
        }
    }
}
function Test-AutoPause4([string]$Folder,[string]$Id) {
    if ([IO.File]::Exists("$Folder\pause") -and [Text.Encoding]::ASCII.GetString((Read-StudioGameBytes "$Folder\pause" 64)) -ceq $Id){
        [IO.File]::Delete("$Folder\pause")
        return $true
    }
    return $false
}
function Invoke-AutoControl4([string]$Root,[switch]$Stop) {
    $spec=Get-AutoTaskSpec4
    $t=Get-AutoTask4 $spec
    if (!$t){throw 'Repair the automatic sensor task with the Client installer.'}
    $folder="$Root\Automatic"
    if ($Stop) {
        if ($t.State -in 'Running','Queued') {
            # Ask this worker to wind down. Do not terminate an arbitrary ETW session.
            $row=Get-FrameRecord4 $folder
            if (!$row -or $row.State -notin 'Starting','Capturing'){throw 'Worker changing state. Refresh and retry.'}
            Write-StudioGameBytes "$folder\pause" ([Text.Encoding]::ASCII.GetBytes($row.Id)) -Replace:([IO.File]::Exists("$folder\pause"))
            for ($n=0;$n -lt 30;$n++){
                Start-Sleep -Milliseconds 400
                if ((Get-ScheduledTask -TaskName $spec.Name -TaskPath '\' -ErrorAction Stop).State -eq 'Ready'){break}
            }
            if ($n -eq 30){throw 'Capture stop pending. Check Monitoring.'}
            $final=Get-FrameRecord4 $folder
            if (!$final -or $final.Id -cne $row.Id -or $final.State -cne 'Stopped'){throw 'Capture stop was not confirmed. Check Monitoring.'}
        }
        Assert-AutoIdle4 $Root
        return 'Automatic frame capture paused until Start capture or the next User sign-in.'
    }
    if (!(Test-AutoSeat4) -or !(Test-AutoPlayer4)){throw 'Sign in as User on this enrolled PC first.'}
    $priorId=$null
    if ($t.State -eq 'Ready') {
        Assert-AutoIdle4 $Root
        $priorId=(Get-FrameRecord4 $folder).Id
        Start-ScheduledTask -InputObject $t -ErrorAction Stop
    }
    for ($i=0;$i -lt 32;$i++){
        Start-Sleep -Milliseconds 400
        if ((Get-AutoState4 $folder) -eq 'Automatic / active' -and (Get-FrameRecord4 $folder).Id -cne $priorId){return 'Automatic frame capture is active.'}
    }
    throw 'Check automatic capture in Monitoring.'
}

function Initialize-HwInfoFolder4 {
    # Keep manual logs in the same location used by the earlier Client.
    # Do not change permissions or follow an existing user-created directory.
    $acl=New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;0x1200a9;;;BU)')
    Assert-StudioGamePath 'C:\ProgramData' -Folder
    foreach ($path in 'C:\ProgramData\StationDesk','C:\ProgramData\StationDesk\Sensors'){
        $null=[IO.Directory]::CreateDirectory($path,$acl)
        Assert-StudioGamePath $path -Folder
        $current=Get-Acl -LiteralPath $path -ErrorAction Stop
        if ($current.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin 'S-1-5-18','S-1-5-32-544' -or
            $current.GetSecurityDescriptorSddlForm('Access') -cne $acl.GetSecurityDescriptorSddlForm('Access')){
            throw 'Check manual log folder ownership and access locally.'
        }
    }
}
function Enable-AutoCapture4 {
    $ErrorActionPreference='Stop'
    if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio' -or !(Test-AutoSeat4)){
        throw 'Use the installed Client on an enrolled station.'
    }
    $spec=Get-AutoTaskSpec4
    if (!$spec.Enabled){throw 'Check the local player account.'}
    $t=Get-AutoTask4 $spec
    $root=Get-StationData4 Sensors -Create
    $folder="$root\Automatic"
    $provider=Get-FrameProvider4
    $bundle="$PSScriptRoot\PresentMon"
    if ([IO.Directory]::Exists($bundle)){
        $exe=Confirm-FrameProvider4 $bundle
        Save-FrameProvider4 (Read-StudioGameBytes $exe 1MB) (Read-StudioGameBytes "$bundle\LICENSE.txt" 4096)
    }
    $null=Confirm-FrameProvider4 "$root\Intel-$($provider.Version)"
    $newMarker=!(Test-AutoCapture4 $root)
    if ($newMarker){
        $manual=Get-FrameRecord4 $root
        if ($manual -and $manual.State -in 'Starting','Capturing' -and
            (Get-ScheduledTask -TaskName "StationDesk-Frames-$($manual.Id)" -TaskPath '\' -ErrorAction SilentlyContinue).State -in 'Running','Queued'){
            throw 'Stop the previous timed frame capture first.'
        }
        $null=[IO.Directory]::CreateDirectory($folder)
        Assert-StudioGamePath $folder -Folder
    }
    if (!$t) {
        $action=New-ScheduledTaskAction -Execute $spec.Engine -Argument $spec.Arguments
        $trigger=New-ScheduledTaskTrigger -AtLogOn -User $spec.User
        $who=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
        $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([timespan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
        $null=Register-ScheduledTask -TaskName $spec.Name -TaskPath '\' -Description $spec.Description -Action $action -Trigger $trigger -Settings $settings -Principal $who
        if (!(Get-AutoTask4 $spec)){throw 'Check the game sensor task locally.'}
    }
    if ($newMarker){Write-StudioGameBytes "$folder\enabled" ([Text.Encoding]::ASCII.GetBytes("StationDesk-$([Environment]::MachineName)"))}
    if (Test-AutoPlayer4){return Invoke-AutoControl4 $root}
    return 'Automatic capture scheduled for User sign-in.'
}
function Remove-AutoCapture4 {
    $ErrorActionPreference='Stop'
    $root=Get-StationData4 Sensors
    $spec=Get-AutoTaskSpec4
    $t=Get-AutoTask4 $spec
    if ($t) {
        if ($t.State -in 'Running','Queued'){$null=Invoke-AutoControl4 $root -Stop}
        $t=Get-AutoTask4 $spec
        if ($t.State -ne 'Ready'){throw 'Check automatic capture before cleanup.'}
        Assert-AutoIdle4 $root
        Unregister-ScheduledTask -InputObject $t -Confirm:$false
    } elseif (Test-AutoCapture4 $root){
        Assert-AutoIdle4 $root
    }
    if (Test-AutoCapture4 $root){[IO.File]::Delete("$root\Automatic\enabled")}
}

function Invoke-AutoWorker4([string]$Root) {
    $ErrorActionPreference='Stop'
    $folder="$Root\Automatic"
    if (!(Test-AutoCapture4 $Root) -or !(Test-AutoSeat4)){return}
    $id=[guid]::NewGuid().ToString('N')
    $proc=$null
    $result='Failed'
    $stream=$null
    Set-FrameRecord4 $folder $id Starting
    try {
        # The logon event can precede WMI's console update.
        for($i=0;$i -lt 15;$i++){
            if (Test-AutoPause4 $folder $id){$result='Stopped';return}
            try {if(Test-AutoPlayer4){break}} catch {if ($i -eq 14){throw}}
            Start-Sleep -Seconds 1
        }
        if ($i -eq 15){$result='Stopped';return}
        Assert-AutoIdle4 $Root
        $spec=Get-FrameProvider4
        $exe=Confirm-FrameProvider4 "$Root\Intel-$($spec.Version)"
        if ([IO.DriveInfo]::new('C:\').AvailableFreeSpace -lt 1GB){throw 'Allow 1 GiB for automatic monitoring.'}
        $start=[Diagnostics.ProcessStartInfo]::new($exe,(Get-FrameArguments4 $id -Continuous))
        $start.WorkingDirectory=[IO.Path]::GetDirectoryName($exe)
        $start.UseShellExecute=$false
        $start.CreateNoWindow=$true
        $start.RedirectStandardOutput=$true
        $start.RedirectStandardError=$true
        $proc=[Diagnostics.Process]::Start($start)
        $err=$proc.StandardError.BaseStream.CopyToAsync([IO.Stream]::Null,8192)
        $stream=Start-FrameStream4 $proc.StandardOutput.BaseStream $folder
        if ($proc.WaitForExit(1400) -or $stream.IsCompleted -or $err.IsFaulted){throw 'PresentMon exited early.'}
        Set-FrameRecord4 $folder $id Capturing
        $heartbeat=[Diagnostics.Stopwatch]::StartNew()
        Update-RecordingCleanup4 $folder
        $cleanupClock=[Diagnostics.Stopwatch]::StartNew()
        while (!$proc.WaitForExit(750)){
            if ($stream.IsCompleted -or $err.IsFaulted){throw 'Frame stream ended early.'}
            if (Test-AutoPause4 $folder $id){
                $result='Stopped'
                break
            }
            if ($heartbeat.Elapsed.TotalSeconds -ge 15){
                if (!(Test-AutoCapture4 $Root) -or !(Test-AutoSeat4) -or !(Test-AutoPlayer4)){$result='Stopped';break}
                if ([IO.DriveInfo]::new('C:\').AvailableFreeSpace -lt 512MB){throw 'Low disk space.'}
                Set-FrameRecord4 $folder $id Capturing
                $heartbeat.Restart()
                if ($cleanupClock.Elapsed.TotalHours -ge 24) {
                    Update-RecordingCleanup4 $folder
                    $cleanupClock.Restart()
                }
            }
        }
        if ($result -ne 'Stopped'){throw 'Unexpected PresentMon exit.'}
    } finally {
        try {
            if ($proc -and !$proc.HasExited){
                try {Stop-FrameSession4 $exe $id}
                catch {if (!$proc.WaitForExit(500)){Stop-FrameSession4 $exe $id}}
                if (!$proc.WaitForExit(3000)){throw 'Check PresentMon exit.'}
            }
            if ($stream -and !$stream.Wait(3000)){throw 'Frame stream did not drain.'}
        } catch {$result='Failed';throw}
        finally {
            if ($proc){$proc.Dispose()}
            Set-FrameRecord4 $folder $id $result
        }
    }
}
