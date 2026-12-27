. "$PSScriptRoot\Reports.ps1"
$metrics=[ordered]@{
    Cpu=@('CPU load','%');Gpu=@('GPU load','%');CpuTempC=@('CPU temperature',' C');TempC=@('GPU temperature',' C')
    Fps=@('Frame rate',' FPS');FrameMs=@('Frame time',' ms');FrameP99Ms=@('Frame time p99',' ms')
    PingMs=@('Management latency',' ms');LossPct=@('ICMP loss','%');FreeRamGB=@('Free memory',' GB');FreeDiskGB=@('Disk space',' GB')
}
$limits=@{CpuTempC=90;TempC=85;FreeDiskGB=30;FreeRamGB=2;PingMs=45;LossPct=5;FrameP99Ms=30}
function ShowValue($n,$suffix='') {
    if($null -eq $n -or [string]$n -eq ''){return '--'}
    if ($n -is [array]) {return ($n -join ', ')}
    return "$n$suffix"
}
function Get-SteamSeatState4($row) {
    if (!$row){return '--'}
    if (Test-StaleMap4 $row){return 'Stale list'}
    if ($row.Assignment -ceq 'Unassigned'){return 'Player sign-in'}
    if ($row.Assignment -ceq 'Signed out' -and $row.SteamState -ceq 'Closed'){return 'Steam closed'}
    return ShowValue $row.Assignment
}
function Show-SteamSeat4($row) {
    # Keep the protocol and launch checks independent of the labels in both apps.
    $state=Get-SteamSeatState4 $row
    if ($state -ceq 'Matched'){return 'Event account'}
    if ($state -ceq 'Player account'){return 'Personal account'}
    return $state
}
function Test-ActiveSteamSeat4($row) {
    # Use the same eligibility check as the player session and local video settings.
    return Test-ActiveSeat4 @{
        Signal=$row.SteamState;Assignment=$row.Assignment;Flexible=$row.Flexible
        Version=$row.MapVersion;Hash=$row.MapHash
    }
}
function Get-Issues($row) {
    if(!$row.Ok){return [string]$row.Detail}
    if($row.Session -ne 'User'){'Player session unavailable'}
    if ($false -eq $row.Delayed -and !($row.PSObject.Properties['SshStartup'] -and $row.SshStartup -ceq 'Automatic')) {'SSH startup'}
    if ($row.Legacy){'Previous client'}
    if ($row.FrameCapture -in 'Interrupted','Failed','Provider changed','Check provider'){"Frame capture / $($row.FrameCapture)"}
    if ($row.ServiceState -and $row.ServiceState -ne 'Idle'){"Servicing / $($row.ServiceState)"}
    if ($row.RestartState -eq 'Pending'){'Windows restart pending. Check Windows Update before play.'}
    if ($row.ValorantState -eq 'Running' -and $row.VanguardState -ne 'Running'){
        'VALORANT is running without confirmed Vanguard protection. Check Riot Client.'
    }
    if ($row.SteamState -eq 'Sign-in required'){
        if ($row.Flexible){'Steam sign-in required / this PC''s event account or a personal account'}
        elseif ($row.Assignment -eq 'Signed out'){'Steam sign-in required / assigned account'}
        else {'Steam sign-in required'}
    }
    if ($row.SteamState -eq 'Account mismatch'){
        if ($row.Flexible){'Steam account belongs to another seat'}
        else {'Steam account differs from seat assignment'}
    }
    if ($row.Assignment -in 'Invalid map','Unknown'){"Steam assignment / $($row.Assignment)"}
    elseif ($row.Assignment -in 'Signed out','Steam closed' -and $row.SteamState -eq 'Closed'){'Steam closed / open to check assignment'}
    elseif ($row.Assignment -in 'Signed out','Steam closed' -and $row.SteamState -ne 'Sign-in required'){'Steam assignment / Unknown'}
    if (Test-StaleMap4 $row){'Steam assignment version differs from this event'}
    foreach($k in $limits.Keys){
        if($null -eq $row.$k){continue}
        $low=$k -in 'FreeRamGB','FreeDiskGB'
        if (($low -and $row.$k -lt $limits[$k]) -or (!$low -and $row.$k -ge $limits[$k])) {
            if ($k -eq 'LossPct' -and !$row.PingMs -and $row.LossPct -eq 100) {'ICMP unavailable';continue}
            "$($metrics[$k][0]) $($row.$k)$($metrics[$k][1])"
        }
    }
}
function Get-State($name) {
    $s=$ui.Status[$name]
    if (!$s){return 'Pending'}
    if (!$ui.Demo -and (!$ui.Times[$name] -or $ui.Times[$name] -gt (Get-Date) -or ((Get-Date)-$ui.Times[$name]).TotalSeconds -ge 120)){return 'Stale'}
    if (!$s.Ok){return 'Offline'}
    if (@(Get-Issues $s).Count){return 'Review'}
    return 'Online'
}
function Get-Tone($state) {
    switch($state) {
        {$_ -in 'Online','PASS','CURRENT','Ready','Running','Standby','Account active','Clear'} {return $good}
        {$_ -in 'FAIL','MISSING','Offline','Failed','Account mismatch'} {return $bad}
        {$_ -in 'REVIEW','PENDING','Stale','Incomplete','Stopped','Disabled','Service error','Unknown','Sign-in required'} {return $accent}
        default {return $muted}
    }
}
# Personal readiness preferences. Keep live health, command eligibility and the original reports independent.
$advisoryChecks4=@(
    'Processor and RAM','Device faults','Windows volume','Windows build','User notifications','Ethernet link',
    'Windows critical events','SSH errors and critical events','Windows RE','Google Chrome','Graphics and refresh','Vanguard','Image version',
    'Steam files','Epic files','Riot files','CS2 files','Fortnite files','VALORANT files','Steam sign-in'
)
$evidenceChecks4=@('Device faults','SSH errors and critical events','Windows critical events')
function Get-DiagnosticPreferences4($name) {
    $seat=Get-Seat4 $name
    $scope=if ($ui.Server) {"Server|$name|$($ui.Event.Fingerprint)|$($seat.Fingerprint)"} else {"Client|$name"}
    if (!$ui.CheckPreferences){$ui.CheckPreferences=@{}}
    $id="$($ui.Demo)|$scope"
    if ($ui.CheckPreferences[$id]) {return $ui.CheckPreferences[$id]}
    $prefs=@{Scope=$id;Items=@{};Path='';Problem=$false}
    if (!$ui.Demo) {
        try {
            $digest=Get-StudioGameHash ([Text.Encoding]::UTF8.GetBytes($scope))
            $prefs.Path="$(DataDir)\readiness-$digest.txt"
            if ([IO.File]::Exists($prefs.Path)) {
                $text=[Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $prefs.Path 4096))
                $lines=$text -split '\r?\n'
                if ($lines[0] -cne 'StationDesk-Readiness-1'){throw 'Invalid preference format.'}
                foreach ($line in $lines|Select-Object -Skip 1) {
                    $check,$token=$line -split '\|',2
                    if ($check -cnotin $advisoryChecks4 -or $prefs.Items.ContainsKey($check) -or
                        ($check -cin $evidenceChecks4 -and $token -cnotmatch '^[A-F0-9]{64}\z') -or
                        ($check -cnotin $evidenceChecks4 -and $token -cne 'REVIEW')){throw 'Invalid advisory.'}
                    $prefs.Items[$check]=$token
                }
            }
        } catch {$prefs.Problem=$true;$prefs.Items=@{}}
    }
    $ui.CheckPreferences[$id]=$prefs
    return $prefs
}
function Set-DiagnosticSuppression4($choice) {
    $name=$ui.Focus
    $prefs=Get-DiagnosticPreferences4 $name
    $check=$choice.Check
    if ($ui.Page -cne 'Diagnostics' -or !(Get-Seat4 $name) -or $choice.Scope -cne $prefs.Scope -or
        $check -cnotin $advisoryChecks4 -or $prefs.Problem){throw 'Refresh this station and review the diagnostic again.'}
    $next=$prefs.Items.Clone()
    if ($choice.Restore) {
        if ($next[$check] -cne $choice.Token) {throw 'The saved suppression changed. Refresh Diagnostics.'}
        $next.Remove($check)
        $verb='Restored'
    } else {
        $rows=@(Get-Checks $name|Where-Object Name -ceq $check)
        if ($rows.Count -ne 1 -or !$rows[0].Advisory -or $rows[0].Advisory -cne $choice.Token) {
            throw 'The check changed. Review the current result before suppressing it.'
        }
        $next[$check]=$rows[0].Advisory
        $verb='Suppressed'
    }
    if (!$ui.Demo) {
        $lines=@('StationDesk-Readiness-1';foreach($key in $next.Keys|Sort-Object){"$key|$($next[$key])"})
        Write-StudioGameBytes $prefs.Path ([Text.Encoding]::ASCII.GetBytes(($lines -join [Environment]::NewLine))) -Replace:([IO.File]::Exists($prefs.Path))
    }
    $prefs.Items=$next
    Log-Action "$name readiness" "$verb $check"
}
function New-DiagnosticReview4($name,$check,$detail) {
    # A new device or error code needs its own review. Persist no device names or raw evidence.
    $token=if ($check -cin $evidenceChecks4){Get-StudioGameHash ([Text.Encoding]::UTF8.GetBytes([string]$detail))}else{'REVIEW'}
    $prefs=Get-DiagnosticPreferences4 $name
    [pscustomobject]@{Name=$check;Status='REVIEW';Detail=$detail;Advisory=$token;Suppressed=($prefs.Items[$check] -ceq $token)}
}
function Get-Checks($name) {
    $s=$ui.Status[$name];$report=$ui.Reports[$name];$state=Get-State $name
    if ($state -in 'Pending','Offline','Stale') {
        [pscustomobject]@{Name='Connection';Status='FAIL';Detail="$state. $($s.Detail)"}
        return
    }
    $signedOut=$s.SteamState -ceq 'Sign-in required' -and $s.Assignment -cin 'Signed out','Unassigned'
    foreach ($issue in @(Get-Issues $s)) {
        if ($signedOut -and $issue -like 'Steam sign-in required*') {New-DiagnosticReview4 $name 'Steam sign-in' $issue}
        else {[pscustomobject]@{Name='Live status';Status='REVIEW';Detail=$issue}}
    }
    if (!$report -or (!$ui.Demo -and ((Get-Date)-$report.Time).TotalMinutes -gt 10)) {
        [pscustomobject]@{Name='Readiness';Status='REVIEW';Detail='Run a fresh readiness check.'}; return
    }
    if (!$report.Rows.Count) {[pscustomobject]@{Name='Diagnostics';Status='REVIEW';Detail='No checks reported.'}}
    if (!$signedOut -and $s.SteamState -and $s.SteamState -ne 'Account active' -and !$s.Games) {
        [pscustomobject]@{Name='Steam';Status='REVIEW';Detail='Verify the active account in the official Steam client before playing CS2.'}
    }
    foreach ($update in (Get-GameRows4 $name)) {
        if ($update.Status -in 'MISSING','PENDING','REVIEW') {
            [pscustomobject]@{Name="$($update.Name) update";Status='REVIEW';Detail=$update.Detail}
        }
    }
    foreach ($line in $report.Rows) {
        if ($line.Name -ceq 'Vanguard' -and $line.Status -cne 'FAIL' -and $report.LiveVanguard) {
            $line=$report.LiveVanguard
        }
        if ($line.Status -ceq 'REVIEW' -and $line.Name -cin $advisoryChecks4 -and $line.Name -cne 'Steam sign-in') {
            New-DiagnosticReview4 $name $line.Name $line.Detail
        } elseif ($signedOut -and $line.Name -ceq 'Steam seat' -and $line.Status -ceq 'REVIEW' -and
                  $line.Detail -cin 'Sign in to the assigned event account or a personal account in Steam.','Sign in to the assigned event account in Steam at the player PC.') {
            # The live sign-in entry already covers this same advisory.
            continue
        } else {[pscustomobject]@{Name=$line.Name;Status=$line.Status;Detail=$line.Detail}}
    }
}
function Readiness($name,$checks=@(Get-Checks $name)) {
    if($checks.Status -contains 'FAIL'){return 'FAIL'}
    if (!$checks.Count -or @($checks | Where-Object {$_.Status -ne 'PASS' -and !$_.Suppressed}).Count) {return 'REVIEW'}
    return 'PASS'
}
function DataDir {
    $path=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'StationDesk\Studio'
    $null=[IO.Directory]::CreateDirectory($path);return $path
}
function Log-Action($key,$value){
    $at=Get-Date
    if ($key -match '(?i)\bMessage\z' -and $value -notin 'Accepted','Refused','Failed'){$value='Organizer message. Content omitted.'}
    $item=[pscustomobject]@{At=$at.ToString('HH:mm:ss');AtUTC=$at.ToUniversalTime().ToString('o');Task=Protect-ReportText4 $key;Text=Protect-ReportText4 $value}
    $ui.Log=@($item)+@($ui.Log|Select-Object -First 149)
    if(!$ui.Demo){
        try {[IO.File]::AppendAllText("$(DataDir)\activity-$(Get-Date -Format yyyyMMdd).jsonl",($item|ConvertTo-Json -Compress)+[Environment]::NewLine)}
        catch {Notice 'Could not save local activity.' $bad}
    }
}
function Sample-File($seat) {
    $hash=[Security.Cryptography.SHA256]::Create()
    try {$tag=[BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes("$($seat.EventFingerprint)|$($seat.Fingerprint)|$($seat.Host)"))).Replace('-','').Substring(0,20)}
    finally {$hash.Dispose()}
    return "$(DataDir)\trend-$tag.jsonl"
}
# Windows PowerShell can serialize a command with no output as {}. Use explicit null
# for a missing sensor on both paths, including history saved by earlier releases.
$sampleMax4=@{Cpu=100;Gpu=100;CpuTempC=150;TempC=150;Fps=10000;FrameMs=10000;FrameP99Ms=10000
    PingMs=60000;LossPct=100;FreeRamGB=65536;FreeDiskGB=1048576}
