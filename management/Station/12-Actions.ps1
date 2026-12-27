#Requires -Version 5.1
<#
 Stage 12. Fixed administration actions for standalone gaming stations.
 Setup uses Install, Verify and Remove locally. Other actions require -ExpectedHost
 and emit one ASCII-safe JSON document. No password, free-form command or URI is accepted.
#>
[CmdletBinding()]
param(
    [ValidateSet('Install','Verify','Remove','Status','Message','Launch','Join','Pause','Restart','Shutdown')]
    [string]$Action='Status',
    [string]$ExpectedHost='',
    [string]$MessageBase64='',
    [string]$ServerEndpoint=''
)
$ErrorActionPreference='Stop'
$WarningPreference='SilentlyContinue'
$ProgressPreference='SilentlyContinue'
$machine=[Environment]::MachineName
$taskTag='Station Maintenance 12 | interactive User | v1'
$playerPath=Join-Path $PSScriptRoot '12-Player.ps1'
$psExe=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

function Assert-ServerEndpoint([string]$Endpoint) {
    $parts=$Endpoint.Split(':')
    $ip=$null
    if($parts.Count -ne 2 -or $parts[0] -notmatch '\A[0-9.]+\z' -or
       ![Net.IPAddress]::TryParse($parts[0],[ref]$ip) -or $ip.AddressFamily -ne 'InterNetwork' -or
       $ip.ToString() -cne $parts[0] -or $parts[1] -notmatch '\A[1-9][0-9]{0,4}\z' -or
       [int]$parts[1] -gt 65535 -or $ip.GetAddressBytes()[0] -in 0,127 -or $ip.GetAddressBytes()[0] -ge 224){
        throw 'Use an IPv4 game server address and a port from 1 to 65535.'
    }
}

