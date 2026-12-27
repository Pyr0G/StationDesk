#requires -Version 5.1
# Disposable local fixtures only. No live agent, SSH requests, terminals, ICMP, TCP or RDP.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Transport.ps1"
$fieldModule=(Get-Command Get-FieldEvent).Module
$transport=(Get-Command Invoke-StudioAction).Module
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name='transport4-'+[guid]::NewGuid().ToString('N')
$fixture=[IO.Path]::Combine($temp,$name)
$null=New-Item -ItemType Directory -Path $fixture
function Check([bool]$Condition,[string]$Label) {if (!$Condition) {throw "FAIL $Label"}; "PASS $Label"}
function Reject([scriptblock]$Probe,[string]$Label,[string]$Expected) {
    try {& $Probe | Out-Null} catch {
        if ($_.Exception.Message -notlike $Expected) {throw}
        "PASS rejected $Label"; return
    }
    throw "Accepted unexpected $Label"
}
try {
    & $fieldModule {
        param($dir)
        $script:RootDir=$dir
        $script:EventDir=Join-Path $dir Event
        $script:FixtureLock='Local\StationDesk-Fixture-'+[guid]::NewGuid().ToString('N')
        function script:Get-SetupMutexName {return $script:FixtureLock}
        function script:Assert-PrivatePath([string]$Path) {Assert-PlainPath $Path}
        function script:Assert-ProtectedKey([string]$Path) {
            if ($Path -cne (Join-Path $EventDir 'operator_ed25519')) {throw 'Expected test key.'}
        }
        function script:Test-Client {return $true}
        function script:Test-Agent {return $true}
        function script:Test-AgentIdentity($Fingerprint) {return ($Fingerprint -ceq (Get-EventFingerprint))}
        $script:wired=[pscustomobject]@{Type='Ethernet';Address='10.1.1.10'}
        $script:wifi=[pscustomobject]@{Type='Wireless80211';Address='10.1.1.20'}
        $script:adapters=@($wifi,$wired)
        function script:Get-OperatorAdapters {return $script:adapters}
        function script:Get-LocalEndpoints {return @{Addresses=@('10.1.1.10','10.1.1.20');Macs=@('002233445566')}}
        function script:Start-Process {throw 'Unexpected external application.'}
        $null=[IO.Directory]::CreateDirectory($EventDir)
        function MakeKey([byte]$v) {
            'ssh-ed25519 '+[Convert]::ToBase64String(([Convert]::FromBase64String('AAAAC3NzaC1lZDI1NTE5AAAAIA==')+[byte[]](,$v*32)))
        }
        [IO.File]::WriteAllText((Join-Path $EventDir 'operator_ed25519.pub'),((MakeKey 13)+' StationDesk'))
        $one=[pscustomobject]@{Host='PC-01';Group='A';Address='10.1.1.101';Mac='00-00-11-22-33-01';HostKey=MakeKey 15;Admin='administrator'}
        Save-Roster ([pscustomobject]@{OperatorIP='10.1.1.10'; OperatorWifiIP='10.1.1.20'; ServerEndpoint='10.1.1.10:27015'; Seats=@($one)}) $EventDir
    } $fixture
    & $transport {
        $script:history=[Collections.Generic.List[object]]::new()
        $script:mode='normal'
        $script:status='{"Host":"PC-01","Ok":true,"Session":"User","Delayed":true,"Detail":"Read","Cpu":9.2,"Gpu":112,"Fps":222,"FrameMs":4.51,"SteamState":"Account active","Launchers":"Steam, Epic","Games":"CS2","GameInfo":{"Preset":"Ready","Updates":[{"Name":"CS2","Detail":"Update available","Status":"REVIEW"}]},"Diagnostics":[{"Name":"SSH","Status":"PASS","Detail":"OK"}]}'
        # Replace both network constructors, leaving the timing and fallback logic intact.
        $script:probes=[Collections.Generic.List[string]]::new()
        $script:echoReplies=1,2,3
        $script:tcpReply='Connected'
        function script:New-StudioEcho {
            $echo=[pscustomobject]@{Log=$script:probes;Replies=$script:echoReplies;Index=0}
            $echo | Add-Member ScriptMethod Send {
                param($ip,$timeout)
                $this.Log.Add("echo $ip $timeout")
                $ms=$this.Replies[$this.Index++]
                if ($ms -eq 'error') {throw 'Local ICMP error'}
                if ($ms -eq 'timeout') {return @{Status='TimedOut'}}
                if ($ms -eq 'other') {return @{Status='Success';Address=[ipaddress]'10.1.1.102';RoundtripTime=99}}
                return @{Status='Success';Address=$ip;RoundtripTime=$ms}
            }
            $echo | Add-Member ScriptMethod Dispose {$this.Log.Add('dispose')}
            return $echo
        }
        function script:New-StudioSshProbe([Net.IPEndPoint]$LocalEndpoint) {
            $script:probes.Add("bind $LocalEndpoint")
            if ($script:tcpReply -eq 'BindError') {throw 'Interface unavailable'}
            $client=[pscustomobject]@{Log=$script:probes;Reply=$script:tcpReply}
            $client | Add-Member ScriptMethod ConnectAsync {
                param($ip,$port)
                $this.Log.Add("connect $ip $port")
                return $this
            }
            $client | Add-Member ScriptMethod Wait {
                param($timeout)
                $this.Log.Add("wait $timeout")
                if ($this.Reply -eq 'Refused') {throw 'Connection refused'}
                return ($this.Reply -eq 'Connected')
            }
            $client | Add-Member ScriptMethod Close {$this.Log.Add('close')}
            return $client
        }
        function script:Invoke-StudioSsh($Plan,$Command) {
            $script:history.Add([pscustomobject]@{Plan=$Plan;Command=$Command})
            $tokens=$errors=$null
            $null=[Management.Automation.Language.Parser]::ParseInput($Command,[ref]$tokens,[ref]$errors)
            if ($errors) {throw $errors[0]}
            if (![IO.File]::Exists($Plan.File) -or [IO.File]::ReadAllText($Plan.File) -cnotmatch '^pc-01,10\.1\.1\.101 ssh-ed25519 ') {throw 'Bad pin.'}
            foreach ($value in @('HostKeyAlias=pc-01','StrictHostKeyChecking=yes','ForwardAgent=no','BatchMode=yes',
                                 'IdentitiesOnly=yes','operator_ed25519.pub',' -T 10.1.1.101',"BindAddress=$($Plan.Route.Address) ")) {
                if (!$Plan.Options.Contains($value)) {throw "Missing SSH setting $value"}
            }
            $output=$script:status
            switch ($script:mode) {
                'joined' {$output=ConvertTo-Json -Compress -InputObject @{Host=$Plan.Host;Ok=$true;Detail="CS2 connected to $($Plan.ServerEndpoint)."}}
                'otherServer' {$output='{"Host":"PC-01","Ok":true,"Detail":"CS2 connected to 172.31.22.19:27016."}'}
                'handoff' {$output='{"Host":"PC-01","Ok":true,"Detail":"Join sent to Steam for 172.31.22.19:27015. Verify arrival in CS2."}'}
                'joinTimeout' {throw 'Station response timed out. Check the seat before retrying.'}
                'maintenance' {
                    $output='{"Host":"PC-01","Ok":true,"Detail":"Simulation","Maintenance":[{"Name":"Selected revision","Status":"Reviewed","Detail":"a0000000-0000-0000-0000-000000000001.5"}]}'
                }
                'offline' {return @{Code=255;Out='';Err='ssh: connect to host 10.1.1.101 port 22: Connection refused'}}
                'fallback' {if ($Plan.Route.ConnectionType -eq 'Ethernet') {
                    return @{Code=255;Out='';Err='ssh: connect to host 10.1.1.101 port 22: Connection timed out'}
                }}
                'greeting' {return @{Code=255;Out='';Err=('Connection timed out during banner exchange'+[char]10+'Connection to 10.1.1.101 port 22 timed out')}}
                'reset' {return @{Code=255;Out='';Err='Connection reset by 10.1.1.101 port 22'}}
                'partial' {return @{Code=255;Out='{"Host":"PC-01","Ok":true';Err='ssh: connect to host 10.1.1.101 port 22: Connection timed out'}}
                'pin' {return @{Code=255;Out='';Err='Host key verification failed.'}}
                'login' {return @{Code=255;Out='';Err='Permission denied (publickey).'}}
                'legacy' {$output='Legacy'+[char]10+'True'+[char]10+'{"Host":"PC-01","Ok":true,"Session":"User","Detail":"OK"}'}
                'mismatch' {$output=$output.Replace('PC-01','PC-02')}
                'refused' {$output='{"Host":"PC-01","Ok":false,"Detail":"Complete sign-in first."}'}
                'rdp' {$output='B'*40}
            }
            return @{Code=0;Out=$output;Err=''}
        }
        function script:Start-StudioInteractive($Plan) {$script:terminal=$Plan; return 0}
    }
    $snapshot=Get-FieldEvent
    $seat=$snapshot.Seats[0]
    Check ($seat.Host -ceq 'PC-01' -and $snapshot.KeyLoaded) 'verified roster'
    $usb=Join-Path $temp ('sd-export-'+[guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $usb
    try {
        $export=Export-FieldSetup $usb $snapshot.Fingerprint -StationDeskClient
        $ini=[IO.File]::ReadAllLines("$export\Event.ini")
        $guide=[IO.File]::ReadAllText("$export\Enroll.txt")
        Check ($ini.Count -eq 3 -and $ini[2] -ceq 'OperatorWifiIP=10.1.1.20' -and $guide.Contains($snapshot.Fingerprint) -and
            $guide.Contains('Set up, enroll and verify') -and $guide.Contains('StationDesk Client') -and
            $guide.Contains($snapshot.ServerEndpoint) -and $guide.Contains($snapshot.OperatorIP) -and
            $guide.Contains($snapshot.OperatorWifiIP) -and $guide -notmatch 'StationDesk Field|Station[.]cmd|12-Management') 'public setup instructions match both 4.1 apps and current event'
        $names=@(Get-ChildItem -LiteralPath $export -Force)
        Check ($names.Count -eq 3 -and !@($names|Where-Object {$_.PSIsContainer -or $_.Name -cnotin 'Event.ini','Enroll.txt','operator_ed25519.pub'}).Count) 'no private enrollment material'
        Reject {Export-FieldSetup $usb 'unrelated' -StationDeskClient} 'stale event export' '*Event changed*'
    } finally {
        $tmpUsb=Get-Item -LiteralPath $usb -Force
        if ($tmpUsb.FullName -cne $usb -or $tmpUsb.Parent.FullName.TrimEnd('\') -ine $temp.TrimEnd('\') -or
            $tmpUsb.Name -cnotmatch '^sd-export-[0-9a-f]{32}\z' -or ($tmpUsb.Attributes -band [IO.FileAttributes]::ReparsePoint)){
            throw 'Unexpected public export test location.'
        }
        Remove-Item -LiteralPath $tmpUsb.FullName -Recurse -Force
    }
    $routes=@(Get-StudioRoutes)
    Check ($routes.Count -eq 2 -and $routes[0].ConnectionType -eq 'Ethernet') 'reverse enumeration still prefers Ethernet'
    Check (& $transport {
        (Get-StudioTimeoutMs Diagnostics) -eq 65000 -and (Get-StudioTimeoutMs Readiness) -eq 65000 -and
        (Get-StudioTimeoutMs CheckUpdates) -eq 65000 -and (Get-StudioTimeoutMs Status) -eq 35000
    }) 'deep diagnostics allow additional time for hardware and recovery checks'
    Check (& $transport {
        (Get-StudioTimeoutMs Join) -eq 150000 -and (Get-StudioTimeoutMs Launch) -eq 35000
    }) 'cold CS2 Join allows time for connection verification without delaying a normal launch'
    & $fieldModule {$script:adapters=@()}
    Check (@(Get-StudioRoutes).Count -eq 0) 'no adapters reports no routes'
    Reject {Invoke-StudioAction $seat Status} 'no active adapters' '*reserved route*'
    Check ((& $transport {$history.Count}) -eq 0) 'no external request without a reserved adapter'
    & $fieldModule {$script:adapters=@($wired,$wifi)}
    $status=Invoke-StudioAction $seat Status
    Check ($status.Ok -and $status.SourceIP -eq '10.1.1.10' -and $null -eq $status.Gpu -and $status.Cpu -eq 9.2 -and
        $status.FrameMs -eq 4.51 -and $status.SteamState -ceq 'Account active' -and $status.PingMs -eq 2 -and $status.LossPct -eq 0 -and
        $status.LatencySource -ceq 'ICMP') 'status and sensor validation'
    $echoLog=('echo 10.1.1.101 300,'*3)+'dispose'
    Check ((& $transport {$probes -join ','}) -ceq $echoLog) 'three bounded ICMP probes without a second SSH connection'
    function Read-StartupFixture([string]$Fields,[switch]$Legacy) {
        $json='{"Host":"PC-01","Ok":true,"Session":"User",'+$Fields+'}'
        if ($Legacy) {$json='Legacy'+[char]10+'False'+[char]10+$json}
        & $transport {
            param($raw)
            $plan=@{Host='PC-01';Action='Status';Address='10.1.1.101';Route=@{ConnectionType='Ethernet';Address='10.1.1.10'}}
            ConvertFrom-StudioReply $plan $raw
        } $json
    }
    $older=Read-StartupFixture '"Delayed":false'
    $sensors=Read-StartupFixture '"Delayed":false,"Gpu":0,"GpuSource":"Windows GPU Engine","TempC":47,"TempSource":"Intel IGCL","CpuTempC":56,"CpuTempSource":"Core Temp"'
    Check ($sensors.GpuSource -ceq 'Windows GPU Engine' -and $sensors.TempSource -ceq 'Intel IGCL' -and
        $sensors.CpuTempSource -ceq 'Core Temp' -and $null -eq $older.GpuSource) 'known sensor providers and earlier clients'
    $wddm=Read-StartupFixture '"Delayed":false,"Gpu":50,"GpuSource":"Windows WDDM","TempC":47,"TempSource":"Windows WDDM"'
    Check ($wddm.TempSource -ceq 'Windows WDDM' -and $null -eq $wddm.GpuSource) 'WDDM temperature source is specific to GPU temperature'
    $invalid=Read-StartupFixture '"Delayed":false,"Gpu":155,"GpuSource":"NVIDIA SMI","TempC":60,"TempSource":"other","CpuTempC":40,"CpuTempSource":"NVIDIA SMI"'
    Check ($null -eq $invalid.GpuSource -and $null -eq $invalid.TempSource -and $null -eq $invalid.CpuTempSource) 'hide unknown sources and sources without a valid measurement'
    Reject {Read-StartupFixture ('"Delayed":false,"GpuSource":"'+('x'*41)+'"')} 'oversized sensor provider' '*Invalid GpuSource*'
    & $transport {$probes.Clear();$script:echoReplies=0,'timeout',5}
    $partial=Read-StartupFixture '"Delayed":false,"PingMs":80,"LossPct":100,"LatencySource":"TCP 22"'
    Check ($partial.LatencySource -ceq 'ICMP' -and $partial.PingMs -eq 2.5 -and $partial.LossPct -eq 33.3 -and
        (& $transport {$probes -join ','}) -ceq $echoLog) 'partial ICMP averages replies only and ignores station-supplied network fields'
    & $transport {$script:echoReplies=0,'other','timeout'}
    $fast=Read-StartupFixture '"Delayed":false'
    Check ($fast.LatencySource -ceq 'ICMP' -and $fast.PingMs -eq 0 -and $fast.LossPct -eq 66.7) 'sub-millisecond reply remains valid and unrelated echo does not count'
    & $transport {$script:echoReplies=5,'error','timeout'}
    $interrupted=Read-StartupFixture '"Delayed":false'
    Check ($interrupted.LatencySource -ceq 'ICMP' -and $interrupted.PingMs -eq 5 -and $null -eq $interrupted.LossPct) 'local ICMP error preserves prior reply without inventing loss'
    & $transport {$script:echoReplies=@('error');$probes.Clear()}
    $tcp=Read-StartupFixture '"Delayed":false'
    Check ($tcp.Ok -and $tcp.LatencySource -ceq 'TCP 22' -and $null -ne $tcp.PingMs -and $tcp.PingMs -ge 0 -and
        $null -eq $tcp.LossPct -and (& $transport {$probes -join ','}) -ceq 'echo 10.1.1.101 300,dispose,bind 10.1.1.10:0,connect 10.1.1.101 22,wait 300,close') 'ICMP failure falls back to one source-bound TCP handshake'
    foreach ($fault in 'BindError','Refused','Timeout') {
        & $transport {param($kind) $script:echoReplies='timeout','timeout','timeout';$script:tcpReply=$kind;$probes.Clear()} $fault
        $noProbe=Read-StartupFixture '"Delayed":false'
        $wire=$noProbe | ConvertTo-Json -Compress
        $expected=$echoLog+',bind 10.1.1.10:0'
        if ($fault -ne 'BindError') {$expected+=',connect 10.1.1.101 22,wait 300,close'}
        Check ($noProbe.Ok -and $wire -cmatch '"PingMs":null,"LossPct":null,"LatencySource":null' -and
            (& $transport {$probes -join ','}) -ceq $expected) "no false 100 percent loss or zero latency for TCP $fault"
    }
    & $transport {$script:tcpReply='Connected';$script:echoReplies=1,2,3}
    $strict=Read-StartupFixture '"Delayed":false,"Flexible":false'
    $flex=Read-StartupFixture '"Delayed":false,"Flexible":true,"SteamState":"Account active","Assignment":"Player account"'
    Check ($null -eq $older.Flexible -and $strict.Flexible -is [bool] -and !$strict.Flexible -and $flex.Flexible -and $flex.Assignment -ceq 'Player account') 'Flexible mode capability and player status'
    Reject {Read-StartupFixture '"Delayed":false,"Flexible":"false"'} 'non-boolean seat mode' 'Invalid Flexible mode flag.'
    Reject {Read-StartupFixture '"Delayed":false,"Flexible":false,"SteamState":"Account active","Assignment":"Player account"'} 'personal account on strict seat' 'Unexpected player account status.'
    Reject {Read-StartupFixture '"Delayed":false,"Flexible":true,"SteamState":"Closed","Assignment":"Player account"'} 'closed Steam reported as active player' 'Unexpected player account status.'
    Check ($status.Delayed -and $null -eq $status.SshStartup -and $false -eq $older.Delayed -and $null -eq $older.SshStartup) 'older client startup flags remain unqualified'
    $v3=Read-StartupFixture '"SshStartup":"Automatic"' -Legacy
    Check ($v3.Legacy -and $false -eq $v3.Delayed -and $null -eq $v3.SshStartup) 'legacy startup uses only the original flag'
    $delayed=Read-StartupFixture '"Delayed":true,"SshStartup":"Delayed automatic"'
    Check ($delayed.Delayed -and $delayed.SshStartup -ceq 'Delayed automatic') 'delayed automatic startup'
    foreach ($mode in 'Automatic','Not automatic','Unknown') {
        $reading=Read-StartupFixture ('"Delayed":false,"SshStartup":"'+$mode+'"')
        Check ($false -eq $reading.Delayed -and $reading.SshStartup -ceq $mode) "SSH startup mode $mode"
    }
    foreach ($badMode in '"Delayed":false,"SshStartup":"Delayed automatic"','"Delayed":true,"SshStartup":"Automatic"',
        '"Delayed":false,"SshStartup":"Other"','"SshStartup":"Automatic"') {
        Reject {Read-StartupFixture $badMode} 'invalid or inconsistent startup mode' 'Invalid SSH startup response.'
    }
    # A missing pipeline object and a null property compare equal but serialize differently in Windows PowerShell.
    $serialized=$status|ConvertTo-Json -Depth 6 -Compress
    Check ($serialized -cmatch '"Gpu":null' -and $serialized -cmatch '"CpuTempC":null' -and
        $serialized -cmatch '"FrameSamples":null' -and $serialized -cmatch '"UptimeSec":null') 'unavailable or rejected readings are JSON null'
    $sample=& $fieldModule {
        $reading=[pscustomobject]@{A=$true;B='2';C=0;D=1.5;E=@{};F=[double]::NaN}
        $r=[ordered]@{}
        foreach ($k in 'A','B','C','D','E','F','G'){$r[$k]=Get-FieldReading $reading $k 10 -Whole}
        [pscustomobject]$r|ConvertTo-Json -Compress
    }
    Check ($sample -ceq '{"A":null,"B":null,"C":0,"D":null,"E":null,"F":null,"G":null}') 'explicit null preserves numeric zero'
    $v='1B'*32
    $null=Invoke-StudioAction $seat Pause -Approval @{ExpectedClient=$v;ExpectedBoot='1798100100'}
    $wire=& $transport {$history[-1].Command}
    Check ($wire.Contains($v) -and $wire.Contains('StationDesk\SHA256SUMS.txt') -and $wire.Contains('1798100100') -and
        $wire.IndexOf($v) -lt $wire.IndexOf('Endpoint.ps1')) 'approved client and boot rechecked at the destination before a change'
    Reject {Invoke-StudioAction $seat Pause -Approval @{ExpectedClient='not a digest'}} 'malformed package approval' '*package approval*'
    $diag=Invoke-StudioAction $seat Readiness
    Check ($diag.Diagnostics[0].Status -ceq 'PASS' -and $diag.GameInfo.Updates[0].Name -ceq 'CS2') 'diagnostics and game info'
    $revision='a0000000-0000-0000-0000-000000000001.5'
    Reject {Invoke-StudioAction $seat ScanWindows} 'empty maintenance envelope' '*maintenance report*'
    Reject {Invoke-StudioAction $seat ScanWindows $revision} 'unexpected scan parameter' '*Unexpected action parameter*'
    Reject {Invoke-StudioAction $seat InstallWindows ($revision+';other')} 'invalid update identity' '*Invalid update identity*'
    & $transport {$script:mode='maintenance'}
    foreach($a in 'Hardware','ScanWindows'){
        Check ((Invoke-StudioAction $seat $a).Maintenance.Count -eq 1) "$a maintenance transport"
    }
    $pilot=Invoke-StudioAction $seat InstallWindows $revision
    $wire=& $transport {$history[-1].Command}
    Check ($pilot.Ok -and $wire.Contains([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($revision))) -and !$wire.Contains($revision)) 'exact update identity encoded'
    Reject {Invoke-StudioAction $seat InstallWindows ($revision.Replace('.5','.6'))} 'wrong installation response' '*identity mismatch*'
    & $transport {$script:mode='offline';$history.Clear()}
    Reject {Invoke-StudioAction $seat InstallWindows $revision} 'installation on unreachable station' '*unreachable*'
    Check ((& $transport {$history.Count}) -eq 1) 'no replay of Windows installation'
    & $transport {$script:mode='normal'}
    & $fieldModule {$script:adapters=@($wifi)}
    Check ((Invoke-StudioAction $seat Status).SourceIP -eq '10.1.1.20') 'unplug Ethernet'
    & $fieldModule {$script:adapters=@([pscustomobject]@{Type='Wireless80211';Address='10.1.1.9'})}
    Reject {Invoke-StudioAction $seat Status} 'unregistered Wi-Fi' '*reserved route*'
    & $fieldModule {$script:adapters=@($wired,$wifi)}
    & $transport {$script:mode='fallback';$script:history.Clear();$probes.Clear();$script:echoReplies='timeout','timeout','timeout'}
    $status=Invoke-StudioAction $seat Status
    Check ($status.ConnectionType -eq 'Wi-Fi' -and (& $transport {$history.Count}) -eq 2) 'one timed-out read retries on alternate'
    Check ($status.LatencySource -ceq 'TCP 22' -and $null -ne $status.PingMs -and $null -eq $status.LossPct -and
        (& $transport {$probes -join ','}) -ceq ($echoLog+',bind 10.1.1.20:0,connect 10.1.1.101 22,wait 300,close')) 'filtered ICMP uses only the successful Wi-Fi SSH route'
    & $transport {$script:echoReplies=1,2,3;$probes.Clear()}
    $message='Hello $x; Test "OK" '+[char]322
    $null=Invoke-StudioAction $seat Message -Message $message
    $call=& $transport {$history[-1]}
    Check ((& $transport {$probes.Count}) -eq 0) 'message delivery does not trigger a network probe'
    Check ($call.Plan.Route.Address -eq '10.1.1.20' -and !$call.Command.Contains('Hello') -and
        $call.Command.Contains([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($message)))) 'fallback used on next request, message encoded'
    & $transport {[AppDomain]::CurrentDomain.SetData($history[0].Plan.Cache,$null);$script:mode='offline';$history.Clear()}
    foreach ($action in 'Launch','Join','Restart','Shutdown','Pause','OpenSteam','Apply','Restore','UpdateCS2') {
        $approval=if ($action -in 'Apply','Restore'){@{PresetStamp='A'*64}}else{$null}
        Reject {Invoke-StudioAction $seat $action -Approval $approval} "$action failure" '*unreachable*'
    }
    Check ((& $transport {$history.Count}) -eq 9) 'no mutation replay'
    Check ((& $transport {@($history | Where-Object Command -cmatch ' -PresetStamp A{64}; exit').Count}) -eq 2) 'approval pins travel only with preset edits'
    Reject {Invoke-StudioAction $seat Apply} 'absent preset approval' '*preset*'
    Reject {Invoke-StudioAction $seat RollbackPreset -Approval @{PresetStamp='invalid'}} 'invalid preset approval' '*preset*'
    Check ((& $transport {$history.Count}) -eq 9) 'no unapproved preset edits'
    # A connection timeout before delivery differs from a reset, a missing SSH
    # greeting or a partial response. Never replay a command or accept a stale result.
    foreach($fault in 'greeting','reset','partial'){
        & $transport {param($kind) $script:mode=$kind;$history.Clear()} $fault
        $expected='SSH operation failed. Verify the station locally before retrying.'
        Reject {Invoke-StudioAction $seat Status} "$fault during status" $expected
        Reject {Invoke-StudioAction $seat Message -Message $message} "$fault during notice" $expected
        Reject {Invoke-StudioAction $seat InstallWindows $revision} "$fault during update" $expected
        & $transport {$script:mode='normal'}
        $again=Invoke-StudioAction $seat Status
        $sequence=& $transport {($history|ForEach-Object {$_.Plan.Action}) -join ','}
        Check ($sequence -ceq 'Status,Message,InstallWindows,Status' -and $again.Ok -and
            $again.Host -ceq $seat.Host -and $again.ConnectionType -ceq 'Ethernet') "fresh poll after $fault without replay"
    }
    & $transport {$script:mode='pin';$history.Clear();$probes.Clear()}
    Reject {Invoke-StudioAction $seat Status} 'pin failure' '*host key*'
    & $transport {$script:mode='login'}
    Reject {Invoke-StudioAction $seat Status} 'login failure' '*authentication*'
    & $transport {$script:mode='mismatch'}
    Reject {Invoke-StudioAction $seat Status} 'unexpected station' '*identity*'
    Check ((& $transport {$history.Count}) -eq 3) 'no retry for identity or authentication errors'
    Check ((& $transport {$probes.Count}) -eq 0) 'no network measurement after failed identity or authentication checks'
    & $transport {$script:mode='legacy'}
    & $fieldModule {
        $script:original=Read-Roster
        $wiredOnly=Read-Roster
        $wiredOnly.PSObject.Properties.Remove('OperatorWifiIP')
        Save-Roster $wiredOnly $EventDir
    }
    $routes=@(Get-StudioRoutes)
    Check ($routes.Count -eq 1 -and $routes[0].ConnectionType -eq 'Ethernet') 'legacy single-address roster ignores unrelated Wi-Fi'
    $oldStatus=Invoke-StudioAction $seat Status
    Check ($oldStatus.Legacy -and $oldStatus.SourceIP -eq '10.1.1.10' -and !$oldStatus.Diagnostics.Count) 'v3 wired status'
    $legacy=Invoke-StudioAction $seat Diagnostics
    Check ($legacy.Legacy -and $legacy.Delayed -and $legacy.Diagnostics[0].Status -ceq 'REVIEW') 'v3 fallback keeps diagnostics unverified'
    & $fieldModule {$script:adapters=@($wifi)}
    Reject {Invoke-StudioAction $seat Status} 'v3 unregistered adapter after cable removal' '*reserved route*'
    & $fieldModule {$script:adapters=@($wired);Save-Roster $script:original $EventDir}
    & $transport {$script:mode='offline';$history.Clear()}
    Reject {Invoke-StudioAction $seat Readiness} 'wired route down without alternate' '*no alternate*'
    Check ((& $transport {$history.Count}) -eq 1) 'unreachable single route cannot replay'
    & $fieldModule {$script:adapters=@($wired,$wifi)}
    & $transport {$script:mode='refused'}
    $failed=Invoke-StudioAction $seat Launch
    Check (!$failed.Ok -and $failed.Detail -ceq 'Complete sign-in first.') 'station refusal detail'
    & $transport {$script:mode='rdp'}
    Check ((Get-StudioRdp $seat).Thumbprint -ceq ('B'*40)) 'pinned RDP preflight'
    Reject {Open-StudioRdp $seat ('A'*40)} 'changed certificate' '*certificate changed*'
    Reject {Open-StudioTerminal $seat SFTP 'SSH PC-01'} 'terminal mismatch' '*seat label*'
    Open-StudioTerminal $seat SFTP 'SFTP PC-01'
    Check (& $transport {$terminal.Work.EndsWith('\Transfers') -and $terminal.Options.Contains('UserKnownHostsFile=../Event/verified-')}) 'SFTP isolated transfer folder'
    Open-StudioTerminal $seat SSH 'SSH PC-01'
    Check (& $transport {$terminal.Options.Contains(' -t 10.1.1.101')}) 'interactive SSH terminal'
    Reject {Invoke-StudioAction $seat 'LaunchFortnite'} 'unsupported launch' '*'
    Reject {Invoke-StudioAction $seat 'LaunchValorant'} 'unsupported launch' '*'
    Reject {Invoke-StudioAction $seat Message ('a'*501)} 'message length' '*500*'
    # Exercise the actual editor under the same disposable setup module and mutex as the transport.
    & {
        . "$PSScriptRoot\Worker.ps1"
        . "$PSScriptRoot\Endpoint.ps1"
        if ((Get-Command Get-FieldEvent).Module -ne $fieldModule -or
            (& $fieldModule {$EventDir}) -cne "$fixture\Event") {throw 'Expected only the fixture roster.'}
        $change=@{Action='SaveEndpoint';Fingerprint=$snapshot.Fingerprint;Previous=$snapshot.ServerEndpoint;Endpoint=''}
        $null=Invoke-ServerSetup $change
        $updated=Get-FieldEvent
        Check (!$updated.ServerEndpoint -and $updated.Seats[0].Fingerprint -ceq $seat.Fingerprint -and
            $updated.OperatorWifiIP -ceq $snapshot.OperatorWifiIP) 'disable Join preserves trusted seats and network'
        Reject {Invoke-StudioAction $seat Join} 'disabled Join' '*disabled*'
        Reject {Invoke-ServerSetup $change} 'stale endpoint edit' '*changed*'
        $change.Previous=''
        $change.Fingerprint='different'
        Reject {Invoke-ServerSetup $change} 'wrong event edit' '*changed*'
        $change.Fingerprint=$snapshot.Fingerprint
        foreach ($invalid in '10.1.1.101:27015','10.1.1.10:0','10.1.1.10:65536','8.8.8.8:27015','10.1.1.10:80;exit',('10.1.1.10:80'+[char]10)) {
            $change.Endpoint=$invalid
            Reject {Invoke-ServerSetup $change} 'invalid event endpoint' '*'
            $encoded=[Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($invalid))
            Reject {Get-StudioJoinTarget $encoded $seat.Address} 'invalid client target' '*'
        }
        $change.Endpoint='172.31.22.19:27015'
        $null=Invoke-ServerSetup $change
        Check ((Get-FieldEvent).ServerEndpoint -ceq $change.Endpoint) 'enable Join on existing event'
        & $transport {$script:mode='normal';$history.Clear()}
        Reject {Invoke-StudioAction $seat Join $snapshot.ServerEndpoint} 'stale join after edit' '*changed*'
        Check ((& $transport {$history.Count}) -eq 0) 'stale destination blocked before SSH'
        & $transport {$script:mode='joined'}
        $arrival=Invoke-StudioAction $seat Join $change.Endpoint
        Check ($arrival.Ok -and $arrival.Detail -ceq "CS2 connected to $($change.Endpoint)." -and
            (& $transport {$history.Count}) -eq 1) 'exact CS2 connection to the approved address and port'
        $join=& $transport {$history[-1].Command}
        Check ($join -notmatch '12-Actions|172[.]31' -and $join -cmatch '-Action JoinEvent -ExpectedHost PC-01 -MessageBase64 ([a-zA-Z0-9+/=]+)' -and
            (Get-StudioJoinTarget $Matches[1] $seat.Address) -ceq $change.Endpoint) 'new Join targets the confirmed server without legacy fallback'
        foreach ($mode in 'otherServer','handoff','legacy'){
            & $transport {param($kind) $script:mode=$kind;$history.Clear()} $mode
            $unverified=Invoke-StudioAction $seat Join $change.Endpoint
            Check (!$unverified.Ok -and $unverified.Detail -like "*$($change.Endpoint) unconfirmed*" -and
                (& $transport {$history.Count}) -eq 1) "$mode cannot confirm a connection or cause a second Join"
        }
        & $transport {$script:mode='joinTimeout';$history.Clear()}
        Reject {Invoke-StudioAction $seat Join $change.Endpoint} 'timed-out Join' '*timed out*'
        Check ((& $transport {$history.Count}) -eq 1) 'no replay after waiting for the CS2 connection'
    }
    $seat.Fingerprint='changed'
    Reject {Invoke-StudioAction $seat Status} 'stale trusted row' '*identity differs*'
    Check (@(Get-ChildItem -LiteralPath "$fixture\Event" -Filter '*.host').Count -eq 0) 'pin cleanup'
    $audit=Get-Content -LiteralPath "$fixture\Audit\actions.jsonl" -Raw
    $changes=@($audit -split '\r?\n'|Where-Object {$_}|ForEach-Object {$_|ConvertFrom-Json}|Where-Object action -ceq 'SaveEndpoint')
    Check ($changes.Count -eq 4 -and $changes[0].outcome -cmatch '^reviewed [a-f0-9]{32} 10\.1\.1\.10:27015 -> disabled$' -and
        $changes[1].outcome -ceq ('verified '+$changes[0].outcome.Split(' ')[1]) -and $changes[2].outcome.EndsWith('disabled -> 172.31.22.19:27015') -and
        $changes[3].outcome -ceq ('verified '+$changes[2].outcome.Split(' ')[1])) 'endpoint edits audited in pairs after validation'
    Check ($audit.Contains('Message') -and !$audit.Contains('Hello')) 'action audit excludes message content'
} finally {
    $actual=Get-Item -LiteralPath $fixture -Force
    if ($actual.FullName -cne [IO.Path]::Combine($temp,$name) -or $actual.Name -cnotmatch '^transport4-[0-9a-f]{32}\z' -or
        ($actual.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected fixture path. Cleanup skipped.'}
    Remove-Item -LiteralPath $actual.FullName -Recurse -Force
}
