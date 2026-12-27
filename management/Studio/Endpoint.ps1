#Requires -Version 5.1
param([string]$Action,[string]$ExpectedHost,[string]$MessageBase64='',[string]$MapStamp='',[string]$PresetStamp='',[string]$Transfer='',[string]$JobId='',[string]$ExpiresUnix='')
$ErrorActionPreference='Stop'
$WarningPreference='SilentlyContinue'
$ProgressPreference='SilentlyContinue'

function Get-StudioJoinTarget([string]$Encoded,[string]$StationAddress) {
    if (!$Encoded -or $Encoded.Length -gt 28 -or $Encoded -cnotmatch '^[a-zA-Z0-9+/]+={0,2}\z') {throw 'Invalid CS2 destination.'}
    $target=[Text.Encoding]::ASCII.GetString([Convert]::FromBase64String($Encoded))
    $address=$null
    if ($target -cnotmatch '^((?:10\.|192\.168\.|172\.(?:1[6-9]|2[0-9]|3[01])\.)[0-9.]+):([1-9][0-9]{0,4})\z' -or
        [int]$Matches[2] -gt 65535 -or ![Net.IPAddress]::TryParse($Matches[1],[ref]$address) -or
        $address.ToString() -cne $Matches[1] -or $Matches[1] -ceq $StationAddress -or $Matches[1] -match '\.(0|255)\z') {
        throw 'Use the private CS2 server IPv4 and port from this event.'
    }
    return $target
}