function New-TrendPoint4($Data,[long]$Stamp) {
    $time=[datetime]::new($Stamp,[DateTimeKind]::Utc)
    $point=[ordered]@{At=$time.ToLocalTime().ToString('HH:mm:ss');Stamp=$Stamp}
    foreach ($k in $metrics.Keys){
        $point[$k]=$null
        $value=$Data.$k
        if ($value -isnot [int] -and $value -isnot [long] -and $value -isnot [double] -and
            $value -isnot [single] -and $value -isnot [decimal] -and $value -isnot [uint32] -and $value -isnot [uint64]){continue}
        $number=[double]$value
        if ([double]::IsNaN($number) -or [double]::IsInfinity($number) -or $number -lt 0 -or $number -gt $sampleMax4[$k]){continue}
        $point[$k]=$number
    }
    # Do not mix TCP connect times with echo round trips in the same chart.
    # Keep historical ICMP loss in old exports, without graphing it as TCP loss.
    $point.LatencySource=$null
    if ($null -ne $point.PingMs -and $Data.Ok -ne $false) {
        # Older records with a numeric ping predate the TCP fallback.
        if (!$Data.PSObject.Properties['LatencySource'] -or $Data.LatencySource -ceq 'ICMP') {$point.LatencySource='ICMP'}
        elseif ($Data.LatencySource -ceq 'TCP 22') {$point.LatencySource='TCP 22'}
    }
    if (!$point.LatencySource) {$point.PingMs=$null}
    if ($point.LatencySource -eq 'TCP 22') {$point.LossPct=$null}
    return [pscustomobject]$point
}
function Sample-Add($name,$data) {
    $now=[datetime]::UtcNow
    $point=New-TrendPoint4 $data $now.Ticks
    $list=$ui.History[$name]
    $prefix=''
    if (!$list) {
        $list=[Collections.Generic.Queue[object]]::new()
        if (!$ui.Demo) {
            $file=Sample-File ($ui.Seats|Where-Object Host -eq $name|Select-Object -First 1)
            $ui.Files[$name]=$file
            if (Test-Path -LiteralPath $file) {
                try {
                    $previous=$now.AddHours(-2).Ticks
                    $reader=[IO.File]::Open($file,'Open','Read','ReadWrite')
                    try {
                        if ($reader.Length){
                            $reader.Position=$reader.Length-1
                            if ($reader.ReadByte() -ne 10){$prefix=[Environment]::NewLine}
                        }
                    } finally {$reader.Dispose()}
                    foreach ($line in (Get-Content -LiteralPath $file -Tail 239 -ErrorAction Stop)){
                        if (!$line -or $line.Length -gt 4096 -or $line -notmatch '^\s*\{'){continue}
                        try {
                            $pt=ConvertFrom-Json -InputObject $line -ErrorAction Stop
                            if ($pt.Stamp -isnot [long] -or $pt.Stamp -le $previous -or $pt.Stamp -gt $now.Ticks){continue}
                            $list.Enqueue((New-TrendPoint4 $pt $pt.Stamp))
                            $previous=$pt.Stamp
                        } catch {continue}
                    }
                } catch {Notice 'Could not load previous telemetry.' $bad}
            }
        }
        $ui.History[$name]=$list
    }
    $list.Enqueue($point)
    while($list.Count -gt 240){$null=$list.Dequeue()}
    if(!$ui.Demo){
        try {
            $file=$ui.Files[$name]
            if ([IO.FileInfo]::new($file).Exists -and [IO.FileInfo]::new($file).Length -gt 2MB) {
                [IO.File]::WriteAllLines($file,[string[]]@($list.ToArray()|ForEach-Object {$_|ConvertTo-Json -Compress}))
            } else {[IO.File]::AppendAllText($file,$prefix+($point|ConvertTo-Json -Compress)+[Environment]::NewLine)}
        } catch {Notice 'Cannot save telemetry history.' $bad}
    }
}
function Get-History($name,$key,$count=60) {
    if ($ui.History[$name]) {
        $items=$ui.History[$name].ToArray()
        for ($i=[Math]::Max(0,($items.Count-$count));$i -lt $items.Count;$i++) {
            # Latency follows the current probe method. A TCP fallback leaves a
            # gap in the ICMP-only loss trace without hiding earlier replies.
            if ($key -eq 'PingMs' -and $items[$i].LatencySource -ne $items[-1].LatencySource) {$null;continue}
            if ($key -eq 'LossPct' -and $items[$i].LatencySource -cne 'ICMP') {$null;continue}
            $items[$i].$key
        }
    }
}
function Save-Reading($name,$data,$deep=$false) {
    $conflict=$data.VanguardState -eq 'Standby' -and $data.ValorantState -notin 'Files present','Not detected'
    if ($conflict) {$data.VanguardState='Unknown'}
    $old=Get-State $name
    $last=$ui.Status[$name]
    $restarted=$data.Ok -and $last.Ok -and (($data.BootId -and $last.BootId -and $last.BootId -cne $data.BootId) -or
        ($null -ne $data.UptimeSec -and $null -ne $last.UptimeSec -and [long]$data.UptimeSec+5 -lt [long]$last.UptimeSec))
    $updated=$data.Ok -and $last.Ok -and [string]$data.ClientBuild -cne [string]$last.ClientBuild
    if ($updated -or $restarted -or !$data.Ok -or $old -eq 'Stale'){
        Stop-Approval4 $name
        $ui.Reports.Remove($name);$ui.Infos.Remove($name);$ui.UpdateAt.Remove($name)
        $seat=Get-Seat4 $name
        if ($seat){
            $key=Get-MaintenanceKey4 $seat
            if ($ui.ExpiredService -isnot [hashtable]){$ui.ExpiredService=@{}}
            $same=$data.Ok -and $last.Ok -and !$restarted -and !$updated -and
                $data.BootId -cmatch '^[1-9][0-9]{9}\z' -and $last.BootId -ceq $data.BootId -and
                $data.ClientBuild -cmatch '^[A-F0-9]{64}\z'
            # Stale evidence can be exported only. Never return it to offer review or approvals.
            if ($same -and $old -eq 'Stale'){
                if ($ui.Servicing[$key]){$ui.ExpiredService[$key]=$ui.Servicing[$key]}
            } else {
                $ui.ExpiredService.Remove($key)
                foreach ($job in $ui.Jobs){
                    if ($job.O.Seat.Host -ceq $name -and $job.O.Action -cin 'Hardware','ScanWindows','ServiceHistory' -and !$job.O.ProgressPoll){
                        $job.O.DiscardSnapshot=$true
                    }
                }
            }
            $ui.Servicing.Remove($key)
        }
        if ($ui.Rollout -and $name -in $ui.Rollout.Names){$ui.Rollout=$null}
        if ($ui.PendingAction -and $name -in $ui.PendingAction.Names){$ui.PendingAction.Checked[$name]=$false}
        if ($updated){Log-Action "$name client changed" 'Protection restored. Verify the Client package and repeat readiness and hardware checks.'}
        if ($restarted){Log-Action "$name restarted" 'Protection restored. Recheck readiness, hardware and pending jobs before approving changes.'}
    }
    $ui.Times[$name]=Get-Date;$ui.Status[$name]=$data
    if($data.Ok){$ui.SuccessAt[$name]=$ui.Times[$name]}
    if ($data.ServiceState -and $data.ServiceState -notin 'Idle','Restart required'){Stop-Approval4 $name}
    if($deep -and $data.Ok){$ui.Reports[$name]=@{Time=Get-Date;Rows=@($data.Diagnostics|Where-Object {$_})}}
    # Vanguard can change between scans. Preserve the original report and its expiry.
    if ($data.Ok -and $ui.Reports[$name] -and (!$deep -or $conflict)) {
        $ui.Reports[$name].LiveVanguard=New-VanguardCheck4 $data.VanguardState
    }
    if ($data.GameInfo -and $data.Ok){Set-GameReading4 $name $data.GameInfo}
    elseif (!$data.Ok -or $deep){Set-GameReading4 $name $null}
    if(!$data.Ok -or $data.Games -or $old -eq 'Stale'){Stop-Approval4 $name}
    Sample-Add $name $data
    $now=Get-State $name
    $issues=@(Get-Issues $data) -join ' / '
    if (($old -ne $now -or $ui.Warnings[$name] -ne $issues) -and $issues) {
        Log-Action "$name $now" $issues;Notice "$name   $issues" (Get-Tone $now)
    }
    $ui.Warnings[$name]=$issues
}
function Assert-Eligible($names,$action) {
    if (!$names.Count){throw 'Select at least one station first.'}
    if (@($names | Sort-Object -Unique).Count -ne $names.Count){throw 'Duplicate recipients. Reselect the stations.'}
    foreach($n in $names){
        if ($n -cnotin @($ui.Seats|ForEach-Object Host) -or $ui.Status[$n].Host -cne $n -or (Get-State $n) -notin 'Online','Review'){throw "$n needs an authenticated status refresh."}
        $service=$ui.Status[$n].ServiceState
        if ($service -and $service -ne 'Idle' -and $action -notin 'Message','CheckUpdates','SSH','SFTP' -and
            !($service -eq 'Restart required' -and $action -in 'SetIdle','Restart')){throw "$n service state is $service. Review station history before continuing."}
        if ($action -notin 'SetIdle','Message','CheckUpdates','SSH','SFTP' -and !$ui.Idle[$n]) {throw "Set $n to idle first. Verify the player has finished."}
        if ($action -notin 'Message','CheckUpdates','SSH','SFTP' -and $ui.Status[$n].Games){throw "A game is running on $n."}
        if ($action -notin 'SetIdle','SSH','SFTP','RDP','Message','CheckUpdates' -and $ui.Status[$n].Protocol -cne '4.1'){
            throw "$n needs the updated client. Refresh after installation."
        }
        if ($action -notin 'Message','CheckUpdates','SSH','SFTP','RDP' -and [string]$ui.Status[$n].BootId -cnotmatch '^[1-9][0-9]{9}\z'){
            throw "$n needs an updated client with a verified Windows boot time. Refresh the station."
        }
        if ($action -in 'Launch','Join','ApplyVideo','RestoreVideo' -and ((Test-StaleMap4 $ui.Status[$n]) -or !(Test-ActiveSteamSeat4 $ui.Status[$n]))){
            throw "$n needs a verified Steam session. Check the seat assignment and sign in locally."
        }
    }
}
function New-Demo {
    $count=if($ui.Server){10}else{1}
    $ui.Event=[pscustomobject]@{Exists=$true;OperatorIP='192.0.2.10';OperatorWifiIP='192.0.2.11';Fingerprint='Preview only';ServerEndpoint='192.0.2.10:27015';KeyLoaded=$true}
    $ui.Route='Ethernet';$ui.Source='192.0.2.10'
    $ui.Seats=@(foreach($i in 1..$count) {
        $n='PC-{0:00}' -f $i
        $s=[pscustomobject]@{Host=$n;Group=$(if($i -le 5){'A'}else{'B'});Address="192.0.2.$(100+$i)";Mac=('02-00-00-01-00-{0:00}' -f $i);Fingerprint='Preview identity';EventFingerprint=$ui.Event.Fingerprint}
        $running=$i -in 1,2,4,5,6,9,10
        $data=[pscustomobject]@{
            Host=$n;Ok=$i -ne 8;Detail=$(if ($i -eq 8){'No response from the station.'}else{'Sample reading'})
            Cpu=20+$i*3;Gpu=48+$i*4;CpuTempC=55+$i;TempC=53+$i;FreeRamGB=32-$i;FreeDiskGB=521
            GpuSource='NVIDIA SMI';TempSource='NVIDIA SMI';CpuTempSource='HWiNFO';LatencySource='ICMP'
            PingMs=$(if ($i -eq 7){56}else{1.8});LossPct=0;UptimeSec=6810;BootId='1798121000';ServiceState='Idle';Delayed=$true;SshStartup='Delayed automatic'
            Fps=$(if($running){340-$i*6});FrameMs=3.1;FrameP99Ms=6.9;Session='User'
            Games=$(if($running){'CS2'});Launchers='Steam';SteamState='Account active';Assignment='Matched';MapVersion='1798128000';Protocol='4.1';PresetHash=('A'*64);Cs2State='Files present'
            FortniteState='Files present';ValorantState='Files present';VanguardState='Running';GpuName='GeForce RTX 4070 Ti SUPER'
            ImageVersion='Stage 18';ClientBuild=('41AB'*16);RefreshHz=240;ConnectionType='Ethernet';SourceIP='192.0.2.10';EpicState='Stopped';RiotState='Stopped'
            GameInfo=@{Preset='Applied';Backup='Available';Video='13 of 13 quality fields match';Updates=@(
                [pscustomobject]@{Name='CS2';Status='INSTALLED';Detail='Build 27459479. Use Check updates to compare with Valve.'}
                [pscustomobject]@{Name='Fortnite';Status='INSTALLED';Detail='Epic 44.10 build 61568780 registered. Needs local action. Confirm patches in Downloads.'}
                [pscustomobject]@{Name='VALORANT';Status='INSTALLED';Detail='Release 1234567890ABCDEF. Riot location registered. Needs local action. Check the patch and Vanguard in Riot Client.'}
            )};PresetDefault='StationDesk'
            Diagnostics=@(foreach($label in 'Secure Boot','TPM 2.0','Display mode','Network adapter','GPU driver','Storage','Game files','Vanguard','SSH delayed start','Remote Desktop') {
                [pscustomobject]@{Name=$label;Status='PASS';Detail='Sample check passed.'}
            })
        }
        if ($data.Ok) {
            1..59 | ForEach-Object {$data.Cpu=[int](33+$i*2+9*[math]::Sin(($_+$i)*0.3)+6*[math]::Cos(1.7*$_*$i));$data.Gpu=[int](58+17*[math]::Sin($_*0.2+$i)+6*[math]::Cos($_));Sample-Add $n $data}
        }
        Save-Reading $n $data $true
        $s
    })
    $ui.Selected=@('PC-01');$ui.Focus='PC-01';$ui.Last=Get-Date
    $ui.Local=@{Seat='PC-01';Enrolled=$true;Address='192.0.2.101';Fingerprint='Preview only';Mac=$ui.Seats[0].Mac;SteamStartup='Enabled';SshStartup='Delayed automatic';PresetDefault='Off';OperatorIP='192.0.2.10';OperatorWifiIP='192.0.2.11'}
}
