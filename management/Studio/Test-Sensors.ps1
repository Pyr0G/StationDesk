#Requires -Version 5.1
# Synthetic logs and local fixtures only. No account, WMI, game or network access.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Sensors.ps1"
function Expect([bool]$Condition,[string]$Label) {
    if (!$Condition) {throw "FAIL $Label"}
    "PASS $Label"
}

$head='Application,ProcessID,SwapChainAddress,CPUStartQPC,MsBetweenPresents'
$rows=@(
    for ($i=1;$i -le 240;$i++) {
        "cs2.exe,1832,0xF5,$(400000+$i*500),5.0"
        "cs2.exe,1832,0x55,$(400000+$i*500),NA"
    }
    'cs2.exe,1832,0x01,555000,9.5'
    'cs2.exe,1832,0x01,550000,9.5'
    'cs2.exe,1832,0xF5,555000,NaN'
    'cs2.exe,1832,0xF5,520000,-1'
    'cs2.exe,1832,0xF5,616000,111'
    'cs2.exe,1832,0xF5,556000,broken,record'
    'cs2.exe,1950,0xF5,555000,15'
    'other.exe,1832,0xF5,555000,15'
)
$pids=@{'1832'=@{Name='CS2';Process='cs2'}}
$sample=[pscustomobject]@{Header=$head;Delimiter=[char]44;Rows=$rows}
$start=[datetime]'2026-12-23 09:00:05'
$thermal=[pscustomobject]@{Header='Date;Time;"Clock, misc";"CPU Package [C]";CPU Package [C];GPU Temperature [C]';Delimiter=[char]59
    Rows=@('23.12.2026;09:00:00,512;0;58,3;66,2;90,1')}
