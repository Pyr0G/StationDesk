#Requires -Version 5.1
param([string]$JobType,[hashtable]$Options)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$WarningPreference='SilentlyContinue'
function Invoke-ServerSetup($opt){
    # Keep roster locks and private key validation identical to the enrollment kit.
    & (Get-Command Get-FieldEvent).Module {
        param($request)
        Invoke-FieldOperation {
            # The GUI shares a process with the status runspaces. Do not change
            # the process environment or let prompts/keys reach another agent.
            if ($request.Action -in 'Create','Load','Unload','Archive' -and
                ($env:SSH_AUTH_SOCK -or $env:SSH_ASKPASS -or $env:SSH_ASKPASS_REQUIRE -in 'force','prefer')) {
                throw 'Start StationDesk with the local Windows agent and no SSH prompt or socket overrides.'
            }
            switch($request.Action) {
                SaveEndpoint {
                    if ($request.Endpoint -isnot [string] -or $request.Previous -isnot [string] -or
                        (Get-EventFingerprint) -cne $request.Fingerprint) {throw 'Event changed. Refresh first.'}
                    $roster=Read-Roster
                    if ($roster.ServerEndpoint -cne $request.Previous) {throw 'The CS2 server has changed. Refresh and review it first.'}
                    if ($request.Endpoint -and $request.Endpoint -cnotmatch '^[0-9.]+:[1-9][0-9]{0,4}\z') {throw 'Use a private IPv4 address and port.'}
                    Assert-Endpoint $request.Endpoint
                    $roster.ServerEndpoint=$request.Endpoint
                    Assert-Roster $roster
                    $from=if ($request.Previous){$request.Previous}else{'disabled'}
                    $to=if ($request.Endpoint){$request.Endpoint}else{'disabled'}
                    $change=[guid]::NewGuid().ToString('N')
                    Write-TerminalEvent 'Server' 'SaveEndpoint' "reviewed $change $from -> $to"
                    # Save-Roster rechecks all seat addresses and preserves the private roster transaction.
                    try {
                        Save-Roster $roster $EventDir
                        if ((Read-Roster).ServerEndpoint -cne $request.Endpoint) {throw 'Could not verify the saved CS2 server. Refresh the event.'}
                    } catch {
                        try {Write-TerminalEvent 'Server' 'SaveEndpoint' "unverified $change"} catch {}
                        throw
                    }
                    try {Write-TerminalEvent 'Server' 'SaveEndpoint' "verified $change"}
                    catch {throw 'CS2 server saved. The final audit entry failed. Refresh the event and inspect the local log.'}
                    if ($request.Endpoint) {'CS2 server saved. Use Join to send the new address.'} else {'Join disabled for this event.'}
                }
                Preflight {
                    if (!(Test-Client) -or !(Test-Agent)){throw 'Install Windows OpenSSH Client and start the Windows OpenSSH Authentication Agent.'}
                    'OpenSSH, SFTP and the authentication agent are available.'
                }
                Create {
                    if (!(Test-Client) -or !(Test-Agent)){throw 'Verify OpenSSH Client and the authentication agent first.'}
                    Assert-PlainPath $EventDir
                    if(Test-Path -LiteralPath $EventDir){throw 'An event already exists.'}
                    $roster=[pscustomobject]@{OperatorIP=$request.IP;OperatorWifiIP=$request.Wifi;ServerEndpoint=$request.Endpoint;Seats=@()}
                    Assert-Roster $roster
                    [void][IO.Directory]::CreateDirectory($RootDir)
                    $working=Join-Path $RootDir ('New-'+[guid]::NewGuid().ToString('N'))
                    $null=New-Item -Path $working -ItemType Directory
                    $key=Join-Path $working 'operator_ed25519'
                    try {
                        Set-PrivatePath $working
                        Save-Roster $roster $working
                        Set-PrivatePath (Join-Path $working 'roster.json')
                        # Ask only inside the native OpenSSH passphrase prompt.
                        $proc=Start-Process -FilePath $Keygen -ArgumentList ('-q -t ed25519 -a 64 -Z aes256-ctr -f "'+$key+'" -C StationDesk') -WindowStyle Normal -Wait -PassThru
                        if($proc.ExitCode -ne 0){throw 'Key generation did not finish.'}
                        Set-PrivatePath $key
                        Assert-ProtectedKey $key
                        Set-PrivatePath "$key.pub"
                        [IO.Directory]::Move($working,$EventDir)
                    } finally {
                        # An empty passphrase still produces a private key. Discard
                        # only this transaction's files if the commit failed.
                        if ([IO.Directory]::Exists($working)) {
                            Assert-PlainPath $working
                            foreach ($file in @($key,"$key.pub",(Join-Path $working 'roster.json'))) {
                                if ([IO.File]::Exists($file)) {[IO.File]::Delete($file)}
                            }
                            if (![IO.Directory]::GetFileSystemEntries($working).Length) {[IO.Directory]::Delete($working,$false)}
                        }
                    }
                    'Event created. Load the event key next.'
                }
                Load {
                    $key=Join-Path $EventDir 'operator_ed25519'
                    Assert-ProtectedKey $key
                    $fp=Get-EventFingerprint
                    if($fp -cne $request.Fingerprint){throw 'Event changed. Refresh first.'}
                    if(!(Test-Agent)){throw 'Start the OpenSSH authentication agent.'}
                    if(!(Test-AgentIdentity $fp)){
                        $p=Start-Process -FilePath $AgentTool -ArgumentList ('"'+$key+'"') -WindowStyle Normal -Wait -PassThru
                        if($p.ExitCode -ne 0 -or !(Test-AgentIdentity $fp)){throw 'Key loading was cancelled or failed.'}
                    }
                    'Event key loaded.'
                }
                Unload {if((Get-EventFingerprint) -cne $request.Fingerprint){throw 'Event changed.'};Set-EventIdentity $false;'Event key unloaded.'}
                Archive {
                    if((Get-EventFingerprint) -cne $request.Fingerprint -or (Read-Roster).Seats.Count){throw 'Withdraw and retire all seats first.'}
                    function Read-Host($prompt){if($prompt -like 'Type ARCHIVE*'){return 'ARCHIVE'};throw 'Unexpected archive request.'}
                    Move-EventArchive
                    'Event archived locally.'
                }
                Resume {
                    function Read-Host($prompt){
                        if($prompt -like 'Enter the exact archive*'){return $request.Archive}
                        if($prompt -like 'Type RESTORE*'){return 'RESTORE'}
                        throw 'Unexpected restore request.'
                    }
                    Restore-EventArchive
                    'Archive restored. Recheck each identity.'
                }
                default {throw 'Unknown setup action.'}
            }
        }
    } $opt
}
function Invoke-Work {
    $o=$Options
    if (!$o.Server){
        . "$PSScriptRoot\Preferences.ps1"
    }
    if($o.Server) {
        . "$PSScriptRoot\Transport.ps1"
        if($o.Ticket -and ($o.Authority[$o.Seat.Host] -cne $o.Ticket -or [datetime]::UtcNow -ge $o.Expires)){
            throw 'Approval cancelled or expired before dispatch.'
        }
        switch($JobType){
            Roster {return Get-FieldEvent}
            Routes {return @(Get-StudioRoutes)}
            Query {return Invoke-StudioAction -Seat $o.Seat -Action $o.Action -Message $o.Message -MapStamp $o.MapStamp -Approval $o}
            Rdp {return Get-StudioRdp -Seat $o.Seat}
            Desktop {$null=Open-StudioRdp -Seat $o.Seat -Thumbprint $o.Thumbprint -Approval $o;return 'Remote Desktop opened. Verify the certificate.'}
            Terminal {$null=Open-StudioTerminal -Seat $o.Seat -Kind $o.Action -Confirmation $o.Confirmation -Approval $o;return 'Terminal session ended.'}
            Import {return @(Get-FieldCandidates $o.Path)}
            Trust {$null=Confirm-FieldSeat $o.Seat $o.Confirmation;return 'Identity trusted.'}
            Retire {$null=Remove-FieldSeat $o.Seat $o.Confirmation;return 'Station retired from this server.'}
            Export {return Export-FieldSetup $o.Path $o.Fingerprint -StationDeskClient}
            Wifi {$null=Set-FieldOperatorWifi -Address $o.Wifi -ExpectedFingerprint $o.Fingerprint -OperatorIP $o.IP;return 'Reservation saved. Verify each client locally.'}
            Event {return Invoke-ServerSetup $o}
            VendorPackage {
                . "$PSScriptRoot\Games.ps1"
                . "$PSScriptRoot\VendorTools.ps1"
                return Copy-VendorInstaller4 $o.Tool $o.Path $o.Hash $o.Root
            }
            DriverRecovery {
                . "$PSScriptRoot\Games.ps1"
                . "$PSScriptRoot\Drivers.ps1"
                return Export-DriverRecovery4 $o.Path $o.Hash $o.Root
            }
            DriverArchive {
                . "$PSScriptRoot\Games.ps1"
                . "$PSScriptRoot\Drivers.ps1"
                $pkg=New-DriverArchive4 $o.Inf $o.Hardware $o.Provider ([int]$o.Build) $o.Source $o.Destination
                $null=Read-DriverArchive4 $pkg.Path ([IO.Path]::GetDirectoryName($pkg.Path)) $pkg.SHA256
                return $pkg
            }
            Preset {. "$PSScriptRoot\Games.ps1";return New-StudioPreset -Source $o.Path -Destination $o.Destination}
            default {throw 'Unknown management action.'}
        }
    }
    . "$PSScriptRoot\..\Field\Station.ps1"
    . "$PSScriptRoot\Local.ps1"
    . "$PSScriptRoot\ManagementPing.ps1"
    . "$PSScriptRoot\Launch.ps1"
    $pc=[Environment]::MachineName
    if($JobType -eq 'Query'){return Get-StudioLocal -Diagnostics:($o.Action -ne 'Status')}
    $context=Get-StudioLocalContext
    if($pc -cne $o.Name -or $o.Admin -isnot [bool] -or $o.Admin -ne $context.Admin){throw 'Physical seat or account mismatch.'}
    Assert-FieldConsole -Seat $pc -Player:(!$o.Admin)
    if($JobType -eq 'Material') {return [pscustomobject]@{Material=Get-FieldMaterial $o.Path;Adapters=@(Get-FieldAdapters)}}
    if($JobType -eq 'Enroll') {
        $verified=Invoke-FieldCommission -Enrollment $o.Enrollment -Cleanup
        $note=''
        try {Set-ManagementPing4}
        catch {$note=' Review management ping. '+$_.Exception.Message}
        try {Initialize-HwInfoFolder4}
        catch {$note+=' Review the manual HWiNFO log folder permissions.'}
        if ([IO.Directory]::Exists("$PSScriptRoot\PresentMon")){
            # Enrollment has succeeded. Preserve the verified identity even if
            # the optional telemetry setup needs local review.
            try {$note=(Enable-AutoCapture4)+$note}
            catch {$note='Review automatic capture in Monitoring. Run Client setup again to repair.'+$note}
        }
        if ($note){$verified | Add-Member -NotePropertyName CaptureNote -NotePropertyValue $note.Trim()}
        return $verified
    }
    if ($JobType -ceq 'VendorPackage'){
        if (!$o.Admin){throw 'Use administrator tools at the physical station.'}
        Assert-StudioGameActor -Local
        Assert-StationAvailable4 VendorPackage
        . "$PSScriptRoot\Maintenance.ps1"
        . "$PSScriptRoot\VendorTools.ps1"
        if ($o.Tool -cnotin @(Get-MaintenanceVendors4 @(Read-MaintenanceDevices4))){throw 'The hardware does not match the installer.'}
        if ($o.Embedded){
            $info=Get-ImageVendorPin4 $o.Tool
            if ($info.Hash -cne $o.Hash -or $info.File -ine $o.Path){throw 'Embedded installer changed.'}
        }
        return Confirm-VendorInstaller4 $o.Tool $o.Path $o.Hash
    }
    if ($JobType -ceq 'DriverRecovery'){
        if (!$o.Admin){throw 'Use administrator tools at the physical station.'}
        Assert-StudioGameActor -Local
        Assert-StationAvailable4 DriverRecovery
        . "$PSScriptRoot\Maintenance.ps1"
        . "$PSScriptRoot\Drivers.ps1"
        return Export-DriverRecovery4 $o.Path $o.Hash (Get-StationData4 Drivers -Create) -Station
    }
    if($JobType -ne 'Local'){throw 'Unknown client request.'}
    if ($o.Action -notin 'Player','Verify','ExportIdentity','CheckRdp','CheckNotices','ChromeCheck','CheckUpdates','Hardware','ScanWindows','ServiceHistory','Reconcile','CloseFailed'){
        Assert-StationAvailable4 $o.Action
    }
    switch($o.Action){
        CloseFailed {
            if (!$o.Admin -or $o.Seat.Host -cne $pc -or $o.ReviewId -cnotmatch '^[a-f0-9]{32}\z'){throw 'Use the local administrator view and read station history first.'}
            . "$PSScriptRoot\Maintenance.ps1"
            return Resolve-StationJob4 -CloseFailed $o.ReviewId
        }
        {$_ -in 'StartCapture','StopCapture'} {
            if (!$o.Admin){throw 'Use Administrator tools for the frame provider.'}
            Assert-StudioGameActor -Local
            return Invoke-FrameCapture4 -Stop:($o.Action -eq 'StopCapture')
        }
        {$_ -in 'SteamOn','SteamOff','StartCs','EnableDefault','DisableDefault'} {return Invoke-Preference4 $o.Action}
        {$_ -in 'PrepareRiot','UndoRiot'} {
            if ($o.Admin){throw 'Use the local standard User desktop.'}
            . "$PSScriptRoot\RiotSetup.ps1"
            return Invoke-RiotSetup4 -Undo:($o.Action -eq 'UndoRiot')
        }
        {$_ -in 'RepairChrome','RestoreChrome','ImportMap','PolicyOn','PolicyOff'}{
            if(!$o.Admin){throw 'Use Administrator tools at the physical station.'}
            Assert-StudioGameActor -Local
            if ($o.Action -eq 'ImportMap'){return Install-SeatMap4 $o.Path $o.Hash $o.Version}
            if ($o.Action -in 'PolicyOn','PolicyOff'){
                . "$PSScriptRoot\ServiceState.ps1"
                if ($o.Action -eq 'PolicyOn' -and !(Get-FieldStation).Enrolled){throw 'Enroll this station before temporary maintenance.'}
                return Set-DriverPolicy4 ($o.Action -eq 'PolicyOn')
            }
            . "$PSScriptRoot\ChromePolicy.ps1"
            return Set-PlayerChrome4 ($o.Action -eq 'RepairChrome')
        }
        {$_ -cin 'Hardware','ScanWindows','InstallWindows','InstallDriver','ServiceHistory','Reconcile'} {
            if (!$o.Admin -or $o.Seat.Host -cne $pc){throw 'Use the administrator view on the intended station.'}
            if (!(Test-StudioSensorPath "$PSScriptRoot\Maintenance.ps1")){throw 'Check the installed maintenance tools.'}
            . "$PSScriptRoot\Maintenance.ps1"
            . "$PSScriptRoot\Drivers.ps1"
            return Invoke-Maintenance4 $o.Action $o.Message $o.JobId $o.ExpiresUnix
        }
        ApplyManagedVideo {
            if ($o.Admin){throw 'Use the standard User desktop.'}
            $result=Invoke-VideoDefault4
            $note=switch($result){
                Verified {'The active CS2 profile file matches the approved quality settings. Check the video menu in game.'}
                Review {'Review the active CS2 profile, Steam Cloud and permissions before applying video again.'}
                Manual {'Video was restored. Automatic video remains off for this Steam account.'}
                Waiting {'Another video check is in progress. Refresh the Client before starting CS2 from Steam.'}
                default {'Automatic CS2 video preparation is off.'}
            }
            return [pscustomobject]@{Ok=$result -ne 'Review';Detail=$note;Games=Get-StudioGames}
        }
        MaintenanceCycle {
            if ($o.Admin){throw 'Use the standard User desktop.'}
            $r=Invoke-StudioGames PrepareUpdates
            if (!$r.Ok){return $r}
            foreach ($clientName in $r.Requests){
                Assert-StudioGameActor -Player
                $null=Start-StudioLauncher $clientName
            }
            return Invoke-StudioGames CheckUpdates
        }
        Initialize {return Initialize-FieldStation $pc -Cleanup}
        Verify {return Test-FieldStation $pc}
        ExportIdentity {return Test-FieldStation $pc $o.Path}
        {$_ -in 'SshAuto','Repair'} {
            if (!$o.Admin){throw 'Use Administrator tools at the physical station.'}
            Assert-StudioGameActor -Local
            $identity=Test-FieldStation $pc -AutomaticSsh:($o.Action -eq 'SshAuto') -RepairDelay:($o.Action -eq 'Repair')
            return "Verified $pc. SSH startup set to $($identity.SshStartup). Test the next boot from the management server."
        }
        Wifi {
            if (!$o.Admin){throw 'Use Administrator tools at the physical station.'}
            return Set-StationWifiWithPing4 $pc $o
        }
        {$_ -in 'Withdraw','FinishCleanup'} {
            if (!$o.Admin){throw 'Use Administrator tools at the physical station.'}
            . "$PSScriptRoot\ServiceState.ps1"
            . "$PSScriptRoot\ChromePolicy.ps1"
            . "$PSScriptRoot\Withdrawal.ps1"
            if ($o.Action -eq 'FinishCleanup'){return Restore-StationEvent4 $pc}
            return Invoke-StationWithdrawal4 $pc
        }
        Player {return Test-FieldPlayer $pc}
        Cold {return Stop-FieldPlayer $pc}
        InstallPreset {return Install-StudioPreset -Source $o.Path -ManifestHash $o.Hash}
        {$_ -in 'CheckRdp','EnableRdp','DisableRdp'} {return Invoke-FieldRemoteDesktop -Seat $pc -Mode $_.Replace('Rdp','')}
        {$_ -in 'ApplyNotices','CheckNotices','RestoreNotices'} {return Invoke-FieldNotifications -Seat $pc -Mode $_.Replace('Notices','')}
        {$_ -in 'ChromeCheck','ChromeHome','ChromeStartup'} {
            . "$PSScriptRoot\ChromePolicy.ps1"
            return Invoke-FieldChrome -Seat $pc -Mode $_.Replace('Chrome','') -EventHome (Get-EventHome4)
        }
        {$_ -in 'Steam','Riot','Epic'} {return Start-StudioLauncher $_}
        {$_ -in 'PrepareUpdates','CheckUpdates','Apply','Restore','ApplyVideo','RestoreVideo','UpdateCS2','UpdateFortnite','UpdateValorant'} {
            $r=Invoke-StudioGames -Action $o.Action
            if ($r.Ok -and $r.Request) {
                if ($o.Action -eq 'UpdateCS2' -and $r.Request -eq 'Steam') {$null=Start-StudioLauncher Downloads}
                elseif ($r.Request -in 'Riot','Epic') {$null=Start-StudioLauncher $r.Request}
            }
            if ($r.Ok -and $o.Action -eq 'PrepareUpdates'){foreach($clientName in $r.Requests){$null=Start-StudioLauncher $clientName}}
            return $r
        }
        default {throw 'Unknown local operation.'}
    }
}
if ($MyInvocation.InvocationName -eq '.') {return}
try {
    $results=@(Invoke-Work)
    [pscustomobject]@{Success=$true;Data=$results;Problem=''}
} catch {
    [pscustomobject]@{Success=$false;Data=@();Problem=($_.Exception.Message -replace '(?i)\blaptop\b','management server')}
}
