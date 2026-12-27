#Requires -Version 5.1
# Exercise the packaged dashboard state model and its actual on-disk trend writer.
# No event keys, transport, driver, child process or live station access.
param([string]$AppRoot=$PSScriptRoot)
$ErrorActionPreference='Stop'
. "$AppRoot\App.ps1" -Role Server -Preview
function Assert-RoomHistory4($Condition,[string]$Failure){if (!$Condition){throw $Failure}}
$script:work=[IO.Path]::Combine([IO.Path]::GetTempPath(),('desk-series-'+[guid]::NewGuid().ToString('N')))
if (Test-Path -LiteralPath $script:work){throw 'Use a fresh session.'}
$null=[IO.Directory]::CreateDirectory($script:work)
function DataDir {return $script:work}
function CheckPrompt {throw 'No approvals in the history test.'}
function Run-Job4 {throw 'No live requests in the history test.'}
function Assert-SparsePixels4 {
    # Two failed polls separated by one real measurement still need a visible point.
    # WPF stores one-point polylines without drawing any pixels.
    foreach($height in 28,76){
        $chart=[Windows.Controls.StackPanel]::new()
        $series=@(0,$null,8,$null,$null,4,0,$null,0,$null)
        Chart $chart $series '#FFFF8436' $height
        $size=[Windows.Size]::new(440,$height)
        $chart.Measure($size)
        $chart.Arrange([Windows.Rect]::new($size))
        $chart.UpdateLayout()
        $bmp=[Windows.Media.Imaging.RenderTargetBitmap]::new(440,$height,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $bmp.Render($chart)
        $pixels=New-Object 'byte[]' (440*$height*4)
        $bmp.CopyPixels($pixels,440*4,0)
        $seen=0
        foreach($i in 0..($series.Count-1)){
            $x=[int](4+432*$i/($series.Count-1))
            $y=[int]($height*(0.86-0.72*[double]$series[$i]/8))
            $hit=0
            for($row=0;$row -lt $height;$row++){
                for($col=$x-1;$col -le $x+1;$col++){
                    $offset=4*($row*440+$col)
                    if ($pixels[$offset+2] -gt 144 -and $pixels[$offset+2] -gt $pixels[$offset+1]){
                        Assert-RoomHistory4 ($null -ne $series[$i]) 'A chart marker filled an unavailable sample.'
                        if([Math]::Abs($row-$y) -le 3){$hit++}
                    }
                }
            }
            if($null -ne $series[$i]){
                Assert-RoomHistory4 ($hit -gt 0) "Missing chart pixels for sample $i at height $height."
                $seen++
            }
        }
        Assert-RoomHistory4 ($seen -eq 5) 'Unexpected chart test data.'
        $markers=@($chart.Children[0].Child.Children|Where-Object {$_ -is [Windows.Shapes.Ellipse]})
        Assert-RoomHistory4 ($markers.Count -eq 3 -and !@($markers|Where-Object {$_.Tag -cne 'Isolated'}).Count) 'Extra marker or stale latest point.'
    }
    'PASS isolated samples, retained zeros and gaps in pixels on compact and full charts.'
}
function Assert-ChartInteraction4 {
    $ui=$ui.Clone();$ui.History=@{}
    $name='PC-01'
    $queue=[Collections.Generic.Queue[object]]::new()
    $ui.History[$name]=$queue
    foreach($reading in @(92,0,0.125,$null,0.25,0.25)){
        $queue.Enqueue([pscustomobject]@{At=('13:05:{0:00}' -f $queue.Count);FrameMs=$reading})
    }
    $values=@(Get-History $name FrameMs 5)
    foreach ($height in 28,52,68) {
        $panel=[Windows.Controls.StackPanel]::new()
        Chart $panel $values $violet $height $name FrameMs
        $cv=$panel.Children[0].Child
        $labels=$panel.Children[1].Children.Text
        $peak=Format-ChartValue4 FrameMs 0.25
        Assert-RoomHistory4 ($labels -contains 'Min 0 ms' -and $labels -contains "Max $peak") 'Wrong range, units or out-of-window maximum.'
        $areas=@($cv.Children|Where-Object {$_ -is [Windows.Shapes.Polygon]})
        Assert-RoomHistory4 ($areas.Count -eq 2 -and $areas[0].Points[1].X -eq 112 -and $areas[1].Points[0].X -eq 328 -and
            $areas[0].Fill.GradientStops[0].Color.A -gt 0 -and $areas[0].Fill.GradientStops[2].Color.A -eq 0 -and
            $areas[0].Fill.GradientStops[0].Color.R -eq ([Windows.Media.Color]$violet).R) 'Gradient did not follow each colored segment.'
        foreach($width in 170,780) {
            $size=[Windows.Size]::new($width,125)
            $panel.Measure($size);$panel.Arrange([Windows.Rect]::new($size));$panel.UpdateLayout()
            $point=$panel.TranslatePoint([Windows.Point]::new($width/4,8),$cv)
            Show-ChartPoint4 $cv $point.X
            $exact=Format-ChartValue4 FrameMs 0.125
            Assert-RoomHistory4 ($cv.Tag.Index -eq 1 -and $cv.ToolTip.Content -like "*13:05:02*$exact" -and
                $cv.Tag.Marker.Data.Center.X -eq 112 -and $cv.Tag.Marker.Data.Center.Y -eq $height/2) 'Pointer missed the timestamp or sub-unit value after resize.'
            Show-ChartPoint4 $cv 220
            Assert-RoomHistory4 ($cv.Tag.Marker.Visibility -eq 'Collapsed' -and $cv.ToolTip.Content -like '*13:05:03*No sample') 'Gap showed a made-up value.'
            Show-ChartPoint4 $cv 440
            Assert-RoomHistory4 ($cv.Tag.Index -eq 4 -and $cv.ToolTip.Content -like "*13:05:05*$peak" -and
                [Math]::Abs($cv.Tag.Marker.Data.Center.Y-$height*.14) -lt .001) 'Maximum below one was not scaled to the visible range.'
        }
    }
    $panel=[Windows.Controls.StackPanel]::new()
    Chart $panel @(0,0) $good 52 $name Cpu $false
    $cv=$panel.Children[0].Child
    $queue.Enqueue([pscustomobject]@{At='13:05:06';Cpu=98})
    Show-ChartPoint4 $cv 440
    Assert-RoomHistory4 ($cv.ToolTip.Content -like '*history*13:05:05*0%' -and $cv.Tag.Marker.Data.Center.Y -eq 26 -and
        !@($cv.Children | Where-Object Tag -eq 'Latest').Count) 'Stale chart showed a live marker, shifted reading or off-center flat line.'
    Assert-RoomHistory4 ((Format-ChartValue4 PingMs 0) -ceq '<1 ms' -and (Format-ChartValue4 Fps 144) -ceq '144 FPS' -and
        (Format-ChartValue4 TempC 40) -ceq ('40 '+[char]176+'C')) 'Incorrect units.'
    'PASS range labels, per-segment gradients and exact WPF cursor values, time, gaps, resizes and stale history.'
}
function Test-SeriesRoster4($seats,[string]$event='TEST EVENT'){
    $copy=[pscustomobject]@{Fingerprint=$event;Seats=@($seats);Exists=$true;KeyLoaded=$false}
    Complete-Job4 @{Kind='Roster';O=@{}} @{Data=@($copy);Success=$true}
    Assert-RoomHistory4 (!$ui.Event.KeyLoaded -and !$ui.Status.Count -and !$ui.Idle.Count) 'A locked event retained live authority.'
}
function Read-LossTile4 {
    $panel=[Windows.Controls.StackPanel]::new()
    Draw-Monitor $panel
    $grid=$panel.Children | Where-Object {$_ -is [Windows.Controls.Primitives.UniformGrid]}
    $card=$grid.Children | Where-Object {$_.Child.Children[0].Text -ceq 'ICMP loss'}
    $controls=$card.Child.Children
    $charts=@($controls | Where-Object {$_ -is [Windows.Controls.Viewbox]})
    [pscustomobject]@{
        Value=$controls[1].Text
        Labels=@($controls | Where-Object {$_ -is [Windows.Controls.TextBlock]} | ForEach-Object {$_.Text})
        Charts=$charts.Count
        Dots=@(foreach($chart in $charts){$chart.Child.Children | Where-Object {$_ -is [Windows.Shapes.Ellipse]} | ForEach-Object {$_.Tag}})
    }
}
function Assert-LossTile4 {
    # Keep isolated preview state. Test the actual monitoring card, including
    # the decision to draw or suppress a chart with just one point.
    $ui=$ui.Clone()
    $name=$ui.Focus
    $row=$ui.Status[$name].PSObject.Copy()
    $ui.Status=@{};$ui.History=@{};$ui.Seats=@()
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '--' -and !$tile.Charts) 'An unpolled station showed ICMP data.'
    $ui.Status[$name]=$row
    $row.LatencySource='TCP 22';$row.PingMs=3;$row.LossPct=$null
    Sample-Add $name $row
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '--' -and !$tile.Charts -and $tile.Labels -like '*TCP latency only*') 'TCP fallback created a loss reading.'
    $row.LatencySource='ICMP';$row.PingMs=0;$row.LossPct=0
    Sample-Add $name $row
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '0%' -and $tile.Charts -eq 1 -and ($tile.Dots -join ',') -ceq 'Latest') 'First real zero missing from the ICMP loss tile.'
    $row.LatencySource='TCP 22';$row.PingMs=8.71;$row.LossPct=$null
    Sample-Add $name $row
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '--' -and $tile.Labels -like '*TCP latency only*' -and ($tile.Dots -join ',') -ceq 'Isolated') 'TCP fallback hid an earlier real zero or presented it as current.'
    $row.LatencySource='ICMP';$row.PingMs=1
    Sample-Add $name $row
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '--' -and $tile.Labels -contains 'Incomplete ping sample' -and ($tile.Dots -join ',') -ceq 'Isolated') 'Partial ping check filled a missing loss sample.'
    $row.LossPct=33.3
    Sample-Add $name $row
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '33.3%' -and ($tile.Dots -join ',') -ceq 'Isolated,Latest') 'ICMP recovery joined across a gap.'
    $row.Ok=$false
    Sample-Add $name $row
    $tile=Read-LossTile4
    Assert-RoomHistory4 ($tile.Value -ceq '--' -and $tile.Labels -like 'Offline*' -and ($tile.Dots -join ',') -ceq 'Isolated,Isolated') 'Offline poll reused the previous loss.'
    'PASS ICMP card from cold start through zero, fallback, partial sample, recovery and offline state.'
}
try {
    Assert-RoomHistory4 ($ui.Demo -and $ui.Server -and !$ui.Pool) 'Use an isolated dashboard.'
    Assert-SparsePixels4
    Assert-ChartInteraction4
    Assert-LossTile4
    $seed=$ui.Status['PC-03']
    $ui.Demo=$false;$ui.Auto=$false
    $fake=@(foreach($i in 1..15){
        $n='PC-{0:00}' -f $i
        [pscustomobject]@{Host=$n;Address="192.0.2.$(100+$i)";Fingerprint="Simulated identity $i";Admin='Test'
            EventFingerprint='TEST EVENT';Mac=('02-00-00-02-00-{0:00}' -f $i)
            Group=if($i -le 5){'A'}elseif($i -le 10){'B'}else{'Extra'}}
    })
    Test-SeriesRoster4 $fake
    $rows=@{}
    foreach ($seat in $fake){
        $s=$seed.PSObject.Copy()
        $s.Host=$seat.Host;$s.Games='';$s.FrameMs=$null;$s.FrameP99Ms=$null
        $s.Assignment=if ($seat.Group -eq 'Extra'){'Unassigned'}else{'Matched'}
        $rows[$seat.Host]=$s
    }
    $ui.Event.KeyLoaded=$true
    $order=@($fake);[array]::Reverse($order)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    foreach ($cycle in 1..250){
        foreach ($seat in $order){
            $n=$seat.Host
            $s=$rows[$n].PSObject.Copy()
            $s.Cpu=$cycle%100;$s.Gpu=[int]($n.Substring(3));$s.UptimeSec=3600+$cycle*30
            $s.CpuTempC=if($cycle -ge 5 -and $cycle -le 10){96}else{50}
            if($cycle -eq 1){$ui.Idle[$n]=$true}
            if($cycle -eq 42 -and $n -ceq 'PC-02'){$s.Games='CS2'}
            if($cycle -ge 50 -and $n -ceq 'PC-11'){$s.BootId='1798124000';$s.UptimeSec=$cycle*30-1200}
            if($cycle -eq 80 -and $n -ceq 'PC-05'){$s.Ok=$false;$s.Detail='Offline during simulation'}
            Save-Reading $n $s ($cycle -eq 1 -or $cycle -eq 250)
        }
        if ($cycle -eq 5) {Assert-RoomHistory4 ((Get-State 'PC-01') -ceq 'Review') 'Temperature alert missing.'}
        if ($cycle -eq 12) {Assert-RoomHistory4 ((Get-State 'PC-01') -ceq 'Online') 'Cleared reading stayed flagged.'}
        if ($cycle -eq 43){Assert-RoomHistory4 (!$ui.Idle['PC-02'] -and $ui.Idle.Count -eq 14) 'Play did not restore protection.'}
        if ($cycle -eq 50){Assert-RoomHistory4 (!$ui.Idle['PC-11'] -and !$ui.Reports['PC-11'] -and $ui.Idle.Count -eq 13) 'Reboot did not invalidate earlier approval.'}
        if ($cycle -eq 80){Assert-RoomHistory4 ((Readiness 'PC-05') -ceq 'FAIL' -and !$ui.Idle['PC-05'] -and $ui.Idle.Count -eq 12) 'Offline seat retained authority.'}
        if ($cycle -eq 81){Assert-RoomHistory4 ((Readiness 'PC-05') -ceq 'REVIEW' -and !$ui.Reports['PC-05'] -and !$ui.Idle['PC-05']) 'Reconnect resurrected approval or diagnostics.'}
    }
    $clock.Stop()
    $saved=@($ui.Files.Values)
    Assert-RoomHistory4 ($ui.History.Count -eq 15 -and ($saved|Sort-Object -Unique).Count -eq 15) 'Seat history collision.'
    foreach ($seat in $fake) {
        $n=$seat.Host
        $tail=$ui.History[$n].ToArray()
        $samples=@(Get-History $n Cpu)
        Assert-RoomHistory4 ($tail.Count -eq 240 -and $tail[0].Cpu -eq 11 -and $tail[-1].Cpu -eq 50 -and
            $samples.Count -eq 60 -and $samples[0] -eq 91 -and $samples[-1] -eq 50) "Incorrect rolling window on $n."
        Assert-RoomHistory4 (!@($tail|Where-Object {$_.Gpu -ne [int]($n.Substring(3))}).Count -and
            $ui.Files[$n].StartsWith($script:work+'\') -and [IO.File]::ReadAllLines($ui.Files[$n]).Count -eq 250) "Invalid trend isolation for $n."
    }
    $ui.Focus='PC-12'
    $export=@(Get-ReportRows4 exportCsv)
    $csv=Join-Path $script:work 'trend.csv'
    Write-Report4 $csv $export
    $copy=@(Import-Csv -LiteralPath $csv)
    Assert-RoomHistory4 ($copy.Count -eq 240 -and !@($copy|Where-Object {$_.Seat -cne 'PC-12' -or $_.Gpu -ne '12' -or $_.FrameMs -or $_.SampleUTC -notlike '*Z'}).Count) 'Telemetry CSV mixed identities, filled missing measurements or lost UTC.'
    "PASS 3,750 synthetic readings across 15 unique histories in $([math]::Round($clock.Elapsed.TotalSeconds,1)) s. Bounded chart, CSV and interruption checks."
    $oldFiles=$ui.Files.Clone()
    $ui.History=@{};$ui.Files=@{}
    foreach($seat in $fake){
        $n=$seat.Host
        Sample-Add $n $rows[$n]
        $tail=$ui.History[$n].ToArray()
        Assert-RoomHistory4 ($ui.Files[$n] -ceq $oldFiles[$n] -and $tail.Count -eq 240 -and $tail[0].Cpu -eq 12 -and $tail[-2].Cpu -eq 50) "Incorrect history after reopening $n."
    }
    $ui.Approvals['PC-01']='Previous ticket'
    $ui.Selected=@('PC-07')
    $fake[0].Fingerprint='Replacement test identity'
    # Keep the original value visible to the old roster to simulate a replacement response.
    $ui.Seats=@($fake|ForEach-Object {$_.PSObject.Copy()})
    $ui.Seats[0].Fingerprint='Simulated identity 1'
    Test-SeriesRoster4 $fake
    Assert-RoomHistory4 (!$ui.History.Count -and !$ui.Approvals.Count -and !$ui.Reports.Count -and !$ui.Servicing.Count -and !$ui.Infos.Count) 'Roster replacement kept old state.'
    Sample-Add PC-01 $rows['PC-01']
    Sample-Add PC-07 $rows['PC-07']
    Assert-RoomHistory4 ($ui.History['PC-01'].Count -eq 1 -and $ui.Files['PC-01'] -cne $oldFiles['PC-01'] -and $ui.History['PC-07'].Count -eq 240) 'Replacement read a retired identity or lost an unchanged seat.'
    $next=@($fake|ForEach-Object {$s=$_.PSObject.Copy();$s.EventFingerprint='ANOTHER EVENT';$s})
    Test-SeriesRoster4 $next 'ANOTHER EVENT'
    Sample-Add PC-07 $rows['PC-07']
    Assert-RoomHistory4 ($ui.Files['PC-07'] -cne $oldFiles['PC-07'] -and $ui.History['PC-07'].Count -eq 1) 'New event inherited an old history.'
    'PASS reopened trend files, replacement seat, locked roster, event switch and approval revocation.'
    # Reopen sparse telemetry from Windows PowerShell 5.1. A function without a return value
    # can leave an AutomationNull which older packages serialized as {} instead of null.
    function NoReading4 {return}
    $name='PC-07'
    $ui.Focus=$name
    $log=$ui.Files[$name]
    $start=[datetime]::UtcNow.AddMinutes(-10)
    $legacy='{"At":"00:00:00","Stamp":TIME,"Cpu":7.7,"Gpu":{},"CpuTempC":{},"TempC":{},"Fps":{},"FrameMs":null,"FrameP99Ms":null,"PingMs":null,"LossPct":100,"FreeRamGB":27.2,"FreeDiskGB":264.5}'
    $invalid='{"Stamp":TIME,"Cpu":0,"Gpu":"27","CpuTempC":[],"TempC":false,"Fps":-1,"FrameMs":{"junk":1},"LossPct":101,"PingMs":"=A1","FreeRamGB":null,"FreeDiskGB":0}'
    $fresh='{"Stamp":TIME,"Cpu":11.2,"Gpu":24.2,"Fps":144,"FrameMs":6.95,"FrameP99Ms":13.43,"LossPct":0,"PingMs":0}'
    [IO.File]::WriteAllLines($log,[string[]]@(
        $fresh.Replace('TIME',[string]$start.AddHours(-2).Ticks)
        $legacy.Replace('TIME',[string]$start.Ticks)
        $legacy.Replace('TIME',[string]$start.AddSeconds(1).Ticks)
        $fresh.Replace('TIME',[string]$start.AddSeconds(2).Ticks)
        $invalid.Replace('TIME',[string]$start.AddSeconds(3).Ticks)
        $fresh.Replace('TIME',[string]$start.AddSeconds(4).Ticks)
        $invalid.Replace('TIME','"wrong"')
        $fresh.Replace('TIME',[string]$start.AddHours(1).Ticks)
        '{"Stamp":42,"Cpu":'
    ))
    [IO.File]::AppendAllText($log,'{"Stamp":123,"Gpu":')
    $ui.History.Remove($name)
    $gap=[pscustomobject]@{Cpu=0;Gpu=NoReading4;CpuTempC=NoReading4;Fps=NoReading4;TempC=NoReading4;
        FrameMs=[double]::NaN;FrameP99Ms=[double]::PositiveInfinity;FreeRamGB=27.2;FreeDiskGB=0;LossPct=100;PingMs=$null}
    Sample-Add $name $gap
    $series=@(Get-History $name Gpu)
    $points=$ui.History[$name].ToArray()
    Assert-RoomHistory4 ($points.Count -eq 6 -and $series.Count -eq 6 -and $points[0].Cpu -eq 7.7 -and
        $points[1].LossPct -eq 100 -and $points[2].Fps -eq 144 -and $points[2].PingMs -eq 0 -and
        $points[3].Cpu -eq 0 -and $points[3].FreeDiskGB -eq 0 -and $points[4].FrameP99Ms -eq 13.43 -and
        $points[5].Cpu -eq 0) 'Discarded a valid point, counted a damaged record or lost a gap.'
    foreach ($index in 0,1,3,5) {
        foreach ($key in 'Gpu','CpuTempC','TempC','Fps','FrameMs','FrameP99Ms','PingMs') {
            Assert-RoomHistory4 ($null -eq $points[$index].$key) "Non-numeric telemetry survived at $index / $key."
        }
        Assert-RoomHistory4 ($null -eq $series[$index]) 'Gap shifted or filled in chart.'
    }
    Assert-RoomHistory4 ($null -eq $points[3].LossPct -and $series[2] -eq 24.2 -and $series[4] -eq 24.2) 'Invalid range survived or valid GPU readings vanished.'
    $last=Get-Content -LiteralPath $log -Tail 1
    Assert-RoomHistory4 ($last -cmatch '"Gpu":null' -and $last -cmatch '"Fps":null' -and $last -notmatch '\{\}|NaN|Infinity') 'Unknown metrics must persist as JSON null.'
    $panel=[Windows.Controls.StackPanel]::new()
    Draw-Monitor $panel
    $graph=[Windows.Controls.StackPanel]::new()
    Chart $graph $series $accent
    $traces=@($graph.Children[0].Child.Children|Where-Object {$_ -is [Windows.Shapes.Polyline]})
    Assert-RoomHistory4 ($traces.Count -eq 2 -and $traces[0].Points.Count -eq 1 -and $traces[1].Points.Count -eq 1) 'Chart bridged a provider gap.'
    $path=Join-Path $script:work 'sparse.csv'
    Write-Report4 $path @(Get-ReportRows4 exportCsv)
    $again=@(Import-Csv -LiteralPath $path -UseCulture)
    Assert-RoomHistory4 ($again.Count -eq 6 -and $again[5].Cpu -ceq '0' -and !$again[0].Fps -and !$again[3].PingMs -and
        !$again[1].TempC -and !$again[3].LossPct -and !$again[5].Gpu -and $again[4].Fps -ceq '144') 'CSV substituted a missing or invalid metric.'
    $ui.History.Remove($name)
    Sample-Add $name ([pscustomobject]@{Cpu=9})
    Assert-RoomHistory4 ($ui.History[$name].Count -eq 7 -and $null -eq $ui.History[$name].ToArray()[5].Gpu) 'Failed to reopen the newly appended sample.'
    'PASS sparse Windows telemetry, interrupted history, gap-safe WPF charts, UTC CSV and repeated reload.'
    Sample-Add $name ([pscustomobject]@{PingMs=4;LossPct=0;LatencySource='ICMP'})
    Sample-Add $name ([pscustomobject]@{PingMs=8.71;LossPct=100;LatencySource='TCP 22'})
    $rtt=@(Get-History $name PingMs 2)
    $loss=@(Get-History $name LossPct 2)
    Assert-RoomHistory4 ($rtt.Count -eq 2 -and $null -eq $rtt[0] -and $rtt[1] -eq 8.71 -and
        $loss.Count -eq 2 -and $null -ne $loss[0] -and $loss[0] -eq 0 -and $null -eq $loss[1]) 'TCP and ICMP telemetry mixed.'
    $loss=@(Get-History $name LossPct)
    Assert-RoomHistory4 ($loss.Count -eq 9 -and $null -eq $loss[1] -and $loss[2] -eq 0 -and
        $null -eq $loss[5] -and $null -eq $loss[8]) 'Chart substituted legacy loss with no ping or hid earlier ICMP replies.'
    'PASS separate management latency sources, no loss derived from TCP.'
    # Keep one full window between a leading gap and a failed final read. Older values
    # must stay in the export without changing chart scaling or filling a missing tick.
    Assert-RoomHistory4 ([IO.Path]::GetDirectoryName($log) -ieq $script:work) 'Expected a private history file.'
    $start=[datetime]::UtcNow.AddMinutes(-85)
    [IO.File]::WriteAllLines($log,[string[]]@(foreach($i in 0..238){
        $slot=$i-180
        $value=if($slot -lt 0){99}elseif($slot -in 0,18,19,21){$null}else{$slot}
        [ordered]@{Stamp=$start.AddSeconds(20*$i).Ticks;Cpu=$value}|ConvertTo-Json -Compress
    }))
    $ui.History.Remove($name)
    Sample-Add $name ([pscustomobject]@{})
    $series=@(Get-History $name Cpu)
    Assert-RoomHistory4 ($series.Count -eq 60 -and $null -eq $series[0] -and $series[1] -eq 1 -and
        $series[58] -eq 58 -and $null -eq $series[59]) 'Wrong rolling window after a missed read.'
    $graph=[Windows.Controls.StackPanel]::new()
    Chart $graph $series $accent 52
    $shapes=$graph.Children[0].Child.Children
    $lines=@($shapes|Where-Object {$_ -is [Windows.Shapes.Polyline]})
    $ends=@($shapes|Where-Object {$_ -is [Windows.Shapes.Ellipse] -and $_.Tag -ceq 'Latest'})
    $single=@($shapes|Where-Object {$_ -is [Windows.Shapes.Ellipse] -and $_.Tag -ceq 'Isolated'})
    Assert-RoomHistory4 ($single.Count -eq 1 -and [math]::Abs([Windows.Controls.Canvas]::GetLeft($single[0])+$single[0].Width/2-(4+432*20/59)) -lt .001) 'Wrong isolated point.'
    Assert-RoomHistory4 ($lines.Count -eq 3 -and !$ends.Count -and $lines[0].Points.Count -eq 17 -and
        $lines[1].Points.Count -eq 1 -and $lines[2].Points.Count -eq 37) 'Wrong chart breaks or stale end marker.'
    Assert-RoomHistory4 ([math]::Abs($lines[1].Points[0].X-(4+432*20/59)) -lt .001 -and
        [math]::Abs($lines[2].Points[36].Y-52*.14) -lt .001) 'Chart compressed a gap or scaled to expired data.'
    Sample-Add $name ([pscustomobject]@{Cpu=0})
    $series=@(Get-History $name Cpu)
    $graph=[Windows.Controls.StackPanel]::new()
    Chart $graph $series $accent 52
    $shapes=$graph.Children[0].Child.Children
    $ends=@($shapes|Where-Object {$_ -is [Windows.Shapes.Ellipse] -and $_.Tag -ceq 'Latest'})
    $all=@(Get-ReportRows4 exportCsv)
    Assert-RoomHistory4 ($series.Count -eq 60 -and $series[0] -eq 1 -and $null -eq $series[58] -and
        $null -ne $series[59] -and $series[59] -eq 0 -and $ends.Count -eq 1 -and
        $all.Count -eq 240 -and $all[0].Cpu -eq 99 -and !$all[238].Cpu -and
        [string]$all[239].Cpu -ceq '0') 'Recovery lost the zero value or shifted the export.'
    'PASS 60-sample chart with adjacent gaps, isolated reading, missing end marker and zero recovery in 240 exported rows.'
} finally {
    $ui.Demo=$true;$w.Close()
    if ([IO.Path]::GetDirectoryName($script:work) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($script:work) -cnotmatch '^desk-series-[a-f0-9]{32}\z' -or
        ([IO.File]::GetAttributes($script:work) -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid test folder.'}
    foreach($file in Get-ChildItem -LiteralPath $script:work -Force){
        if ($file.PSIsContainer -or $file.DirectoryName -ine $script:work -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $file.Name -cnotmatch '^(?:trend-[0-9A-F]{20}\.jsonl|activity-[0-9]{8}\.jsonl|trend\.csv|sparse\.csv)\z'){throw 'Unexpected file in test folder.'}
        Remove-Item -LiteralPath $file.FullName -Force
    }
    [IO.Directory]::Delete($script:work,$false)
}