$original=[Threading.Thread]::CurrentThread.CurrentCulture
try {
    foreach ($loc in 'pl-PL','en-US') {
        [Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo($loc)
        $result=Get-StudioFrames $sample $pids 600000 100000
        Expect ($result.FrameGame -eq 'CS2' -and $result.FrameSamples -eq 240 -and $result.Fps -eq 200 -and
                $result.FrameMs -eq 5 -and $result.FrameP99Ms -eq 5) "$loc single live PID and swap chain"
        Expect ((Get-StudioHWiNFO $thermal $start) -eq 66.2) "$loc sensor columns with quotes, duplicate names and decimal commas"
    }
} finally {[Threading.Thread]::CurrentThread.CurrentCulture=$original}
Expect ($null -eq (Get-StudioFrames $sample $pids 1800000 100000)) 'ignore stale frames'
Expect ($null -eq (Get-StudioFrames $sample @{} 600000 100000)) 'ignore closed game'
Expect ($null -eq (Get-StudioHWiNFO $thermal $start.AddSeconds(25))) 'ignore stale CPU temperature'
foreach ($clock in '9:46:0.772','9:46:2.7','09:46:09.000','9:46:8') {
    $sampleTime=[datetime]'2026-12-26 09:46:10'
    $hw=[pscustomobject]@{Header='Date,Time,"CPU Package [C]","CPU Package [C]"';Delimiter=[char]44
        Rows=@("26.12.2026,$clock,47,48")}
    Expect ((Get-StudioHWiNFO $hw $sampleTime) -eq 48 -and
        $null -eq (Get-StudioHWiNFO $hw $sampleTime.AddSeconds(16))) "HWiNFO minute boundary $clock and expiry"
}
$hw.Rows=@('26.12.2026,9:1:0.012,47,48')
Expect ((Get-StudioHWiNFO $hw ([datetime]'2026-12-26 09:01:02')) -eq 48) 'HWiNFO unpadded minutes and seconds'
$hw.Rows=@('26.12.2026,9:0:60.012,47,48')
Expect ($null -eq (Get-StudioHWiNFO $hw ([datetime]'2026-12-26 09:01:02'))) 'HWiNFO rejects invalid seconds'
$thermal.Rows=@('23.12.2026;09:00:00,512;0;0;-273;90,1')
Expect ($null -eq (Get-StudioHWiNFO $thermal $start)) 'no GPU or ACPI substitution'
& {
    $log=[pscustomobject]@{Header='Date;Time;CPU [#0]: Intel|CPU Package [C];GPU Global Temperature [C];GPU Core Load [%];GPU Hot Spot Temperature [C]'
        Delimiter=[char]59;Rows=@('23.12.2026;09:00:00;66,2;47,8;0;92')}
    $raw=Get-StudioHWiNFO $log $start -All
    Expect ($raw.CpuTempC -eq 66.2 -and $raw.TempC -eq 47.8 -and $raw.Gpu -eq 0) 'Intel package, Arc GPU and true zero load'
    $data=[ordered]@{Gpu=74;GpuSource='NVIDIA SMI';TempC=$null;CpuTempC=$null}
    Add-StudioSensorValues $data $raw HWiNFO $false
    Expect ($data.CpuTempC -eq 66.2 -and $data.CpuTempSource -eq 'HWiNFO' -and $null -eq $data.TempC) 'hybrid system rejects ambiguous GPU values'
    Add-StudioSensorValues $data $raw HWiNFO $true
    Expect ($data.Gpu -eq 74 -and $data.GpuSource -eq 'NVIDIA SMI' -and $data.TempC -eq 47.8 -and
        $data.TempSource -eq 'HWiNFO') 'sensor fallbacks only fill missing fields'
    $log.Header+=';GPU Temperature [C]'
    $log.Rows=@('23.12.2026;09:00:00;66,2;47,8;105;92;60')
    $raw=Get-StudioHWiNFO $log $start -All
    Expect ($null -eq $raw.TempC -and $null -eq $raw.Gpu -and $raw.CpuTempC -eq 66.2) 'ambiguous temperatures and out-of-range load'
}
$qpc=[Diagnostics.Stopwatch]::GetTimestamp()
$tick=[long]([Diagnostics.Stopwatch]::Frequency/100)
$v2rows=@(for ($i=0;$i -lt 100;$i++) {
    $dt=if ($i -eq 99) {'90,0'} elseif ($i -eq 98) {'35,0'} else {'10,0'}
    "cs2.exe;1832;0xAA;$($qpc-($tick*(100-$i)));$dt"
})
$v2=[pscustomobject]@{Header='Application;ProcessID;SwapChainAddress;CPUStartQPC;FrameTime';Delimiter=[char]59;Rows=$v2rows}
$result=Get-StudioFrames $v2 $pids $qpc ([Diagnostics.Stopwatch]::Frequency)
Expect ($result.FrameP99Ms -eq 35 -and $result.FrameMs -eq 11.05 -and $result.Fps -eq 90.5) 'v2, nearest-rank P99 and reciprocal of mean frame time'
$small=[pscustomobject]@{Header=$v2.Header;Delimiter=[char]59;Rows=$v2rows[0..39]}
$result=Get-StudioFrames $small $pids $qpc ([Diagnostics.Stopwatch]::Frequency)
Expect ($result.FrameSamples -eq 40 -and $null -eq $result.FrameP99Ms) 'no P99 from fewer than 100 frames'

& {
    # Keep one row per QPC tick, separate swap chains, and cap the live window.
    $probe=[pscustomobject]@{Header=$head;Delimiter=[char]44;Rows=@()}
    foreach ($n in 9,10,99,100,300) {
        $probe.Rows=@(
            for ($i=0;$i -lt $n;$i++) {
                $dt=if ($i -lt $n-240) {25} else {4}
                "cs2.exe,1832,0xF5,$(400000+$i*500),$dt"
            }
            "cs2.exe,1832,0xF5,$(400000+($n-1)*500),4"
            'cs2.exe,1832,0x55,551000,100'
        )
        $reading=Get-StudioFrames $probe $pids 600000 100000
        if ($n -lt 10) {
            Expect ($null -eq $reading) 'nine distinct frames cannot produce FPS'
        } else {
            Expect ($reading.FrameSamples -eq [math]::Min(240,$n) -and $reading.FrameMs -eq 4 -and
                $reading.Fps -eq 250 -and $(if ($n -ge 100) {$reading.FrameP99Ms -eq 4} else {$null -eq $reading.FrameP99Ms})) "live sample thresholds at $n frames"
        }
    }
}

# Runtime sensor and seat inputs must be on C: even when the checkout is on D:.
$fixtureRoot=[IO.Path]::GetTempPath().TrimEnd('\')
if (!(Test-StudioSensorPath $fixtureRoot -Folder)) {throw 'Use a local temporary directory on C: for the sensor fixtures.'}
$csvFile=Join-Path $fixtureRoot ('sensors-'+[guid]::NewGuid().ToString('N')+'.csv')
$writer=[IO.File]::Open($csvFile,'CreateNew','Write','ReadWrite')
try {
    $lines=$head+"<NL>"+(('other.exe,1950,0xB,240,1.0'+"<NL>")*9800)+($rows -join "<NL>")+"<NL>cs2.exe,18"
    $bytes=[Text.Encoding]::UTF8.GetBytes($lines.Replace('<NL>',[Environment]::NewLine))
    $writer.Write($bytes,0,$bytes.Length)
    $writer.Flush()
    $tail=Read-StudioSensorCsv $csvFile
    $metrics=Get-StudioFrames $tail $pids 600000 100000
    Expect ($tail.Rows.Count -lt 9700 -and $tail.Rows[-1].Trim() -eq $rows[-1] -and $metrics.FrameSamples -eq 240) 'bounded tail while writer is active, incomplete row ignored'
} finally {
    $writer.Dispose()
    Remove-Item -LiteralPath $csvFile -Force
}

$mockKey=[pscustomobject]@{Values=@{pid=404;ActiveUser=12345}}
$mockKey | Add-Member -MemberType ScriptMethod -Name GetValueKind -Value {param($Name) 'DWord'}
$mockKey | Add-Member -MemberType ScriptMethod -Name GetValue -Value {param($Name) $this.Values[$Name]}
Expect ((Get-StudioSteamIndicator $mockKey @(777)) -eq 'Running') 'stale Steam registry PID cannot confirm an account'
Expect ((Get-StudioSteamIndicator $mockKey @(404)) -eq 'Account active') 'Steam active account marker'
$mockKey.Values.ActiveUser=0
Expect ((Get-StudioSteamIndicator $mockKey @(404)) -eq 'Sign-in required') 'Steam signed-out signal'

& {
    $baseId=76561197960265728L
    $seatFile=Join-Path $fixtureRoot ('test-seats-'+[guid]::NewGuid().ToString('N')+'.csv')
    $header="Seat,PublicProfileURL`r`n"
    $url='https://steamcommunity.com/profiles/'+($baseId+12345L)
    $list=$header+"PC-01,$url/`r`nPC-02,$($baseId+4294967294L)`r`nPC-03,`r`n"
    $cases=@(
        "${header}PC-01,$url`r`nPC-02,$url/"
        "${header}PC-01,$url`r`nPC-01,"
        "${header}PC-00,"
        "${header}PC-11,$url"
        "${header}PC-01,$baseId"
        "${header}PC-01,$($baseId+4294967296L)"
        "${header}PC-01,http://steamcommunity.com/profiles/$($baseId+1)"
        "${header}PC-01,https://steamcommunity.com/id/name"
        "${header}PC-01,$url,extra"
        "Seat,Password`nPC-01,"
    )
    $rejected=0
    foreach ($case in $cases) {try {$null=ConvertFrom-StudioSteamSeats $case} catch {$rejected++}}
    Expect ($cases.Count -eq $rejected) 'reject duplicate, invalid, non-public and unexpected seat data'
    $quoted=ConvertFrom-StudioSteamSeats ('"Seat","PublicProfileURL"'+"`r`n"+'"PC-01","'+$url+'"')
    Expect ($quoted['PC-01'] -eq 12345L) 'quoted CSV and exact 64-bit arithmetic'
    function Get-StudioSteamSignal($Apps,[long]$Expected) {
        if (!$Apps.ContainsKey('steam')) {return 'Closed'}
        Get-StudioSteamIndicator $mockKey $Apps.steam $Expected
    }
    $steam=@{steam=@(404)}
    try {
        [IO.File]::WriteAllText($seatFile,$list,[Text.Encoding]::UTF8)
        $validated=Test-StudioSteamSeats -Path $seatFile
        Expect ($validated.Assigned -eq 2 -and $validated.Unassigned -eq 8) 'optional blank and sparse assignments'
        $mockKey.Values.ActiveUser=12345
        $ok=Get-StudioSteamSeat $steam PC-01 $seatFile
        $wrong=Get-StudioSteamSeat $steam PC-02 $seatFile
        Expect ($ok.Signal -eq 'Account active' -and $ok.Check.Status -eq 'PASS' -and
            $wrong.Signal -eq 'Account mismatch' -and $wrong.Check.Status -eq 'FAIL') 'active Steam account compared with this physical seat'
        Expect ((@($ok,$wrong) | ConvertTo-Json -Depth 4 -Compress) -notmatch '12345|76561|4294967294|/profiles/') 'seat checks return no account identifiers'
        $mockKey.Values.ActiveUser=-2
        Expect ((Get-StudioSteamSeat $steam PC-02 $seatFile).Check.Status -eq 'PASS') 'unsigned DWORD interpretation'
        Expect ((Get-StudioSteamSeat @{steam=@(777)} PC-02 $seatFile).Check.Status -eq 'REVIEW') 'stale PID cannot confirm a seat'
        $mockKey.Values.ActiveUser=0
        Expect ((Get-StudioSteamSeat $steam PC-01 $seatFile).Check.Status -eq 'REVIEW' -and
            (Get-StudioSteamSeat @{} PC-01 $seatFile).Check.Status -eq 'REVIEW') 'signed out or closed assigned account requires review'
        Expect ((Get-StudioSteamSeat $steam PC-01 $seatFile).Assignment -ceq 'Signed out' -and
            (Get-StudioSteamSeat @{} PC-01 $seatFile).Assignment -ceq 'Steam closed') 'A closed launcher is distinct from logout'
        Expect ((Get-StudioSteamSeat @{} PC-03 $seatFile).Check.Detail -match 'No event account' -and
            (Get-StudioSteamSeat @{} PC-15 $seatFile).Check.Detail -match 'No event account' -and
            (Get-StudioSteamSeat @{} PC-04 $seatFile).Check.Status -eq 'REVIEW') 'explicit blank, extra seat and missing row'
        [IO.File]::WriteAllText($seatFile,$cases[0])
        Expect ((Get-StudioSteamSeat $steam PC-01 $seatFile).Check.Status -eq 'REVIEW') 'invalid assignments cannot pass a seat check'
    } finally {Remove-Item -LiteralPath $seatFile -Force}
}

$fixture=@{Broken=$false;Warnings=$false}
. "$PSScriptRoot\..\Field\Notifications.ps1"
$policy=[pscustomobject]@{EnableLUA=1;ConsentPromptBehaviorUser=3;PromptOnSecureDesktop=1}
$script:policyReads=0
function Get-ItemProperty($LiteralPath,$Name) {
    if ($LiteralPath -ne 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -or
        $Name.Count -ne 3) {throw 'Unexpected policy query'}
    $script:policyReads++
    if ($fixture.Broken) {throw 'fixture provider private detail'}
    $policy
}
function Get-StudioPlayerSid {'S-1-5-21-1-2-3-1001'}
function Read-FieldNoticeValue($Sid,$Item) {
    if ($Sid -ne 'S-1-5-21-1-2-3-1001' -or $fixture.Broken) {throw 'fixture provider private detail'}
    if ($fixture.Warnings -and $Item.Name -eq 'ToastEnabled') {return '-'}
    [string]$Item.Value
}
function Write-FieldNoticeValue {throw 'No writes allowed'}
function Test-Path($LiteralPath) {
    if ($fixture.Broken -or $LiteralPath -notmatch 'Reboot(Pending|Required)$') {throw 'fixture provider private detail'}
    $fixture.Warnings -and $LiteralPath -like '*RebootPending'
}
function Read-StudioRecoveryInfo {if ($fixture.Broken) {throw 'fixture provider private detail'};!$fixture.Warnings}
function Get-StudioChromeVersion {if (!$fixture.Broken -and !$fixture.Warnings) {'123.4.5.6'}}
function Get-StudioLogCount($Log) {
    if ($fixture.Broken) {throw 'fixture provider private detail'}
    if (!$fixture.Warnings) {return 0}
    if ($Log -eq 'System') {return 2}
    if ($Log -eq 'OpenSSH/Admin') {return 50}
}
function Get-Process($Name,$ErrorAction) {
    foreach ($p in 'cs2','LibreHardwareMonitor','RiotClientServices') {[pscustomobject]@{ProcessName=$p;Id=1832}}
}
function Get-CimInstance($ClassName,$Filter,$Namespace,$Property,$OperationTimeoutSec,$ErrorAction) {
    if ($fixture.Broken) {throw 'fixture provider private detail'}
    switch ($ClassName) {
        Sensor {
            [pscustomobject]@{Identifier='/gpu/0/temperature/1';Name='CPU Package';Value=110}
            [pscustomobject]@{Identifier='/intelcpu/0/temperature/3';Name='CPU Package';Value=64.125}
        }
        Win32_VideoController {
            [pscustomobject]@{Name='Sample GPU';CurrentHorizontalResolution=1920;CurrentVerticalResolution=1080
                CurrentRefreshRate=if ($fixture.Warnings) {60} else {240};ConfigManagerErrorCode=0;DriverVersion='1.0'}
        }
        Win32_SystemDriver {if ($Filter -eq "Name='vgk'") {[pscustomobject]@{State='Running'}}}
        Win32_Service {
            if ($Filter -eq "Name='vgc'") {if (!$fixture.Warnings) {[pscustomobject]@{State='Running'}}}
            else {
                foreach ($service in 'sshd','MpsSvc','TermService','Schedule') {
                    [pscustomobject]@{Name=$service;State=if ($fixture.Warnings -and $service -eq 'sshd') {'Stopped'} else {'Running'}}
                }
            }
        }
        MSFT_NetAdapter {
            [pscustomobject]@{ReceiveLinkSpeed=2500000000;TransmitLinkSpeed=if ($fixture.Warnings) {100000000} else {2500000000}}
        }
        Win32_Tpm {[pscustomobject]@{SpecVersion='2.0,0,1.7'}}
        Win32_Processor {[pscustomobject]@{Name='Test CPU'}}
        Win32_ComputerSystem {[pscustomobject]@{TotalPhysicalMemory=32GB}}
        Win32_OperatingSystem {[pscustomobject]@{Version='10.0.26100';BuildNumber='26100'}}
        Win32_PnPEntity {if ($fixture.Warnings) {[pscustomobject]@{Name='Sample PCI';ConfigManagerErrorCode=28}}}
        default {throw 'Unexpected hardware query'}
    }
}
function Get-Volume($DriveLetter,$ErrorAction) {[pscustomobject]@{Size=1024GB;SizeRemaining=512GB;HealthStatus='Healthy'}}
function Confirm-SecureBootUEFI($ErrorAction) {return !$fixture.Warnings}
function Get-Tpm($ErrorAction) {[pscustomobject]@{TpmPresent=$true;TpmReady=!$fixture.Warnings}}
function Test-StudioGameFiles($Title) {return !($fixture.Warnings -and $Title -eq 'Fortnite')}
function Get-StudioImageMarker {return 'Test image'}
function Get-FrameState4 {'Not cached'}
function Get-StudioSteamSeat($Apps) {
    [pscustomobject]@{Signal='Closed';Check=(New-StudioSensorCheck 'Steam seat' PASS 'No event account assigned.')}
}
function Read-StudioSensorCsv($Path) {if ($Path -like '*PresentMon.csv') {return $v2}}
function Get-StudioGpuTelemetry($Card,$Cards) {
    [pscustomobject]@{Gpu=0;TempC=43.7;GpuSource='Windows GPU Engine';TempSource='Windows WDDM'}
}
$a=Get-StudioSensors
Expect ($a.Gpu -eq 0 -and $a.TempC -eq 43.7 -and $a.TempSource -eq 'Windows WDDM' -and
    !$a.PSObject.Properties['RenderCard'] -and !$a.PSObject.Properties['Cards']) 'numeric GPU metrics without adapter details'
Expect ($script:policyReads -eq 0) 'regular polling skips registry policy checks'
Expect ($a.FrameSamples -eq 100 -and $a.CpuTempC -eq 64.1 -and $a.CpuTempSource -eq 'LibreHardwareMonitor' -and
    $a.FrameGame -eq 'CS2' -and $a.GpuName -eq 'Sample GPU' -and $a.RefreshHz -eq 240 -and $a.Driver -eq '1.0') 'telemetry and WMI CPU source'
Expect ($a.SteamState -eq 'Closed' -and $a.Cs2State -eq 'Running' -and $a.RiotState -eq 'Running' -and
    $a.ValorantState -eq 'Files present' -and $a.VanguardState -eq 'Running' -and $a.Tpm -eq '2.0 ready' -and
    $a.SecureBoot -eq 'Enabled' -and $a.PSObject.Properties.Name -notcontains 'Diagnostics') 'separate game, launcher, firmware and service states'
$all=Get-StudioSensors -Diagnostics
Expect ($all.Diagnostics.Count -eq 25 -and !($all.Diagnostics | Where-Object Status -ne 'PASS')) 'healthy hardware, policy and operational diagnostics'
Expect (($all.Diagnostics | Where-Object Name -eq 'Ethernet link').Detail -like '*2500*' -and
    ($all.Diagnostics | Where-Object Name -eq 'Google Chrome').Detail -like '*123.4.5.6*') '2.5 GbE link and Chrome version'
& {
    # Exercise the actual process map and Get-StudioSensors across title changes.
    # Only the process list, launcher sign-in and protected CSV reads are synthetic.
    $capture=@{Game='';Current=$null;Previous=$null;Reads=0}
    function Get-FrameState4 {'Automatic / active'}
    function Get-StationData4 {'C:\fixture\Sensors'}
    function Get-FrameRecord4 {[pscustomobject]@{At=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()}}
    function Get-Process($Name,$ErrorAction) {
        $appId=11000
        foreach ($app in 'steam','EpicGamesLauncher','RiotClientServices','VALORANT',$capture.Game) {
            $appId++
            if ($app -and $app -in $Name) {[pscustomobject]@{ProcessName=$app;Id=$appId}}
        }
    }
    function Get-StudioSteamSeat($Apps) {
        $signal=if ($Apps.ContainsKey('steam')) {'Running'} else {'Closed'}
        [pscustomobject]@{Signal=$signal;Assignment='Unknown';Version='';Hash=''}
    }
    function Read-StudioSensorCsv($Path) {
        if ($Path -ceq 'C:\fixture\Sensors\Automatic\Current.csv') {$capture.Reads++;return $capture.Current}
        if ($Path -ceq 'C:\fixture\Sensors\Automatic\Previous.csv') {$capture.Reads++;return $capture.Previous}
    }
    $idle=Get-StudioSensors
    Expect ($idle.SteamState -eq 'Running' -and $idle.EpicState -eq 'Running' -and $idle.RiotState -eq 'Running' -and
        $idle.Cs2State -eq 'Files present' -and $idle.FortniteState -eq 'Files present' -and $idle.ValorantState -eq 'Files present' -and
        $null -eq $idle.Fps -and !$capture.Reads) 'launchers and VALORANT bootstrap alone supply no frame data'
    $filter=Get-FrameArguments4 ('a'*32) -Continuous
    $games=[ordered]@{CS2='cs2';Fortnite='FortniteClient-Win64-Shipping';VALORANT='VALORANT-Win64-Shipping'}
    foreach ($title in $games.Keys) {
        $capture.Game=$games[$title]
        $exe=$capture.Game+'.exe'
        $now=[Diagnostics.Stopwatch]::GetTimestamp()
        $records=@(for ($i=0;$i -lt 100;$i++) {
            $stamp=$now-$tick*(100-$i)
            $dt=if ($i -eq 99) {50} elseif ($i -eq 98) {24} else {8}
            "$exe,11005,0xFA,$stamp,$dt,45"
            if ($i -lt 50) {"$exe,11005,0xFB,$stamp,120,45"}
            "$exe,11002,0xFA,$stamp,33,45"
            "RiotClientServices.exe,11005,0xFC,$stamp,90,45"
        })
        $capture.Current=[pscustomobject]@{Header=$head+',MsBetweenAppStart';Delimiter=[char]44;Rows=$records}
        $live=Get-StudioSensors
        $key=$title+'State'
        Expect ($filter.Contains("--process_name $exe ") -and $live.$key -eq 'Running' -and
            $live.FrameGame -ceq $title -and $live.FrameSamples -eq 100 -and $live.FrameMs -eq 8.58 -and
            $live.FrameP99Ms -eq 24 -and $live.Fps -eq 116.6) "$title filter, PID, busiest swap chain, FPS, mean and p99"
        $capture.Previous=$capture.Current
        $capture.Current=[pscustomobject]@{Header=$head+',MsBetweenAppStart';Delimiter=[char]44;Rows=$records[0..7]}
        $rotated=Get-StudioSensors
        Expect ($rotated.FrameGame -ceq $title -and $rotated.FrameSamples -eq 100) "$title reads the previous chunk while the new chunk fills"
        $capture.Game=if ($title -eq 'CS2') {$games.Fortnite} else {$games.CS2}
        $changed=Get-StudioSensors
        Expect ($null -eq $changed.Fps -and $null -eq $changed.FrameMs -and $null -eq $changed.FrameP99Ms -and
            !$changed.FrameSamples -and $null -eq $changed.FrameGame) "$title samples cleared after a game switch with a reused PID"
    }
}
$fixture.Warnings=$true
$policy.EnableLUA=0
$warnings=Get-StudioSensors -Diagnostics
Expect ($warnings.VanguardState -eq 'Incomplete' -and $warnings.FortniteState -eq 'Not detected' -and
    @($warnings.Diagnostics | Where-Object Status -eq 'REVIEW').Count -eq 12 -and
    @($warnings.Diagnostics | Where-Object Status -eq 'FAIL').Count -eq 3) 'firmware, refresh, drivers, Vanguard, policy and incomplete installation'
Expect (($warnings.Diagnostics | Where-Object Name -eq UAC).Status -eq 'FAIL' -and
    ($warnings.Diagnostics | Where-Object Name -eq 'User notifications').Detail -like '4 of 5*') 'disabled UAC and missing notification value'
Expect (($warnings.Diagnostics | Where-Object Name -eq 'Ethernet link').Detail -like '*100.*' -and
    ($warnings.Diagnostics | Where-Object Name -eq 'Station services').Detail -like '*sshd*' -and
    ($warnings.Diagnostics | Where-Object Name -eq 'Restart pending').Status -eq 'REVIEW' -and
    ($warnings.Diagnostics | Where-Object Name -eq 'Windows RE').Status -eq 'REVIEW') 'link downgrade, stopped SSH, servicing reboot and missing recovery location'
Expect (($warnings.Diagnostics | Where-Object Name -eq 'Windows critical events').Detail -like '2 in System*' -and
    ($warnings.Diagnostics | Where-Object Name -eq 'SSH errors and critical events').Detail -like '50+ in OpenSSH/Admin*') 'recent log counts and cap'
$policy.EnableLUA=1
$policy.ConsentPromptBehaviorUser=0
Expect (@(Get-StudioPolicyChecks)[0].Status -eq 'FAIL') 'elevation denied for standard users'
$policy.ConsentPromptBehaviorUser=1
Expect (@(Get-StudioPolicyChecks)[0].Status -eq 'PASS') 'secure credential prompt'
$policy.PromptOnSecureDesktop=0
Expect (@(Get-StudioPolicyChecks)[0].Status -eq 'REVIEW') 'secure desktop disabled'
$policy.PromptOnSecureDesktop='1'
Expect (@(Get-StudioPolicyChecks)[0].Status -eq 'REVIEW') 'unexpected registry type'
$fixture.Broken=$true
$fixture.Warnings=$false
$broken=Get-StudioSensors -Diagnostics
$json=$broken | ConvertTo-Json -Depth 5 -Compress
Expect ($json -cmatch '"Cs2State"' -and $json -cmatch '"ValorantState"') 'telemetry key casing'
Expect ($broken.Diagnostics.Count -eq 25 -and $null -eq $broken.CpuTempC -and $broken.Tpm -eq 'Unknown' -and
    $broken.VanguardState -eq 'Unknown' -and $broken.GpuName -eq 'Unknown' -and
    ($broken.Diagnostics | Where-Object Name -eq UAC).Status -eq 'REVIEW' -and
    ($broken.Diagnostics | Where-Object Name -eq 'User notifications').Status -eq 'REVIEW' -and
    $json -notmatch 'fixture provider|1832|ProcessID|ActiveUser|[Ss]id"|S-1-5-21') 'provider errors isolated and private state omitted'
