#requires -Version 5.1
# Management server only. Reuse Field's roster validation, key checks, SSH policy and audit format.
. "$PSScriptRoot\..\Field\Operator.ps1"
$null=New-Module -Name StationDeskStudioTransport -ArgumentList (Get-Command Get-FieldEvent).Module,$PSScriptRoot -ScriptBlock {
    param($Field,$StudioRoot)
    . "$StudioRoot\Transfer.ps1"
    Set-StrictMode -Version 2
    $ErrorActionPreference='Stop'

    # Only the short roster, pin and audit transactions take the setup lock. Never hold it across I/O to a seat.
    & $Field {
        function script:Invoke-StudioLocked([scriptblock]$Body) {
            if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
                throw 'Use 64-bit Windows PowerShell 5.1.'
            }
            $mutex=[Threading.Mutex]::new($false,(Get-SetupMutexName))
            $held=$false
            try {
                try {$held=$mutex.WaitOne(4500)} catch [Threading.AbandonedMutexException] {$held=$true}
                if (!$held) {throw 'Event setup is busy. Finish setup and refresh.'}
                & $Body
            } finally {
                if ($held) {$mutex.ReleaseMutex()}
                $mutex.Dispose()
            }
        }
        function script:Get-StudioBindings($Roster) {
            $primary=$Roster.OperatorIP
            $wifi=Get-OperatorWifi $Roster
            if (!$wifi) {$wifi=$primary}
            $wiredFound=$false
            $wifiFound=$false
            foreach ($item in Get-OperatorAdapters) {
                if ($item.Address -ceq $primary -and $item.Type -in 'Ethernet','Ethernet3Megabit','FastEthernetFx','FastEthernetT','GigabitEthernet') {
                    $wiredFound=$true
                }
                if ($item.Address -ceq $wifi -and $item.Type -eq 'Wireless80211') {$wifiFound=$true}
            }
            if ($wiredFound) {[pscustomobject]@{ConnectionType='Ethernet';Address=$primary}}
            if ($wifiFound -and (!$wiredFound -or $wifi -cne $primary)) {[pscustomobject]@{ConnectionType='Wi-Fi';Address=$wifi}}
        }
    }

    function Get-StudioRoutes {
        & $Field {
            Invoke-StudioLocked {
                if ([IO.Directory]::Exists($EventDir)) {Get-StudioBindings (Read-Roster)}
            }
        }
    }

    function New-StudioPlan($Seat,[string]$Action,[string]$Exclude='') {
        & $Field {
            param($Seat,$Action,$Exclude)
            Invoke-StudioLocked {
                $roster=Read-Roster
                $entry=Get-CurrentSeat $roster $Seat
                if ($Action -eq 'Join' -and !$roster.ServerEndpoint) {throw 'Join is disabled for this event.'}
                Assert-ProtectedKey (Join-Path $EventDir 'operator_ed25519')
                if (!(Test-Client) -or !(Test-Agent) -or !(Test-AgentIdentity $Seat.EventFingerprint)) {
                    throw 'Check OpenSSH and load the event key before opening a station.'
                }
                $routes=@(Get-StudioBindings $roster | Where-Object Address -CNE $Exclude)
                if (!$routes.Count) {
                    if ($Exclude) {throw 'Station unreachable. No alternate reserved route. Check the link and delayed SSH startup.'}
                    throw 'No available reserved route. Check the Ethernet or Wi-Fi address and connection.'
                }
                $cache='StationDesk.Route.'+$Seat.EventFingerprint+'.'+$Seat.Fingerprint+'.'+$entry.Address
                $until=[AppDomain]::CurrentDomain.GetData($cache)
                $route=$routes[0]
                if ($routes.Count -gt 1 -and $until -is [datetime] -and $until -gt [datetime]::UtcNow) {$route=$routes[1]}
                $files=$Action -eq 'SFTP'
                $interactive=$files -or $Action -eq 'SSH'
                $work=$EventDir
                if ($files) {
                    $work=Join-Path $RootDir 'Transfers'
                    Assert-PlainPath $work
                    [void][IO.Directory]::CreateDirectory($work)
                    Assert-PlainPath $work
                }
                $pin=New-VerifiedPin $entry
                $file=Join-Path $EventDir $pin
                try {
                    $options=@(Get-TerminalOptions $roster $entry $pin $files)
                    if (@($options -cmatch '^BindAddress=').Count -ne 1) {throw 'SSH binding unavailable.'}
                    $options=$options -creplace '^BindAddress=.*$',('BindAddress='+$route.Address)
                    if (!$interactive) {$options=$options -creplace '^-t$','-T'}
                    if ($options -match '[\s"]') {throw 'Unexpected SSH option.'}
                    $tool=if ($files) {'sftp.exe'} else {'ssh.exe'}
                    Write-TerminalEvent $entry.Host $Action ('start-'+$route.ConnectionType)
                    [pscustomobject]@{Host=$entry.Host; Address=$entry.Address; File=$file; Action=$Action; ServerEndpoint=$roster.ServerEndpoint
                        Tool=Join-Path $Bin $tool; Work=$work; Options=($options -join ' '); Route=$route; Cache=$cache}
                } catch {[IO.File]::Delete($file);throw}
            }
        } $Seat $Action $Exclude
    }

    function Close-StudioPlan($Plan,[string]$Outcome) {
        & $Field {
            param($Plan,$Outcome)
            [IO.File]::Delete($Plan.File)
            Invoke-StudioLocked {Write-TerminalEvent $Plan.Host $Plan.Action $Outcome}
        } $Plan $Outcome
    }

    function New-StudioCommand([string]$Name,[string]$Action,[string]$Message,[string]$MapStamp='',[string]$PresetStamp='') {
        if ($Name -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {throw 'Invalid station label.'}
        $shared='Status','Launch','Join','Message','Pause','Restart','Shutdown'
        $publish='SetWallpaper','PublishPreset','PublishMap','CacheDriver','CacheSensor','VendorTool'
        if ($Action -cnotin ($shared+$publish+@('Diagnostics','Readiness','OpenSteam','CheckUpdates','UpdateCS2','Apply','Restore','RdpCheck','Hardware','ScanWindows','ServiceHistory','InstallWindows','ApplyVideo','RestoreVideo','EnableDefault','DisableDefault','RestoreWallpaper','RollbackPreset','RepairChrome','RestoreChrome','PrepareUpdates','PolicyOn','PolicyOff','ServiceHistory','Reconcile','InstallDriver','StartCapture','StopCapture'))) {
            throw 'Unsupported station action.'
        }
        $extra=''
        if ($Action -ceq 'Join') {
            # Use a distinct verb so an older client cannot fall back to its enrollment-time Join task.
            if ($Message -cnotmatch '^[0-9.]+:[1-9][0-9]{0,4}\z') {throw 'Invalid CS2 server.'}
            & $Field {param($target) Assert-Endpoint $target} $Message
            $Action='JoinEvent'
            $extra=' -MessageBase64 '+[Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($Message))
        } elseif ($Action -eq 'Message') {
            if (!$Message.Trim() -or $Message.Length -gt 500 -or $Message -match '[\x00-\x09\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]') {
                throw 'Use 1 to 500 characters of plain text.'
            }
            $extra=' -MessageBase64 '+[Convert]::ToBase64String([Text.UTF8Encoding]::new($false,$true).GetBytes($Message))
        } elseif ($Action -ceq 'InstallDriver') {
            if ($Message -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid driver identity.'}
            $extra=' -MessageBase64 '+[Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($Message))
        } elseif ($Action -ceq 'InstallWindows') {
            if ($Message -cnotmatch '^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.[1-9][0-9]{0,8}\z') {throw 'Invalid update identity.'}
            $extra=' -MessageBase64 '+[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Message))
        } elseif ($Action -ceq 'VendorTool') {
            if($Message -cnotin 'NVIDIA','AMD','Intel'){throw 'Unsupported vendor.'}
            $extra=' -MessageBase64 '+[Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($Message))
        } elseif ($Action -cin $publish){
            if ($Message -cnotmatch '^[a-f0-9]{32}\.[A-F0-9]{64}\.(?:[A-F0-9]{64}|[1-9][0-9]{9}|image|driver|sensor)\z'){throw 'Invalid transfer receipt.'}
            $extra=' -Transfer '+$Message
        } elseif ($Message) {throw 'Unexpected action parameter.'}
        if ($Action -ceq 'Launch'){$Action='LaunchEvent'}
        if ($MapStamp) {
            if ($Action -cnotin 'JoinEvent','LaunchEvent','ApplyVideo','RestoreVideo' -or
                $MapStamp -cnotmatch '^(?:[1-9][0-9]{9}\.[0-9A-F]{64}|\.)\z'){throw 'Invalid Steam assignment version.'}
            $extra+=' -MapStamp '+$MapStamp
        }
        if ($Action -cin 'Apply','Restore','EnableDefault','DisableDefault','PublishPreset','RollbackPreset','ApplyVideo','RestoreVideo'){
            if ($PresetStamp -cnotmatch '^[A-F0-9]{64}\z'){throw 'Review the current preset before approving changes.'}
            $extra+=' -PresetStamp '+$PresetStamp
        } elseif ($PresetStamp){throw 'Unexpected preset approval.'}
        # The enrolled default shell is Windows PowerShell. All variable tokens are allowlisted or base64.
        $check='if ([Environment]::MachineName -cne '''+$Name+''') {throw ''Unexpected station''}; '
        if ($Action -eq 'RdpCheck') {
            return $check+'$rdp=Get-CimInstance -Namespace root\cimv2\TerminalServices -ClassName Win32_TSGeneralSetting | Where-Object TerminalName -eq RDP-tcp; '+
                'if ($rdp.UserAuthenticationRequired -ne 1 -or $rdp.SecurityLayer -notin 1,2 -or !(Test-Path -LiteralPath ''C:\Program Files\Station Maintenance\StationDeskRdp.txt'') -or !(Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue)) {throw ''Check local RDP enrollment''}; '+
                '([string]$rdp.SSLCertificateSHA1Hash).Replace('' '','''').ToUpperInvariant()'
        }
        $invoke='powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File '
        $path='''C:\Program Files\StationDesk\Studio\Endpoint.ps1'''
        $v4=$invoke+$path+' -Action '+$Action+' -ExpectedHost '+$Name+$extra+'; exit $LASTEXITCODE'
        $legacy='''Upgrade required'''
        if ($Action -cin 'Status','Diagnostics','Readiness','Message') {
            $old=if ($Action -in 'Diagnostics','Readiness') {'Status'} else {$Action}
            $legacy='''Legacy''; $svc=Get-CimInstance Win32_Service | Where-Object Name -eq sshd; '+
                '($svc.StartMode -eq ''Auto'' -and $svc.DelayedAutoStart); '+$invoke+
                '''C:\Program Files\Station Maintenance\12-Actions.ps1'' -Action '+$old+' -ExpectedHost '+$Name+$extra+'; exit $LASTEXITCODE'
        }
        return $check+'if (Test-Path -LiteralPath '+$path+' -PathType Leaf) { '+$v4+' } else { '+$legacy+' }'
    }

    function Get-StudioTimeoutMs([string]$Action) {
        # A cold Join can spend 115 s in the player session after SSH and startup checks.
        if ($Action -ceq 'Join') {return 150000}
        if ($Action -in 'SetWallpaper','PublishPreset','RestoreWallpaper','CacheSensor','CacheDriver'){return 180000}
        # Include the 6 s connection budget, PowerShell startup and serial CIM/WinRE checks.
        if ($Action -in 'InstallWindows','InstallDriver') {return 3600000}
        if ($Action -in 'ScanWindows','Reconcile') {return 600000}
        if ($Action -in 'Diagnostics','Readiness','CheckUpdates','Hardware','StartCapture','StopCapture') {return 65000}
        return 35000
    }

    function Invoke-StudioSsh($Plan,[string]$Command) {
        $psi=[Diagnostics.ProcessStartInfo]::new()
        $psi.FileName=$Plan.Tool
        $psi.Arguments='-n '+$Plan.Options+' "'+$Command+'"'
        $psi.WorkingDirectory=$Plan.Work
        $psi.UseShellExecute=$false
        $psi.CreateNoWindow=$true
        $psi.EnvironmentVariables.Remove('SSH_AUTH_SOCK')
        $psi.EnvironmentVariables.Remove('SSH_ASKPASS')
        $psi.EnvironmentVariables['SSH_ASKPASS_REQUIRE']='never'
        $psi.RedirectStandardOutput=$true
        $psi.RedirectStandardError=$true
        $client=[Diagnostics.Process]::Start($psi)
        try {
            $capacity=if ($Plan.Action -ceq 'Hardware'){1MB}else{65536}
            $out=[char[]]::new($capacity)
            $err=[char[]]::new(8192)
            $read=$client.StandardOutput.ReadBlockAsync($out,0,$out.Length)
            $errors=$client.StandardError.ReadBlockAsync($err,0,$err.Length)
            $limit=Get-StudioTimeoutMs $Plan.Action
            if (!$client.WaitForExit($limit)) {throw 'Station response timed out. Check the seat before retrying.'}
            if (!$read.Wait(1000) -or !$errors.Wait(1000) -or $read.Result -eq $out.Length -or $errors.Result -eq $err.Length) {
                throw 'Incomplete or oversized SSH response.'
            }
            [pscustomobject]@{Code=$client.ExitCode;Out=[string]::new($out,0,$read.Result);Err=[string]::new($err,0,$errors.Result)}
        } finally {
            try {if (!$client.HasExited) {$client.Kill()}} finally {$client.Dispose()}
        }
    }

    function Get-StudioFailure($Result) {
        if ($Result.Code -eq 0) {return 'Success'}
        $err=$Result.Err
        if ($err -match 'host key|host identification|hostkey') {throw 'SSH host key failure. Verify the physical fingerprint.'}
        if ($err -match 'permission denied|agent|authentication|signing failed|load key|publickey') {throw 'SSH authentication failed. Verify the event key.'}
        if ($Result.Code -eq 255 -and !$Result.Out.Trim() -and $err -match '(?i)\A(?:ssh: connect to host [0-9.]+ port 22: (?:Connection timed out|Connection refused|No route to host|Network is unreachable|Host is down|Host is unreachable)|bind [0-9.]+: (?:Cannot assign requested address|Address not available))\.?\s*\z') {
            return 'Unreachable'
        }
        throw 'SSH operation failed. Verify the station locally before retrying.'
    }

    function New-StudioEcho { [Net.NetworkInformation.Ping]::new() }
    function New-StudioSshProbe([Net.IPEndPoint]$LocalEndpoint) { [Net.Sockets.TcpClient]::new($LocalEndpoint) }

    function Get-StudioPing($Plan) {
        # ICMP follows Windows routing. Keep successful replies, even sub-millisecond ones.
        $result=[pscustomobject]@{PingMs=$null;LossPct=$null;LatencySource=$null}
        $ip=[Net.IPAddress]::Parse($Plan.Address)
        $ping=$null
        $sum=0
        $received=0
        $sent=0
        try {
            $ping=New-StudioEcho
            for ($n=0;$n -lt 3;$n++) {
                $sample=$ping.Send($ip,300)
                $sent++
                if ($sample.Status -eq 'Success' -and $sample.Address.Equals($ip)) {$received++; $sum+=$sample.RoundtripTime}
            }
        } catch {
            # A local ICMP failure leaves the sample incomplete.
        } finally {if ($ping) {$ping.Dispose()}}
        if ($received) {
            $result.LatencySource='ICMP'
            $result.PingMs=[math]::Round($sum/$received,1)
            if ($sent -eq 3) {$result.LossPct=[math]::Round(($sent-$received)*100/$sent,1)}
            return $result
        }

        # Silence may mean ICMP filtering. Time one TCP handshake on the successful
        # SSH route without sending credentials or inferring packet loss from it.
        $client=$null
        try {
            $source=[Net.IPAddress]::Parse($Plan.Route.Address)
            $client=New-StudioSshProbe ([Net.IPEndPoint]::new($source,0))
            $timer=[Diagnostics.Stopwatch]::StartNew()
            if ($client.ConnectAsync($ip,22).Wait(300)) {
                $timer.Stop()
                $result.PingMs=[math]::Round($timer.Elapsed.TotalMilliseconds,2)
                $result.LatencySource='TCP 22'
            }
        } catch {
            # The authenticated status remains valid if a later bind or connect fails.
        } finally {if ($client) {$client.Close()}}
        return $result
    }

    function Get-StudioText($Object,[string]$Name,[int]$Max=160) {
        $p=$Object.PSObject.Properties[$Name]
        if (!$p -or $null -eq $p.Value) {return}
        if ($p.Value -isnot [string] -or $p.Value.Length -gt $Max -or
            $p.Value -match '[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]') {throw "Invalid $Name in station response."}
        return $p.Value -replace '[\r\n\t]+',' '
    }

    function Get-StudioChecks($Object,[string]$Property,[int]$Maximum=64) {
        $p=$Object.PSObject.Properties[$Property]
        if (!$p -or $null -eq $p.Value) {return}
        $list=@($p.Value)
        if ($list.Count -gt $Maximum) {throw 'Too many diagnostic results.'}
        foreach ($row in $list) {
            $name=Get-StudioText $row Name 100
            $status=Get-StudioText $row Status 48
            if (!$name -or !$status -or ($Property -eq 'Diagnostics' -and $status -cnotin 'PASS','REVIEW','FAIL')) {
                throw 'Malformed diagnostic row.'
            }
            [pscustomobject]@{Name=$name; Status=$status; Detail=Get-StudioText $row Detail 1200}
        }
    }

    function ConvertFrom-StudioReply($Plan,[string]$Output) {
        $parts=@($Output.Trim() -split '\r?\n')
        $legacy=$parts.Count -eq 3 -and $parts[0] -ceq 'Legacy' -and $parts[1] -cin 'True','False'
        if ($parts.Count -eq 1 -and $parts[0] -ceq 'Upgrade required') {throw 'Install the StationDesk v4 client for this action.'}
        if (!$legacy -and $parts.Count -ne 1) {throw 'Unexpected SSH response format.'}
        if ($parts[-1] -cnotmatch '^\{[ -~]*\}\z') {throw 'Expected one station JSON object.'}
        try {$reply=ConvertFrom-Json -InputObject $parts[-1] -ErrorAction Stop}
        catch {throw 'Malformed station JSON.'}
        if ((Get-StudioText $reply Host 5) -cne $Plan.Host -or !$reply.PSObject.Properties['Ok'] -or $reply.Ok -isnot [bool]) {
            throw 'Station identity or response does not match the selected seat.'
        }
        $detail=Get-StudioText $reply Detail 1200
        # Older clients acknowledge the Steam handoff. Only a Fix 12 connection
        # report for this request's exact destination can count as a successful Join.
        if ($Plan.Action -ceq 'Join' -and $reply.Ok -and
            ($legacy -or $detail -cne "CS2 connected to $($Plan.ServerEndpoint).")) {
            $reply.Ok=$false
            $detail="Connection to $($Plan.ServerEndpoint) unconfirmed. Check CS2 on the station."
        }
        if ($Plan.Action -cin 'Hardware','ScanWindows','InstallWindows','InstallDriver','ServiceHistory','Reconcile') {
            $limit=if ($Plan.Action -ceq 'Hardware'){512}else{64}
            $rows=@(Get-StudioChecks $reply Maintenance $limit)
            if ($legacy -or !$detail -or ($reply.Ok -and !$rows.Count)) {throw 'Missing or incomplete maintenance report.'}
            return [pscustomobject]@{
                Host=$Plan.Host;Ok=$reply.Ok;Detail=$detail;Maintenance=$rows
                ConnectionType=$Plan.Route.ConnectionType;SourceIP=$Plan.Route.Address
            }
        }
        $delayed=$null
        if ($legacy) {$delayed=$parts[1] -ceq 'True'}
        elseif ($reply.PSObject.Properties['Delayed'] -and $reply.Delayed -is [bool]) {$delayed=$reply.Delayed}
        # Older clients only report Delayed. False alone cannot confirm automatic startup.
        $startup=$null
        if (!$legacy -and $reply.PSObject.Properties['SshStartup']) {
            $startup=Get-StudioText $reply SshStartup 32
            if ($startup -cnotin 'Automatic','Delayed automatic','Not automatic','Unknown' -or
                $null -eq $delayed -or $delayed -ne ($startup -ceq 'Delayed automatic')) {
                throw 'Invalid SSH startup response.'
            }
        }
        $session=Get-StudioText $reply Session 100
        if ($session -and $session -cne 'User') {$session='Check locally'}
        $deep=$Plan.Action -in 'Readiness','Diagnostics'
        if ($reply.Ok -and ($deep -or $Plan.Action -eq 'Status') -and (!$session -or $null -eq $delayed)) {
            throw 'Incomplete station health response.'
        }
        $checks=@(Get-StudioChecks $reply Diagnostics)
        if ($deep -and $reply.Ok -and !$checks.Count) {
            $detail=if ($legacy) {'Status only. Install the v4 client for diagnostics.'} else {'No diagnostic checks returned.'}
            $checks=@([pscustomobject]@{Name='Diagnostics'; Status='REVIEW'; Detail=$detail})
        }
        $info=$null
        if ($reply.PSObject.Properties['GameInfo'] -and $null -ne $reply.GameInfo) {
            $games=$reply.GameInfo
            $info=[pscustomobject]@{
                Preset=Get-StudioText $games Preset; Backup=Get-StudioText $games Backup
                Video=Get-StudioText $games Video; Detail=Get-StudioText $games Detail 1200
                Updates=@(Get-StudioChecks $games Updates)
            }
        }
        $record=[ordered]@{
            Host=$Plan.Host; Ok=$reply.Ok; Detail=$detail; Legacy=$legacy; Session=$session; Delayed=$delayed; SshStartup=$startup
            ConnectionType=$Plan.Route.ConnectionType; SourceIP=$Plan.Route.Address
            PingMs=$null; LossPct=$null; LatencySource=$null; Diagnostics=$checks; GameInfo=$info
        }
        foreach ($key in 'GpuName','Driver','Tpm','SecureBoot','ImageVersion','ClientBuild','SteamState','Cs2State','FortniteState',
                         'ValorantState','VanguardState','FrameGame','RiotState','EpicState','Assignment','MapVersion','MapHash','Protocol','DesktopHash','PresetHash','PresetDefault','ServiceState','FrameCapture','BootId','RestartState') {
            $record[$key]=Get-StudioText $reply $key
        }
        # A missing flag identifies a client that cannot read the Flexible seat list.
        $record.Flexible=$null
        if (!$legacy -and $reply.PSObject.Properties['Flexible']){
            if ($reply.Flexible -isnot [bool]){throw 'Invalid Flexible mode flag.'}
            $record.Flexible=$reply.Flexible
        }
        if ($record.Assignment -ceq 'Player account' -and (!$record.Flexible -or $record.SteamState -cne 'Account active')){
            throw 'Unexpected player account status.'
        }
        if ($record.ClientBuild -and $record.ClientBuild -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid Client package identifier.'}
        & $Field {
            param($reply,$record)
            $record.Games=Get-FieldApps $reply Games @('CS2','VALORANT','Fortnite')
            $record.Launchers=Get-FieldApps $reply Launchers @('Steam','Epic','Riot')
            $record.UptimeSec=Get-FieldReading $reply UptimeSec 315576000 -Whole
            $record.FrameSamples=Get-FieldReading $reply FrameSamples 240 -Whole
            $limits=@{Cpu=100;Gpu=100;FreeRamGB=65536;FreeDiskGB=1048576;TempC=150;CpuTempC=150;Fps=10000;RefreshHz=5000}
            foreach ($key in $limits.Keys) {$record[$key]=Get-FieldReading $reply $key $limits[$key]}
            foreach ($key in 'FrameMs','FrameP99Ms') {
                $record[$key]=$null
                if ($null -ne (Get-FieldReading $reply $key 10000)) {$record[$key]=[math]::Round([double]$reply.$key,2)}
            }
        } $reply $record
        $gpuSources='NVIDIA SMI','Windows GPU Engine','HWiNFO','LibreHardwareMonitor','OpenHardwareMonitor','Intel IGCL','Intel Level Zero'
        $providers=@{
            GpuSource=$gpuSources
            TempSource=$gpuSources+'Windows WDDM'
            CpuTempSource='HWiNFO','LibreHardwareMonitor','OpenHardwareMonitor','Intel','Windows CPU thermal zone','Core Temp','Hardware Monitor'
        }
        $readings=@{GpuSource='Gpu';TempSource='TempC';CpuTempSource='CpuTempC'}
        foreach ($key in $readings.Keys) {
            $record[$key]=$null
            $source=Get-StudioText $reply $key 40
            if ($null -ne $record[$readings[$key]] -and $source -cin $providers[$key]) {$record[$key]=$source}
        }
        if ($reply.Ok -and $Plan.Action -in 'Status','Diagnostics','Readiness') {
            $network=Get-StudioPing $Plan
            $record.PingMs=$network.PingMs
            $record.LossPct=$network.LossPct
            $record.LatencySource=$network.LatencySource
        }
        return [pscustomobject]$record
    }

    function Invoke-StudioRequest($Seat,[string]$Action,[string]$Message,[string]$MapStamp='',$Approval=$null) {
        $client=if ($Approval){[string]$Approval['ExpectedClient']}else{''}
        if ($client -and $client -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid station package approval.'}
        $pin=if ($Approval){[string]$Approval['PresetStamp']}else{''}
        if ($Action -ceq 'PublishPreset' -and $pin -cnotmatch '^[A-F0-9]{64}\z'){throw 'Missing preset approval.'}
        if($Action -in 'SetWallpaper','PublishPreset','PublishMap','CacheDriver','CacheSensor'){
            if (!$Approval -or !$Approval['Ticket']){throw 'Confirm recipients before transfer.'}
            $Message=Send-StudioTransfer4 $Seat $Approval.Payload $Approval
        }
        $read=$Action -in 'Status','Diagnostics','Readiness','CheckUpdates','RdpCheck','Hardware','ScanWindows','ServiceHistory'
        $exclude=''
        for ($attempt=0;$attempt -lt 2;$attempt++) {
            $plan=New-StudioPlan $Seat $Action $exclude
            $outcome='failed'
            try {
                if ($Action -ceq 'Join') {
                    if ($Message -and $Message -cne $plan.ServerEndpoint) {throw 'The CS2 server changed. Refresh and confirm the new address.'}
                    $Message=$plan.ServerEndpoint
                }
                $cmd=New-StudioCommand $plan.Host $Action $Message $MapStamp $pin
                if ($client -and !$read){
                    # A local update can swap the app folder during a staged transfer
                    # without rebooting Windows. Recheck the approved version at handoff.
                    $cmd='if ((Get-FileHash -LiteralPath ''C:\Program Files\StationDesk\SHA256SUMS.txt'' -ErrorAction Stop).Hash -cne '''+$client+'''){throw ''Station package changed. Refresh and review.''}; '+$cmd
                }
                if ($Approval -and $Approval['ExpectedBoot'] -and !$read){
                    if ($Approval['ExpectedBoot'] -cnotmatch '^[1-9][0-9]{9}\z'){throw 'Invalid station boot identity.'}
                    # Check even older endpoints after staging a large transfer. Never deliver
                    # the operation if Windows restarted after recipient confirmation.
                    $cmd='$boot=(Get-CimInstance Win32_OperatingSystem -Property LastBootUpTime -OperationTimeoutSec 3 -ErrorAction Stop).LastBootUpTime; '+
                        'if (([DateTimeOffset]$boot).ToUnixTimeSeconds() -ne '+$Approval['ExpectedBoot']+'){throw ''Station restarted. Refresh before approving changes.''}; '+$cmd
                }
                if ($Action -cin 'InstallDriver','InstallWindows' -and $Approval) {
                    if ($Approval['JobId'] -cnotmatch '^[a-f0-9]{32}\z' -or $Approval['ExpiresUnix'] -cnotmatch '^[0-9]{10}\z'){throw 'Missing service job approval.'}
                    $cmd=$cmd.Replace('; exit $LASTEXITCODE',(' -JobId '+$Approval.JobId+' -ExpiresUnix '+$Approval.ExpiresUnix+'; exit $LASTEXITCODE'))
                }
                if ($Approval -and $Approval['Ticket'] -and ($Approval.Authority[$Seat.Host] -cne $Approval.Ticket -or [datetime]::UtcNow -ge $Approval.Expires)){
                    throw 'Approval expired or was cancelled before transmission.'
                }
                $raw=Invoke-StudioSsh $plan $cmd
                if ((Get-StudioFailure $raw) -eq 'Unreachable') {
                    $outcome='unreachable'
                    if ($read -and $attempt -eq 0) {
                        $exclude=$plan.Route.Address
                        continue
                    }
                    throw 'Station unreachable. Check the reserved addresses and delayed SSH startup.'
                }
                if ($Action -eq 'RdpCheck') {
                    $thumb=$raw.Out.Trim()
                    if ($thumb -cnotmatch '^[A-F0-9]{40}\z') {throw 'RDP certificate unavailable. Check RDP locally.'}
                    $reply=[pscustomobject]@{Host=$plan.Host;Address=$plan.Address;Fingerprint=$Seat.Fingerprint;Thumbprint=$thumb;Ok=$true}
                } else {$reply=ConvertFrom-StudioReply $plan $raw.Out}
                if ($Action -cin 'InstallWindows','InstallDriver' -and $reply.Ok -and
                    @($reply.Maintenance | Where-Object {$_.Name -ceq 'Selected revision' -and $_.Detail -ceq $Message}).Count -ne 1) {
                    throw 'Update identity mismatch. Inspect the installation in Windows Update history.'
                }
                if ($plan.Route.ConnectionType -eq 'Ethernet') {[AppDomain]::CurrentDomain.SetData($plan.Cache,$null)}
                elseif ($exclude) {[AppDomain]::CurrentDomain.SetData($plan.Cache,[datetime]::UtcNow.AddSeconds(30))}
                $outcome=if ($reply.Ok) {'ok'} elseif ($Action -ceq 'Join') {'unconfirmed'} else {'refused'}
                return $reply
            } finally {Close-StudioPlan $plan $outcome}
        }
    }

    function Invoke-StudioAction {
        param([Parameter(Mandatory)]$Seat,
              [Parameter(Mandatory)][ValidateSet('Status','Diagnostics','Readiness','Message','Pause','Launch','Join',
                  'Restart','Shutdown','OpenSteam','CheckUpdates','UpdateCS2','Apply','Restore','Hardware','ScanWindows','InstallWindows',
                  'ApplyVideo','RestoreVideo','EnableDefault','DisableDefault','RestoreWallpaper','RollbackPreset','RepairChrome','RestoreChrome','PrepareUpdates','PolicyOn','PolicyOff','ServiceHistory','Reconcile','InstallDriver',
                  'SetWallpaper','PublishPreset','PublishMap','CacheDriver','CacheSensor','VendorTool','StartCapture','StopCapture')][string]$Action,
              [string]$Message='',[string]$MapStamp='',$Approval=$null)
        Invoke-StudioRequest $Seat $Action $Message $MapStamp $Approval
    }

    function Start-StudioInteractive($Plan) {
        if ($env:SSH_AUTH_SOCK -or $env:SSH_ASKPASS) {throw 'Use the local Windows agent without SSH environment overrides.'}
        # A visible native terminal, separate from the dashboard. No cmd.exe or shell command composition.
        $p=Start-Process -FilePath $Plan.Tool -WorkingDirectory $Plan.Work -ArgumentList $Plan.Options -WindowStyle Normal -PassThru
        try {$p.WaitForExit();return $p.ExitCode} finally {$p.Dispose()}
    }
    function Open-StudioTerminal {
        param([Parameter(Mandatory)]$Seat,[Parameter(Mandatory)][ValidateSet('SSH','SFTP')][string]$Kind,
              [Parameter(Mandatory)][string]$Confirmation,$Approval=$null)
        if ($Confirmation -cne "$Kind $($Seat.Host)") {throw 'Check the terminal and physical seat label.'}
        $plan=New-StudioPlan $Seat $Kind
        $outcome='failed'
        try {
            if ($Approval -and ($Approval.Authority[$Seat.Host] -cne $Approval.Ticket -or [datetime]::UtcNow -ge $Approval.Expires)){throw 'Terminal approval cancelled or expired.'}
            $code=Start-StudioInteractive $plan
            $outcome="exit-$code"
            if ($code -ne 0) {throw 'The terminal disconnected. Check addresses and identity, then reconnect.'}
        } finally {Close-StudioPlan $plan $outcome}
    }
    function Get-StudioRdp($Seat) {Invoke-StudioRequest $Seat RdpCheck ''}
    function Open-StudioRdp($Seat,[string]$Thumbprint,$Approval=$null) {
        $proof=Get-StudioRdp $Seat
        if ($proof.Thumbprint -cne $Thumbprint) {throw 'Station certificate changed. Verify it locally.'}
        & $Field {
            param($row,$auth)
            Invoke-StudioLocked {
                $entry=Get-CurrentSeat (Read-Roster) $row
                if ($auth -and ($auth.Authority[$row.Host] -cne $auth.Ticket -or [datetime]::UtcNow -ge $auth.Expires)){throw 'Remote Desktop approval cancelled or expired.'}
                Write-TerminalEvent $entry.Host RDP requested
                Start-Process -FilePath "$env:SystemRoot\System32\mstsc.exe" -ArgumentList "/v:$($entry.Address) /prompt /public" -WindowStyle Normal
            }
        } $Seat $Approval
    }
    Export-ModuleMember -Function Get-StudioRoutes,Invoke-StudioAction,Open-StudioTerminal,Get-StudioRdp,Open-StudioRdp
}
