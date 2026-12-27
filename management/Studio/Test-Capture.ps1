#Requires -Version 5.1
param([string]$Source)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Sensors.ps1"
. "$PSScriptRoot\Receive.ps1"
function Require-Frame4($Pass,$Line){if(!$Pass){throw $Line}}
function Block-Frame4([scriptblock]$Body){try {&$Body|Out-Null}catch{return};throw 'Expected capture refusal.'}
function Start-Process {throw 'No live capture in fixtures.'}
function Register-ScheduledTask {throw 'No live tasks in fixtures.'}
function Assert-StudioGameActor {}
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('frame-test-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($fixture)
function Get-StationData4([string]$Child,[switch]$Create){return $fixture}
try {
    $id=[guid]::NewGuid().ToString('N')
    $args4=Get-FrameArguments4 $id
    Require-Frame4 (($args4 -split '--process_name').Count -eq 4 -and $args4.Contains('--timed 600 --terminate_after_timed') -and
        $args4.Contains('--qpc_time') -and $args4.Contains('--output_stdout') -and !$args4.Contains('--output_file') -and
        $args4.Contains("StationDesk_$id") -and !$args4.Contains('stop_existing')) 'Capture arguments'
    Require-Frame4 ((Get-FrameArguments4 $id -Stop) -ceq "--session_name StationDesk_$id --terminate_existing_session") 'Stop scope'
    Block-Frame4 {Get-FrameArguments4 ($id+' --captureall')}
    Require-Frame4 ((Get-FrameState4) -eq 'Not cached') 'No provider'
    Set-FrameRecord4 $fixture $id Starting
    Require-Frame4 ((Get-FrameRecord4 $fixture).Id -ceq $id) 'Capture ID'
    Set-FrameRecord4 $fixture $id Capturing
    Require-Frame4 ((Get-FrameRecord4 $fixture).State -ceq 'Capturing') 'Capture state'
    Set-FrameRecord4 $fixture 'bad' Capturing
    Block-Frame4 {Get-FrameRecord4 $fixture}
    [IO.File]::Delete("$fixture\capture.json")
    Block-Frame4 {New-SensorTransfer4 $fixture}
    $f="$fixture\transfer-$id.part"
    [IO.File]::WriteAllText($f,'{"Binary":"AA==","License":"AA=="}')
    $token="$id.$((Get-FileHash -LiteralPath $f).Hash).sensor"
    Block-Frame4 {Receive-StationFile4 CacheSensor $token $fixture}
    Require-Frame4 (![IO.File]::Exists($f)) 'Untrusted transfer discarded'
    'PASS Capture scope, duration, invalid ID, journal, missing provider and wrong binary rejection.'
    & {
        # Exercise the production pipe and file sharing under Windows PowerShell.
        # This child emits synthetic data only and waits for a successful live read.
        $child=@'
$ErrorActionPreference='Stop'
[Console]::Error.Write(('x'*131072))
[Console]::Out.WriteLine('Application,ProcessID,SwapChainAddress,TimeInQPC,MsBetweenPresents,CPUStartQPC,MsBetweenAppStart')
foreach ($i in 1..240) {
    $stamp=400000+$i*500
    [Console]::Out.WriteLine("cs2.exe,1832,0xF5,$stamp,5.0000,$stamp,5.0000")
}
[Console]::Out.Write('cs2.exe,1832,')
[Console]::Out.Flush()
$limit=[Diagnostics.Stopwatch]::StartNew()
while (![IO.File]::Exists('FIXTURE_DIR\read.ok')) {
    if ($limit.Elapsed.TotalSeconds -gt 12){exit 2}
    Start-Sleep -Milliseconds 50
}
[Console]::Out.WriteLine('0xF5,520500,5.0000,520500,5.0000')
'@
        $child=$child.Replace('FIXTURE_DIR',$fixture.Replace("'","''"))
        function Get-FrameArguments4 {
            '-NoLogo -NoProfile -NonInteractive -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
        }
        function Set-FrameRecord4($Root,$Id,$State) {
            try {
                Require-Frame4 ($State -ceq 'Capturing') 'Unexpected writer state'
                $limit=[Diagnostics.Stopwatch]::StartNew()
                do {
                    $log=Read-StudioSensorCsv "$Root\PresentMon.csv"
                    if ($log -and $log.Rows.Count -eq 240){break}
                    Start-Sleep -Milliseconds 50
                } while ($limit.Elapsed.TotalSeconds -lt 6)
                $reading=Get-StudioFrames $log @{'1832'=@{Name='CS2';Process='cs2'}} 600000 100000
                Require-Frame4 ($reading.FrameSamples -eq 240 -and $reading.Fps -eq 200 -and
                    $reading.FrameMs -eq 5 -and $reading.FrameP99Ms -eq 5) 'Live CSV sharing and frame parsing'
            } finally {[IO.File]::WriteAllText("$Root\read.ok",'OK')}
        }
        $engine=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        Write-FrameCapture4 $engine $id $fixture
        $log=Read-StudioSensorCsv "$fixture\PresentMon.csv"
        Require-Frame4 ($log.Rows.Count -eq 241) 'Final pipe drain'
        Block-Frame4 {Write-FrameCapture4 $engine $id $fixture}
        Require-Frame4 ((Read-StudioSensorCsv "$fixture\PresentMon.csv").Rows.Count -eq 241) 'Never overwrite existing log'
        'PASS Concurrent reader, incomplete row, stderr pressure, final drain and existing file protection.'
    }
    if ($Source){
        $packet=New-SensorTransfer4 (Resolve-Path -LiteralPath $Source).Path
        $token="$id.$($packet.Hash).sensor"
        foreach($i in 1,2){
            Write-StudioGameBytes $f $packet.Bytes
            $null=Receive-StationFile4 CacheSensor $token $fixture
            Require-Frame4 ((Get-FrameState4) -eq 'Ready' -and ![IO.File]::Exists($f)) 'Signed cache'
        }
        Set-FrameRecord4 $fixture $id Capturing
        Require-Frame4 ((Get-FrameState4) -like 'Capturing*') 'Capturing provider'
        $state=@{At=[DateTimeOffset]::UtcNow.AddMinutes(-11).ToUnixTimeSeconds();Id=$id;State='Capturing'}|ConvertTo-Json
        [IO.File]::WriteAllText("$fixture\capture.json",$state)
        Require-Frame4 ((Get-FrameState4) -eq 'Interrupted') 'Capture expiry'
        $spec=Get-FrameProvider4
        $folder="$fixture\Intel-$($spec.Version)"
        [IO.File]::AppendAllText("$folder\$($spec.Name)",'bad')
        Block-Frame4 {Confirm-FrameProvider4 $folder}
        Require-Frame4 ((Get-FrameState4) -eq 'Provider changed') 'Provider drift'
        'PASS Real signed Intel release, license, repeat delivery, interrupted capture and altered provider detection.'
    }
} finally {
    $item=Get-Item -LiteralPath $fixture
    if ($item.Parent.FullName.TrimEnd('\') -ine [IO.Path]::GetTempPath().TrimEnd('\') -or $item.Name -cnotmatch '^frame-test-[0-9a-f]{32}\z' -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid fixture folder.'}
    Remove-Item -LiteralPath $fixture -Recurse -Force
}