function Assert-StationIdentity([bool]$Remote) {
    if($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess){
        throw 'Use 64-bit Windows PowerShell 5.1.'
    }
    if($Remote -and (!$ExpectedHost -or $machine -ine $ExpectedHost)){throw 'Station hostname mismatch.'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=[Security.Principal.WindowsPrincipal]::new($identity)
    if(!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
        throw 'Local administrator rights are required.'
    }
    if($Remote -and ($identity.User.Value -notmatch '-500$' -or !$identity.Name.StartsWith($machine+'\',[StringComparison]::OrdinalIgnoreCase))){
        throw 'Use the enrolled local Administrator.'
    }
    $base=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Station Maintenance'
    if($PSScriptRoot -ine $base -or ((Get-Item -LiteralPath $base -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Run the protected copy in Program Files\Station Maintenance.'
    }
}

function Get-PlayerSid {
    $player=Get-LocalUser -Name 'User'
    if(!$player.Enabled -or $player.SID.Value -match '-(500|501|503|504)$' -or
       $player.SID.Value -in @((Get-LocalGroupMember -SID 'S-1-5-32-544').SID.Value)){
        throw 'Expected an enabled standard local User account.'
    }
    return $player.SID.Value
}

function Get-TaskArguments([string]$Kind,[string]$Endpoint) {
    $line='-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "'+$playerPath+'" -Action '+$Kind
    if($Kind -eq 'Join') {
        Assert-ServerEndpoint $Endpoint
        $line+=' -ServerEndpoint '+$Endpoint
    }
    return $line
}

function Get-SeatTasks {
    Get-ScheduledTask -TaskPath '\' | Where-Object { $_.TaskName -in 'Station12-Launch','Station12-Join','Station12-Pause' }
}

function Assert-TaskDefinition($Task,[string]$Kind,[string]$Sid,[string]$Endpoint) {
    $who=[string]$Task.Principal.UserId
    $argsWanted=Get-TaskArguments $Kind $Endpoint
    $actions=@($Task.Actions)
    if($Task.Description -cne $taskTag -or $Task.TaskName -ne "Station12-$Kind" -or $Task.TaskPath -ne '\' -or
       $who -notin @($Sid,($machine+'\User'),'User') -or [string]$Task.Principal.LogonType -ne 'Interactive' -or
       [string]$Task.Principal.RunLevel -ne 'Limited' -or $Task.Triggers -or !$Task.Settings.Enabled -or
       !$Task.Settings.AllowDemandStart -or $actions.Count -ne 1 -or $actions[0].Execute -ine $psExe -or
       $actions[0].Arguments -cne $argsWanted -or $actions[0].WorkingDirectory -ine $PSScriptRoot){
        throw "Unexpected or modified interactive task: Station12-$Kind."
    }
}

function Set-SeatTasks([string]$Mode) {
    $tasks=@(Get-SeatTasks)
    foreach($task in $tasks){
        if($task.Description -cne $taskTag){throw "Unrelated task has a conflicting name: $($task.TaskName)."}
    }
    if($Mode -eq 'Remove'){
        foreach($task in $tasks){
            if($task.State -in 'Running','Queued'){throw 'Wait for the active player task to finish and retry removal.'}
        }
        foreach($task in $tasks){
            Unregister-ScheduledTask -TaskPath '\' -TaskName $task.TaskName -Confirm:$false
        }
        if(@(Get-SeatTasks).Count){throw 'Player task removal was incomplete.'}
        return
    }

    $playerFile=Get-Item -LiteralPath $playerPath -Force
    if($playerFile.PSIsContainer -or ($playerFile.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Unexpected player helper path.'
    }
    $sid=Get-PlayerSid
    $kinds=@('Launch','Pause')
    if($ServerEndpoint){Assert-ServerEndpoint $ServerEndpoint; $kinds+='Join'}
    if(!$ServerEndpoint -and 'Station12-Join' -in $tasks.TaskName){throw 'Join task exists. Restore its endpoint or withdraw first.'}
    foreach($kind in $kinds){
        $existing=$tasks | Where-Object {$_.TaskName -eq "Station12-$kind"}
        if($existing){Assert-TaskDefinition $existing $kind $sid $ServerEndpoint}
        elseif($Mode -eq 'Verify'){throw "Missing interactive task: Station12-$kind."}
    }
    if($Mode -eq 'Verify'){return}

    $principal=New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Limited
    $settings=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
    $added=[Collections.Generic.List[string]]::new()
    try {
        foreach($kind in $kinds){
            $name="Station12-$kind"
            if($name -in $tasks.TaskName){continue}
            $invoke=New-ScheduledTaskAction -Execute $psExe -Argument (Get-TaskArguments $kind $ServerEndpoint) -WorkingDirectory $PSScriptRoot
            $null=Register-ScheduledTask -TaskName $name -TaskPath '\' -Description $taskTag -Action $invoke -Settings $settings -Principal $principal
            $added.Add($name)
        }
        Set-SeatTasks 'Verify'
    } catch {
        foreach($name in $added){
            Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false -ErrorAction SilentlyContinue
        }
        throw
    }
}

function Initialize-SessionApi {
    if('EventStation.ConsoleApi' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace EventStation {
    public static class ConsoleApi {
        [DllImport("kernel32.dll")]
        public static extern uint WTSGetActiveConsoleSessionId();
        [DllImport("kernel32.dll")]
        public static extern ulong GetTickCount64();
        [StructLayout(LayoutKind.Sequential)]
        struct MemoryStatus {
            public uint Length,Load;
            public ulong TotalPhysical,FreePhysical,TotalPageFile,FreePageFile,TotalVirtual,FreeVirtual,FreeExtended;
        }
        [DllImport("kernel32.dll")]
        static extern bool GlobalMemoryStatusEx(ref MemoryStatus memory);
        public static double? FreeRamGB() {
            MemoryStatus state = new MemoryStatus();
            state.Length=(uint)Marshal.SizeOf(typeof(MemoryStatus));
            if(!GlobalMemoryStatusEx(ref state)) return null;
            return Math.Round(state.FreePhysical / 1073741824d,1);
        }
        [DllImport("kernel32.dll")]
        static extern bool GetSystemTimes(out ulong idle,out ulong kernel,out ulong user);
        public static double? CpuLoad() {
            // Kernel time includes idle time. Use two short, locale-independent samples.
            ulong i1,k1,u1,i2,k2,u2;
            if(!GetSystemTimes(out i1,out k1,out u1)) return null;
            System.Threading.Thread.Sleep(180);
            if(!GetSystemTimes(out i2,out k2,out u2)) return null;
            if (i2<i1 || k2<k1 || u2<u1) return null;
            ulong total=(k2-k1)+(u2-u1);
            if(total==0 || i2-i1>total) return null;
            return Math.Round(100d*(total-(i2-i1))/total,1);
        }
        [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern bool WTSQuerySessionInformationW(IntPtr server,uint id,int info,out IntPtr value,out uint bytes);
        [DllImport("wtsapi32.dll")]
        static extern void WTSFreeMemory(IntPtr value);
        [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern bool WTSSendMessageW(IntPtr server,uint id,string title,uint titleBytes,
              string message,uint messageBytes,uint style,uint timeout,out uint response,bool wait);
        public static string Field(uint id,int info) {
            IntPtr value; uint count;
            if(!WTSQuerySessionInformationW(IntPtr.Zero,id,info,out value,out count))return "";
            try {
                if(value==IntPtr.Zero || count==0)return "";
                if(info==8)return (count>=4 && Marshal.ReadInt32(value)==0)?"Active":"Inactive";
                return Marshal.PtrToStringUni(value);
            } finally { WTSFreeMemory(value); }
        }
        public static bool Send(uint id,string message) {
            string title="Komunikat od organizatora";
            uint response;
            return WTSSendMessageW(IntPtr.Zero,id,title,(uint)(title.Length*2),message,
                    (uint)(message.Length*2),0x40,60,out response,false);
        }
    }
}
'@
}

function Get-ConsoleInfo {
    Initialize-SessionApi
    $id=[EventStation.ConsoleApi]::WTSGetActiveConsoleSessionId()
    $label='None'
    if($id -ne [UInt32]::MaxValue -and $id -gt 0 -and [EventStation.ConsoleApi]::Field($id,8) -eq 'Active'){
        $account=[EventStation.ConsoleApi]::Field($id,5)
        if($account -eq 'User' -and [EventStation.ConsoleApi]::Field($id,7) -eq $machine){$label='User'}
        elseif($account){$label='Other'}
    }
    return [pscustomobject]@{Id=$id;Label=$label}
}

function Get-ActiveApps {
    $names=@(Get-Process -Name 'cs2','VALORANT','VALORANT-Win64-Shipping','FortniteClient-Win64-Shipping','steam','EpicGamesLauncher','RiotClientServices' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName)
    $games=@(
        if('cs2' -in $names){'CS2'}
        if('VALORANT' -in $names -or 'VALORANT-Win64-Shipping' -in $names){'VALORANT'}
        if('FortniteClient-Win64-Shipping' -in $names){'Fortnite'}
    )
    $launchers=@(
        if('steam' -in $names){'Steam'}
        if('EpicGamesLauncher' -in $names){'Epic'}
        if('RiotClientServices' -in $names){'Riot'}
    )
    return [pscustomobject]@{Games=$games -join ', '; Launchers=$launchers -join ', '}
}

function Get-GpuReadings {
    $values=[pscustomobject]@{Gpu=$null;TempC=$null}
    $exe=Join-Path ([Environment]::SystemDirectory) 'nvidia-smi.exe'
    if(!(Test-Path -LiteralPath $exe -PathType Leaf)){return $values}
    $p=[Diagnostics.Process]::new()
    try {
        $p.StartInfo.FileName=$exe
        $p.StartInfo.Arguments='--id=0 --query-gpu=utilization.gpu,temperature.gpu --format=csv,noheader,nounits'
        $p.StartInfo.UseShellExecute=$false
        $p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true
        $p.StartInfo.RedirectStandardError=$true
        $null=$p.Start()
        $out=$p.StandardOutput.ReadToEndAsync()
        $null=$p.StandardError.ReadToEndAsync()
        if($p.WaitForExit(1500) -and $p.ExitCode -eq 0){
            $reading=$out.Result.Trim().Split(',')
            if($reading.Count -eq 2){
                if($reading[0].Trim() -match '^\d{1,3}$' -and [int]$reading[0] -le 100){$values.Gpu=[int]$reading[0]}
                if($reading[1].Trim() -match '^\d{1,3}$'){$values.TempC=[int]$reading[1]}
            }
        }
    } catch { } finally { $p.Dispose() }
    return $values
}

function Get-StationStatus {
    $console=Get-ConsoleInfo
    $apps=Get-ActiveApps
    $uptime=[long][Math]::Floor([EventStation.ConsoleApi]::GetTickCount64()/1000)
    $ram=[EventStation.ConsoleApi]::FreeRamGB()
    $cpu=[EventStation.ConsoleApi]::CpuLoad()
    $disk=$null
    try {
        $drive=[IO.DriveInfo]::new([IO.Path]::GetPathRoot([Environment]::SystemDirectory))
        $disk=[Math]::Round($drive.TotalFreeSpace/1GB,1)
    } catch {}
    $gpu=Get-GpuReadings
    return [ordered]@{
        Ok=$true;Detail='Status received.';Host=$machine;UptimeSec=$uptime;Session=$console.Label
        Games=$apps.Games;Launchers=$apps.Launchers;Cpu=$cpu;FreeRamGB=$ram;FreeDiskGB=$disk
        Gpu=$gpu.Gpu;TempC=$gpu.TempC
    }
}

function ConvertFrom-Notice([string]$Encoded) {
    if($Encoded.Length -gt 3000 -or $Encoded -notmatch '\A[A-Za-z0-9+/]+={0,2}\z'){throw 'Invalid message encoding.'}
    try {$message=[Text.UTF8Encoding]::new($false,$true).GetString([Convert]::FromBase64String($Encoded))}
    catch {throw 'Expected UTF-8 message in Base64.'}
    if(!$message.Trim() -or $message.Length -gt 500 -or $message -match '[\x00-\x09\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]'){
        throw 'Use 1 to 500 characters of plain text.'
    }
    return $message
}

function Start-PlayerAction([string]$Kind) {
    $sid=Get-PlayerSid
    $task=Get-SeatTasks | Where-Object {$_.TaskName -eq "Station12-$Kind"}
    if(!$task){throw 'Player action is not enrolled. Check the station and game server endpoint.'}
    $endpoint=''
    if($Kind -eq 'Join'){
        if($task.Actions[0].Arguments -notmatch ' -ServerEndpoint ([0-9.]+:[0-9]+)\z'){throw 'Join target missing.'}
        $endpoint=$Matches[1]
    }
    Assert-TaskDefinition $task $Kind $sid $endpoint
    if([string]$task.State -ne 'Ready'){throw 'The player task is busy or disabled.'}
    $before=Get-ScheduledTaskInfo -InputObject $task
    if((Get-ConsoleInfo).Label -ne 'User'){throw 'The local player session is not active.'}
    $null=Start-ScheduledTask -InputObject $task
    # A queue acknowledgement is not proof of game startup or server membership.
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($watch.ElapsedMilliseconds -lt 4200){
        Start-Sleep -Milliseconds 180
        $after=Get-ScheduledTaskInfo -InputObject $task
        if($after.LastRunTime -le $before.LastRunTime){continue}
        $state=(Get-ScheduledTask -TaskPath '\' -TaskName $task.TaskName).State
        if($state -eq 'Running' -and $Kind -eq 'Pause'){return 'Break requested. Local Esc or automatic close after 60 seconds.'}
        if($state -ne 'Ready'){continue}
        switch([long]$after.LastTaskResult){
            0 {if($Kind -eq 'Pause'){return 'Break closed.'}; return 'Steam request sent. Verify the game at the seat.'}
            21 {throw 'Expected the active local standard User session.'}
            22 {throw 'Ask the player to open Steam and sign in first.'}
            23 {return 'CS2 is already running.'}
            24 {throw 'The configured server target is invalid.'}
            25 {throw 'Player helper failed. Check Steam and the station task.'}
            default {throw "Task result $($after.LastTaskResult). Check locally."}
        }
    }
    throw 'Task submitted but completion is unknown. Check the seat before retrying.'
}

function Invoke-StationAction {
    Assert-StationIdentity $true
    if($ServerEndpoint -or ($Action -ne 'Message' -and $MessageBase64)){throw 'Unexpected action parameter.'}
    if($Action -eq 'Status'){return Get-StationStatus}
    if($Action -eq 'Message'){
        $notice=ConvertFrom-Notice $MessageBase64
        $session=Get-ConsoleInfo
        if($session.Label -ne 'User'){throw 'No active local player session.'}
        if(![EventStation.ConsoleApi]::Send($session.Id,$notice)){throw 'Windows could not submit the message.'}
        $detail='Submitted to the player session. Receipt not confirmed.'
    } elseif ($Action -in 'Launch','Join','Pause'){
        $detail=Start-PlayerAction $Action
    } elseif ($Action -in 'Restart','Shutdown'){
        if((Get-ActiveApps).Games){throw 'A known game is running. Close it before a power action.'}
        $flag=if($Action -eq 'Restart'){'/r'}else{'/s'}
        # A non-zero Windows shutdown timeout implies forced closure. Never use /f.
        $null=& (Join-Path ([Environment]::SystemDirectory) 'shutdown.exe') $flag /t 0 /d p:4:1
        if($LASTEXITCODE -ne 0){throw 'Windows refused the power request.'}
        $detail='Power request submitted. Check the final state.'
    } else {throw 'Unsupported operation.'}
    return [ordered]@{Ok=$true;Host=$machine;Detail=$detail}
}

function ConvertTo-StationJson($Result) {
    $json=ConvertTo-Json -InputObject $Result -Compress -Depth 3
    return [regex]::Replace($json,'[^\x20-\x7e]',[Text.RegularExpressions.MatchEvaluator]{
        param($item)
        '\u{0:x4}' -f [int][char]$item.Value
    })
}

if($Action -in 'Install','Verify','Remove'){
    Assert-StationIdentity $false
    if($ExpectedHost -or $MessageBase64){throw 'Unexpected installation parameter.'}
    Set-SeatTasks $Action
    return
}
try {$reply=Invoke-StationAction}
catch {
    $detail=if($_.Exception -is [Management.Automation.RuntimeException]){$_.Exception.Message}else{'Station operation failed. Review locally.'}
    $reply=[ordered]@{Ok=$false;Host=$machine;Detail=$detail}
}
ConvertTo-StationJson $reply