function Invoke-PlayerSession4([string]$Kind,[string]$Target='',[string]$Stamp='') {
    $u=Get-LocalUser -Name User
    $admins=@(Get-LocalGroupMember -SID 'S-1-5-32-544' | ForEach-Object {$_.SID.Value})
    if (!$u.Enabled -or $u.SID.Value -match '-(500|501|503|504)$' -or $u.SID.Value -in $admins -or
        (Get-CimInstance Win32_ComputerSystem).UserName -ine "$env:COMPUTERNAME\User") {throw 'A local standard User session is required.'}
    if ($Kind -cnotin 'Steam','Downloads','LaunchEvent','JoinEvent','ApplyVideo','RestoreVideo','PrepareUpdates','Wallpaper','VendorTool' -or
        !(Test-StudioSensorPath "$PSScriptRoot\PlayerSession.ps1")){throw 'Check the installed player helper.'}
    $tail='"C:\Program Files\StationDesk\Studio\PlayerSession.ps1" -Mode '+$Kind
    if ($Target){
        if ($Target -cnotmatch '^(?:[0-9.]+:[0-9]{1,5}|[A-F0-9]{64}|AMD|NVIDIA|Intel)\z'){throw 'Invalid player action.'}
        $tail+=' -Target '+$Target
    }
    if ($Stamp){
        if ($Stamp -cnotmatch '^(?:[1-9][0-9]{9}\.[0-9A-F]{64}|\.)\z'){throw 'Invalid account version.'}
        $tail+=' -Stamp '+$Stamp
    }
    $name='StationDesk-Interactive-'+[guid]::NewGuid().ToString('N')
    $a=New-ScheduledTaskAction -Execute 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File '+$tail)
    $who=New-ScheduledTaskPrincipal -UserId $u.SID.Value -LogonType Interactive -RunLevel Limited
    $joining=$Kind -eq 'JoinEvent'
    $limit=if ($joining){120}else{60}
    $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Seconds $limit) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $task=Register-ScheduledTask -TaskName $name -Action $a -Principal $who -Settings $settings
    $finished=$false
    try {
        $started=(Get-Date).AddSeconds(-2)
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $null=Start-ScheduledTask -InputObject $task
        for($i=0;($joining -and $timer.Elapsed.TotalSeconds -lt 115) -or (!$joining -and $i -lt 48);$i++) {
            Start-Sleep -Milliseconds 250
            $info=Get-ScheduledTaskInfo -InputObject $task
            if ($info.LastRunTime -gt $started -and (Get-ScheduledTask -TaskName $name).State -eq 'Ready') {
                $finished=$true
                if ($info.LastTaskResult -eq 22) {throw 'Verify the Steam seat and the active account at the station.'}
                if ($joining){
                    switch ($info.LastTaskResult){
                        0 {return "CS2 connected to $Target."}
                        23 {throw "CS2 menu not detected. No Join sent. At the menu use connect $Target"}
                        24 {throw "Join sent once. Arrival unconfirmed. Check CS2 before using connect $Target"}
                        25 {throw 'CS2 or the player session changed. Check the station before retrying.'}
                        26 {throw 'CS2 log changed. Check the station for arrival.'}
                    }
                }
                if ($info.LastTaskResult -ne 0) {throw "Player action $Kind could not finish. Check the client locally."}
                if ($Kind -in 'Steam','Downloads','LaunchEvent','PrepareUpdates','VendorTool'){return "$Kind requested. Needs local action to verify launcher progress."}
                return "$Kind completed and verified in the User session."
            }
        }
        throw 'Player request pending. Check locally before retrying.'
    } finally {
        if ($joining -and !$finished){Stop-ScheduledTask -InputObject $task -ErrorAction SilentlyContinue}
        Unregister-ScheduledTask -InputObject $task -Confirm:$false
    }
}
function Get-StudioPeerPolicy([string]$Path,[string]$Seat,[string]$Connection) {
    if (!(Test-StudioSensorPath $Path) -or [IO.FileInfo]::new($Path).Length -gt 16384) {throw 'Check station enrollment.'}
    $policy=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($Path))
    $peer=$Connection -split ' '
    if ($policy -isnot [pscustomobject] -or $policy.Host -isnot [string] -or $policy.Host -cne $Seat -or
        $policy.Address -isnot [string] -or $policy.OperatorIP -isnot [string] -or
        ($policy.PSObject.Properties['OperatorWifiIP'] -and $policy.OperatorWifiIP -isnot [string]) -or
        $peer.Count -ne 4 -or $peer[1] -notmatch '^[1-9][0-9]{0,4}\z' -or [int]$peer[1] -gt 65535 -or
        !$peer[0] -or $peer[0] -notin @($policy.OperatorIP,$policy.OperatorWifiIP) -or
        $peer[0] -ceq $peer[2] -or $peer[2] -cne $policy.Address -or $peer[3] -cne '22') {
        throw 'Use the enrolled management connection.'
    }
    return $policy
}
function Get-StudioRdpCheck($Policy,[string]$Folder) {
    try {
        if (!(Test-StudioSensorPath "$Folder\StationDeskRdp.txt") -or
            !(Test-StudioSensorPath 'C:\Program Files\StationDesk\Field\RemoteDesktop.ps1')) {throw 'No managed RDP marker.'}
        . 'C:\Program Files\StationDesk\Field\RemoteDesktop.ps1'
        if ((Get-FieldRdpConfig).AllowTSConnections -ne 1) {throw 'Remote Desktop is off.'}
        $cert=Get-FieldRdpCertificate (Get-FieldRdpListenerSettings)
        if ($cert -notlike 'RDP certificate SHA-256 *') {throw 'Review the certificate.'}
        $service=Get-CimInstance Win32_Service -Filter "Name='TermService'" -OperationTimeoutSec 3
        $listeners=@(Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction Stop)
        if ($service.State -ne 'Running' -or @($listeners | Where-Object OwningProcess -ne $service.ProcessId).Count -or
            !('0.0.0.0' -in $listeners.LocalAddress -or $Policy.Address -in $listeners.LocalAddress)) {throw 'Listener mismatch.'}
        return New-StudioSensorCheck 'RDP / NLA' PASS 'Windows listener and NLA verified. Compare the certificate before connecting.'
    } catch {
        return New-StudioSensorCheck 'RDP / NLA' REVIEW 'Check managed RDP, NLA, the Windows listener and the certificate on the client.'
    }
}
function Invoke-StudioEndpoint {
    $pc=[Environment]::MachineName
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    if ($ExpectedHost -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or $pc -cne $ExpectedHost -or
        $PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio' -or !$id.User.Value.EndsWith('-500') -or
        !$id.Name.StartsWith("$pc\",[StringComparison]::OrdinalIgnoreCase) -or
        !([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'Local station or management identity mismatch.'}
    foreach ($path in 'C:\Program Files','C:\Program Files\StationDesk',$PSScriptRoot,"$PSScriptRoot\Sensors.ps1") {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected client path.'}
    }
    . "$PSScriptRoot\Sensors.ps1"
    $maintenance='C:\Program Files\Station Maintenance'
    $policy=Get-StudioPeerPolicy "$maintenance\ManagementState.json" $pc $env:SSH_CONNECTION
    if ($MessageBase64 -and $Action -cnotin 'Message','InstallWindows','InstallDriver','JoinEvent','VendorTool') {throw 'Unexpected argument.'}
    $legacy="$maintenance\12-Actions.ps1"
    if (!(Test-StudioSensorPath $legacy) -or (Get-FileHash -LiteralPath $legacy).Hash -cne 'BB095B4930B37D25C757AC86544EA7F84B2345D5D28E62569B05A2D7C5297E8D') {throw 'Unexpected maintenance version.'}
    if ($Action -in 'Launch','Join') {throw 'Update the management server before using CS2.'}
    if ($Action -notin 'Message','Status','Diagnostics','Readiness','CheckUpdates','Hardware','ScanWindows','ServiceHistory' -and
        (Get-Process -Name cs2,VALORANT,VALORANT-Win64-Shipping,FortniteClient-Win64-Shipping -ErrorAction SilentlyContinue)){
        throw 'Game detected. Close all games and review the action again.'
    }
    if ($Action -notin 'Message','Status','Diagnostics','Readiness','CheckUpdates','Hardware','ScanWindows','ServiceHistory','Reconcile'){
        . "$PSScriptRoot\Games.ps1"
        . "$PSScriptRoot\ServiceState.ps1"
        Assert-StationAvailable4 $Action
    }
    if ($Action -cin 'Apply','Restore','EnableDefault','DisableDefault','PublishPreset','RollbackPreset','ApplyVideo','RestoreVideo'){
        if ($PresetStamp -cnotmatch '^[A-F0-9]{64}\z' -or
            (Get-StudioPreset (Get-StudioGameLayout).Bundle).ManifestHash -cne $PresetStamp){throw 'Preset changed after review. Refresh and approve again.'}
        if ($Action -ne 'RollbackPreset' -and [IO.File]::Exists((Join-Path (Get-StudioGameLayout).Backup 'publishing.json'))){throw 'Use Roll back preset to recover an interrupted publication first.'}
    }
    if ($Action -in 'Message','Pause','Restart','Shutdown') {
        return (& $legacy -ExpectedHost $pc -Action $Action -MessageBase64 $MessageBase64 | ConvertFrom-Json)
    }
    if ($Action -cin 'StartCapture','StopCapture') {
        . "$PSScriptRoot\Games.ps1"
        Assert-StudioGameActor
        return [pscustomobject]@{Ok=$true;Host=$pc;Detail=Invoke-FrameCapture4 -Stop:($Action -eq 'StopCapture')}
    }
    if ($Action -cin 'PolicyOn','PolicyOff') {
        . "$PSScriptRoot\Games.ps1"
        . "$PSScriptRoot\ServiceState.ps1"
        return [pscustomobject]@{Ok=$true;Host=$pc;Detail=Set-DriverPolicy4 ($Action -ceq 'PolicyOn')}
    }
    if ($Action -cin 'RepairChrome','RestoreChrome'){
        . "$PSScriptRoot\Games.ps1"
        . "$PSScriptRoot\ChromePolicy.ps1"
        return [pscustomobject]@{Ok=$true;Host=$pc;Detail=Set-PlayerChrome4 ($Action -ceq 'RepairChrome')}
    }
    if ($Action -cin 'Hardware','ScanWindows','InstallWindows','ServiceHistory','Reconcile','InstallDriver') {
        if (!(Test-StudioSensorPath "$PSScriptRoot\Maintenance.ps1")) {throw 'Check the installed maintenance tools.'}
        . "$PSScriptRoot\Maintenance.ps1"
        . "$PSScriptRoot\Games.ps1"
        . "$PSScriptRoot\Drivers.ps1"
        $token=''
        if ($Action -cin 'InstallWindows','InstallDriver'){
            if (!$MessageBase64 -or $MessageBase64.Length -gt 96 -or !$JobId -or !$ExpiresUnix){throw 'Missing update identity or expired job approval.'}
            $token=[Text.UTF8Encoding]::new($false,$true).GetString([Convert]::FromBase64String($MessageBase64))
        }
        if ($Action -cin 'ScanWindows','InstallWindows','InstallDriver','Reconcile'){
            . "$PSScriptRoot\UpdateWorker.ps1"
            return Invoke-UpdateWorker4 $Action $token $JobId $ExpiresUnix
        }
        return Invoke-Maintenance4 $Action $token $JobId $ExpiresUnix
    }
    $publish='SetWallpaper','PublishPreset','PublishMap','CacheDriver','CacheSensor'
    if ($Action -ceq 'VendorTool'){
        . "$PSScriptRoot\Maintenance.ps1"
        $vendor=[Text.Encoding]::ASCII.GetString([Convert]::FromBase64String($MessageBase64))
        if ($vendor -cnotin 'Intel','NVIDIA','AMD' -or !@(Get-MaintenanceVendors4 @(Read-MaintenanceDevices4)|Where-Object {$_ -like "$vendor *" -and $_ -ne 'AMD chipset'}).Count){throw 'Hardware does not match the selected vendor.'}
        return [pscustomobject]@{Ok=$true;Host=$pc;Detail=Invoke-PlayerSession4 VendorTool $vendor}
    }
    if ($Action -cnotin $publish -and $Transfer){throw 'Unexpected file transfer.'}
    if ($Action -cnotin $publish -and $Action -notin 'Status','Diagnostics','Readiness','CheckUpdates','Apply','Restore','OpenSteam','UpdateCS2','JoinEvent','LaunchEvent','ApplyVideo','RestoreVideo','EnableDefault','DisableDefault','PrepareUpdates','RestoreWallpaper','RollbackPreset') {throw 'Unsupported action.'}
    $status=& $legacy -Action Status -ExpectedHost $pc | ConvertFrom-Json
    if (!$status.Ok -or $status.Host -cne $pc) {throw 'Station health probe failed.'}
    $result=[ordered]@{}
    foreach ($p in $status.PSObject.Properties) {$result[$p.Name]=$p.Value}
    $result.SshStartup=Get-StudioSshStartup4
    $result.Delayed=($result.SshStartup -ceq 'Delayed automatic')
    if ($Action -in 'OpenSteam','UpdateCS2','JoinEvent' -and ($status.Games -or $status.Session -cne 'User')) {
        throw 'Ensure User is active on the console and close running games first.'
    }
    $result.Protocol='4.1'
    if ($Action -in 'JoinEvent','LaunchEvent','ApplyVideo','RestoreVideo') {
        $target=if ($Action -eq 'JoinEvent'){Get-StudioJoinTarget $MessageBase64 $policy.Address}else{''}
        if (!$MapStamp){throw 'Refresh this seat with the current dashboard.'}
        $null=Assert-PlayerAccount4 $MapStamp
        $result.Detail=Invoke-PlayerSession4 $Action $target $MapStamp
        return $result
    }
    if ($Action -eq 'OpenSteam') {$result.Detail=Invoke-PlayerSession4 Steam;return $result}
    if ($Action -eq 'PrepareUpdates') {$result.Detail=Invoke-PlayerSession4 PrepareUpdates;return $result}
    if (!(Test-StudioSensorPath "$PSScriptRoot\Games.ps1")) {throw 'Check the installed game tools.'}
    . "$PSScriptRoot\Games.ps1"
    . "$PSScriptRoot\Preferences.ps1"
    if ($Action -cin $publish -or $Action -in 'RestoreWallpaper','RollbackPreset'){
        . "$PSScriptRoot\Desktop.ps1"
        . "$PSScriptRoot\Receive.ps1"
        . "$PSScriptRoot\Drivers.ps1"
        . "$PSScriptRoot\Maintenance.ps1"
        Assert-StudioGameActor
        if ($Action -eq 'RestoreWallpaper'){$result.Detail=Set-StationDesktop4 -Restore}
        elseif ($Action -eq 'RollbackPreset'){$result.Detail=Publish-StationPreset4 -Rollback -Expected $PresetStamp}
        else {$result.Detail=Receive-StationFile4 $Action $Transfer -Expected $PresetStamp}
        return $result
    }
    if ($Action -in 'EnableDefault','DisableDefault'){
        Assert-StudioGameActor
        $result.Detail=Set-Default4 ($Action -eq 'EnableDefault')
        return $result
    }
    if ($Action -in 'Apply','Restore','CheckUpdates','UpdateCS2') {
        if ($Action -ne 'CheckUpdates' -and $status.Games) {throw 'Close the running game first.'}
        $game=Invoke-StudioGames -Action $Action
        $result.Ok=$game.Ok; $result.Detail=$game.Detail; $result.GameInfo=$game.Games
        if ($game.Ok -and $game.Request -eq 'Steam' -and $Action -eq 'UpdateCS2') {$result.Detail=Invoke-PlayerSession4 Downloads}
        return $result
    }
    $deep=$Action -in 'Diagnostics','Readiness'
    try {$result.PresetHash=(Get-StudioPreset (Get-StudioGameLayout).Bundle).ManifestHash;$result.PresetDefault=Get-Default4}catch{$result.PresetDefault='Review'}
    try {$result.DesktopHash=(Get-FileHash -LiteralPath 'C:\ProgramData\Branding\Active\Desktop.bmp').Hash}catch{}
    . "$PSScriptRoot\ServiceState.ps1"
    try {$result.ServiceState=Get-StationServiceState4}catch{$result.ServiceState='Review'}
    $sensors=Get-StudioSensors -Diagnostics:$deep
    # The legacy helper always supplies GPU keys, even when it could not read
    # them. Keep both dashboards on the same adapter and the same sensor path.
    foreach($p in $sensors.PSObject.Properties) {
        if ($p.Name -in 'Gpu','TempC' -or !$result.Contains($p.Name)) {$result[$p.Name]=$p.Value}
    }
    # Read local registration and download counters during status polls. Only an
    # explicit CheckUpdates request can make an online Valve query.
    try {$result.GameInfo=Get-StudioGames}catch{}
    if ($deep) {
        $checks=@($sensors.Diagnostics)
        $checks+=Get-StudioRdpCheck $policy $maintenance
        $checks+=Get-StudioSshStartupCheck4 $result.SshStartup
        $result.Diagnostics=$checks
    }
    return $result
}
if ($MyInvocation.InvocationName -ne '.') {
    try {$reply=Invoke-StudioEndpoint}
    catch {$reply=@{Ok=$false;Host=[Environment]::MachineName;Detail=$_.Exception.Message}}
    $json=ConvertTo-Json -InputObject $reply -Depth 7 -Compress
    [regex]::Replace($json,'[^\x20-\x7e]',[Text.RegularExpressions.MatchEvaluator]{param($m) '\u{0:x4}' -f [int][char]$m.Value})
}
