#Requires -Version 5.1
# Headless WPF and redirected console tests. No real sender, image, adapters or disks.
param([string]$AppRoot=$PSScriptRoot)
$ErrorActionPreference='Stop'
. "$AppRoot\App.ps1" -Role Server -Preview
if ([IO.File]::Exists("$AppRoot\StationNet.exe")) {
    $expected=Get-NetworkDigest4 "$AppRoot\..\SHA256SUMS.txt"
    if ($ui.Build -cne $expected) {throw 'Server did not identify its packaged manifest.'}
}
function Assert-Desk4($ok,$why) {if (!$ok) {throw $why}}
function Get-NetworkWired4 {throw 'Unexpected adapter access in Preview'}
$approveTest=$false
function Confirm-UncappedTest4($plan) {return $approveTest}
function New-StationSenderPlan4([string]$Mode,[string]$Seats,[string]$LocalIP,[int]$Mbps,[switch]$Uncapped) {
    if ($Mode -eq 'Auto' -and $Uncapped -and !$Mbps) {throw 'Uncapped plan reached'}
    if ($Mode -eq 'Auto' -and !$Uncapped -and $Mbps -eq 900) {throw 'Capped plan reached'}
    if ($Mode -ne 'Sample' -or $Seats -ne 'PC-01' -or !$Uncapped -or $Mbps) {throw 'Unexpected request'}
    @{Mode=$Mode;Seats=$Seats;LocalIP=$LocalIP;Mbps=$Mbps;Uncapped=[bool]$Uncapped}
}
function Start-StationSender4($Plan) {
    # Exercise the actual pipe reader even if the child exits before the first tick.
    $info=[Diagnostics.ProcessStartInfo]::new("$PSHOME\powershell.exe")
    $info.Arguments='-NoLogo -NoProfile -NonInteractive -Command "[Console]::WriteLine(''READY test''); [Console]::WriteLine(''Uncapped | 2048 MiB | 887.1 Mbps effective | repairs 0/1580032 | rejected 0 | OK''); [Console]::WriteLine(''PASS RAM multicast uncapped. No image sent.'')"'
    $info.CreateNoWindow=$true
    $info.WindowStyle='Hidden'
    $info.UseShellExecute=$false
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    [Diagnostics.Process]::Start($info)
}
Dispatch page Deployment
Dispatch deploymentView StationNet
$d=$ui.NetworkDesk
Assert-Desk4 ($d.SeatButtons.Count -eq 15 -and !$d.Form.IsEnabled -and !$d.Uncapped.IsChecked) 'Bad StationNet preview.'
Assert-Desk4 ($d.Root.Parent -eq $ui.Body -and !$d.Window -and !$d.Watch -and !$d.Begin) 'StationNet must be embedded with no timer.'
Assert-Desk4 ((Get-NetworkStallSeconds4 15 20) -eq 26 -and (Get-NetworkStallSeconds4 1 500) -eq 8 -and
    (Get-NetworkStallSeconds4 15 0) -eq 8) 'Wait for a complete low-rate TCP round before hiding ETA.'
Invoke-NetworkClick4 $d @{Action='Sample'}
Assert-Desk4 (!$d.Process) 'Preview started a run.'
$d.Form.IsEnabled=$true
$d.Pin='A'*64
$d.SeatButtons[0].IsChecked=$true
Dispatch deploymentView Event
Assert-Desk4 (!$d.Root.Parent) 'StationNet visible on the event tab.'
Dispatch deploymentView StationNet
Render-Page -Refresh
Assert-Desk4 ($d -eq $ui.NetworkDesk -and $d.Root.Parent -eq $ui.Body -and $d.SeatButtons[0].IsChecked) 'Lost network state on redraw.'
$ui.Demo=$false
try {
    foreach ($unlimited in $false,$true) {
        $d.Uncapped.IsChecked=$unlimited
        Assert-Desk4 ($d.Cap.IsEnabled -ne $unlimited -and ($d.Warning.Visibility -eq 'Visible') -eq $unlimited) 'Uncapped warning or rate field.'
        $refused=$false
        try {Start-NetworkRun4 $d Auto} catch {$refused=$_.Exception.Message -like 'Test one seat*'}
        Assert-Desk4 $refused 'Missed RAM prerequisite.'
    }
    Invoke-NetworkClick4 $d @{Action='Sample'}
    Assert-Desk4 (!$d.Process) 'Declining an uncapped test started a sender.'
    $approveTest=$true
    Invoke-NetworkClick4 $d @{Action='Sample'}
    Assert-Desk4 ($d.Process -and !$d.Form.IsEnabled -and $d.Stop.IsEnabled -and $d.Stop.Visibility -eq 'Visible') 'Test did not lock controls.'
    Read-NetworkProgress4 $d 'READY 192.0.2.10:47831 | Auto | waiting for PC-01' $false
    Assert-Desk4 ($d.Detail.Text -like '*6 Test multicast 2 GiB*') 'Missing WinPE multicast instructions.'
    Read-NetworkProgress4 $d 'Uncapped | 12 MiB | 407.1 Mbps effective | repairs 0/9258 | rejected 0 | OK' $false
    Read-NetworkProgress4 $d 'Uncapped | 64 MiB | 225.4 Mbps effective | repairs 0/49376 | rejected 0 | OK' $false
    Read-NetworkProgress4 $d 'TCP uncapped | 2048 MiB | 225.4 Mbps effective | OK' $false
    Assert-Desk4 (!$d.SampleRate -and !$d.Qualified) 'Wrong transport or size used as a sustained result.'
    Read-NetworkProgress4 $d 'RAM 128/2048 MiB | 250.5 Mbps interval | 239.0 Mbps average | repairs 0 | rejected 0' $false
    Assert-Desk4 ($d.Bar.Value -eq 6.25 -and $d.Detail.Text -like '*239.0 Mbps average*') 'Sustained progress missing.'
    $ui.Demo=$true
    Dispatch page Activity
    $until=[datetime]::UtcNow.AddSeconds(12)
    do {
        Tick-Studio
        if (!$d.Process) {break}
        Start-Sleep -Milliseconds 50
    } while ([datetime]::UtcNow -lt $until)
    Dispatch page Deployment
    $ui.Demo=$false
    Assert-Desk4 ($d.Root.Parent -eq $ui.Body -and !$d.Process -and $d.Form.IsEnabled -and $d.Qualified -ceq "$($d.Pin)|192.0.2.10" -and
        $d.Cap.Text -eq '250' -and $d.State.Text -like '2 GiB multicast passed*887.1 Mbps effective') 'Background RAM test completion failed.'
    $refused=$false
    try {Start-NetworkRun4 $d Auto} catch {$refused=$_.Exception.Message -eq 'Uncapped plan reached'}
    Assert-Desk4 $refused 'Explicit uncapped request missing.'
    $d.Uncapped.IsChecked=$false
    $d.Cap.Text='900'
    $refused=$false
    try {Start-NetworkRun4 $d Auto} catch {$refused=$_.Exception.Message -eq 'Capped plan reached'}
    Assert-Desk4 $refused 'Capped request missing.'
    $d.Cap.Text='901'
    $refused=$false
    try {Start-NetworkRun4 $d Auto} catch {$refused=$_.Exception.Message -like 'Use a whole number*'}
    Assert-Desk4 $refused 'Exceeded explicit cap limit.'
    $d.Cap.Text='300'
    Set-NetworkLink4 $d '192.0.2.11'
    $refused=$false
    try {Start-NetworkRun4 $d Auto} catch {$refused=$_.Exception.Message -like 'Test one seat*'}
    Assert-Desk4 $refused 'Wrong adapter after RAM test.'
    $d.Mode='Auto'
    Read-NetworkProgress4 $d 'Source image SHA-256 65%' $false
    Assert-Desk4 ($d.Bar.Value -eq 65) 'Source progress missing.'
    Read-NetworkProgress4 $d 'READY 192.0.2.10:47831 | Auto | waiting for PC-01' $false
    Assert-Desk4 ($d.State.Text -like 'READY*' -and !$d.Bar.Value -and $d.Detail.Text -like '*3 Deploy Windows*') 'READY status missing.'
    Read-NetworkProgress4 $d '12:00:00 0% acknowledged | PC-01 UDP repairs=0' $false
    Assert-Desk4 ($d.Speed.Text -eq 'Measuring' -and $d.Eta.Text -eq 'Estimating') 'Unmeasured transfer showed a rate.'
    Read-NetworkProgress4 $d '12:00:02 17% acknowledged | PC-01 UDP repairs=4 retries=0  PC-02 TCP repairs=0 retries=4 | 410.5 Mbps | ETA 00:39:06' $false
    Assert-Desk4 ($d.Bar.Value -eq 17 -and $d.Recipients.Children.Count -eq 2 -and $d.Speed.Text -eq '410.5 Mbps' -and
        $d.Eta.Text -eq '00:39:06' -and $d.Metrics.Visibility -eq 'Visible') 'Transfer progress missing.'
    Assert-Desk4 ($d.Recipients.Children[0].Text -like 'PC-01*Multicast*Packet repairs 4*Block retries 0' -and
        $d.Recipients.Children[1].Text -like 'PC-02*TCP unicast*Packet repairs 0*Block retries 4') 'Missing route or full block retry count.'
    $d.Process=@{HasExited=$false}
    $d.LastAck=[Diagnostics.Stopwatch]::GetTimestamp()-14*[Diagnostics.Stopwatch]::Frequency
    $d.StaleSeconds=Get-NetworkStallSeconds4 15 20
    Update-NetworkDesk4 $d
    Assert-Desk4 ($d.Speed.Text -eq '410.5 Mbps') 'Healthy low-rate transfer appeared stalled.'
    $d.StaleSeconds=Get-NetworkStallSeconds4 1 500
    Update-NetworkDesk4 $d
    Assert-Desk4 ($d.Speed.Text -eq 'Waiting' -and $d.Eta.Text -eq 'Pending') 'Stale ETA during stalled transfer.'
    $d.Process=$null
    Read-NetworkProgress4 $d "All bytes sent. Waiting for each PC's local image readback." $false
    Assert-Desk4 (!$d.Speed.Text -and !$d.Eta.Text -and $d.Metrics.Visibility -eq 'Collapsed') 'Stale transfer metrics on readback.'
    Complete-NetworkRun4 $d 0
    Assert-Desk4 ($d.Form.IsEnabled -and $d.Stop.Visibility -eq 'Collapsed' -and $d.State.Text -like 'Image received*') 'Readback state.'
    $d.Mode='Sample';$d.SamplePassed=$false;$d.SampleRate=''
    Read-NetworkProgress4 $d 'STOP: RAM test timed out.' $true
    Complete-NetworkRun4 $d 1
    Assert-Desk4 ($d.State.Text -eq 'Run incomplete' -and $d.Detail.Text -like '*timed out*') 'Failed run reported as success.'
    Read-NetworkProgress4 $d 'PASS RAM multicast uncapped. No image sent.' $false
    Complete-NetworkRun4 $d 0
    Assert-Desk4 ($d.State.Text -eq 'Run incomplete' -and !$d.Qualified) 'Incomplete test qualified for deployment.'
    function Get-NetworkWired4 {[pscustomobject]@{Name='Ethernet';Address='192.0.2.10'}}
    function Get-ActiveNetworkKit4 {[pscustomobject]@{Batch='C:\NetworkDeployment\Active';Pin='B'*64}}
    $active=New-NetworkDesk4
    Assert-Desk4 ($active.Pin -ceq ('B'*64) -and $active.Digest.Text -ceq $active.Pin -and $active.KitLabel.Text -ceq 'Active' -and
        !$active.Qualified -and !$active.Process) 'Automatic kit selection or initial state incorrect.'
    $active.Qualified="$($active.Pin)|192.0.2.10"
    Set-NetworkKit4 $active @{Batch='C:\Other';Pin='C'*64}
    Assert-Desk4 (!$active.Qualified -and $active.Pin -ceq ('C'*64)) 'Wrong kit retained multicast qualification.'
    function Get-ActiveNetworkKit4 {throw 'Invalid kit'}
    $badKit=New-NetworkDesk4
    Assert-Desk4 (!$badKit.Pin -and $badKit.State.Text -eq 'Check the active kit' -and $badKit.Form.IsEnabled) 'Invalid active kit offered for deployment.'
    Assert-Desk4 (!$badKit.ExportKit.IsEnabled -and $active.ExportKit.IsEnabled) 'Export availability does not match the selected kit.'
    $probe=@{Confirms=0;Targets=0;Creates=0;Writes=0;Approved=$false;Selected=$false}
    $stick=[pscustomobject]@{Letter='E';Name='E: Test WinPE 32 GB';Identity='test-model-serial'}
    function Confirm-NetworkKit4($title,$details) {
        $probe.Confirms++
        $probe.Title=$title
        $probe.Detail=$details -join ' '
        return $probe.Approved
    }
    function New-NetworkKit4 {
        $probe.Creates++
        Assert-Desk4 (!$active.Form.IsEnabled) 'Kit controls still enabled during creation.'
        Invoke-NetworkClick4 $active @{Action='ExportKit'}
        [pscustomobject]@{Batch='C:\NetworkDeployment\Active';Pin='D'*64}
    }
    function Get-NetworkUsbTargets4 {
        $probe.Targets++
        if (!$probe.Empty) {$stick}
    }
    function Select-NetworkUsb4($targets,$pin) {
        Assert-Desk4 ($targets.Count -eq 1 -and $targets[0] -eq $stick -and $pin -ceq ('D'*64)) 'Wrong target or digest.'
        if ($probe.Selected) {return $targets[0]}
    }
    function Export-NetworkKit4($Batch,$Pin,$Letter,$Identity,[switch]$Replace,$ExistingPin) {
        $probe.Writes++
        Assert-Desk4 (!$active.Form.IsEnabled -and $Batch -ceq $active.Batch -and $Pin -ceq $active.Pin -and
            $Letter -ceq $stick.Letter -and $Identity -ceq $stick.Identity) 'Unexpected USB export request.'
        if ($Replace) {
            Assert-Desk4 ($probe.Approved -and $ExistingPin -ceq ('E'*64)) 'Unapproved USB replacement.'
            $probe.Replaced=$true
        } elseif ($probe.Fault) {
            $ex=[InvalidOperationException]::new('USB drive changed')
            if ($probe.Fault -ne 'io') {$ex.Data['StationNetExistingPin']=$probe.Fault}
            throw $ex
        }
        'Test USB verified'
    }
    [void][Windows.Interop.WindowInteropHelper]::new($w).EnsureHandle()
    $dlg=New-NetworkUsbDialog4 @($stick) $active.Pin
    try {
        $radio=$dlg.Content.Content.Children | Where-Object {$_ -is [Windows.Controls.RadioButton]}
        Assert-Desk4 (!$dlg.Tag -and !$radio.IsChecked -and $radio.Content.Text -ceq $stick.Name -and
            !$radio.Tag.Export.IsEnabled -and !$radio.Tag.Export.IsDefault -and
            [Windows.Input.FocusManager]::GetFocusedElement($dlg).IsCancel) 'USB dialog preselected a target or enabled default approval.'
        $radio.IsChecked=$true
        Assert-Desk4 ($dlg.Tag -eq $stick -and $radio.Tag.Export.IsEnabled) 'USB selection lost its device identity.'
    } finally {$dlg.Close()}
    foreach ($action in 'CreateKit','ExportKit') {
        $ui.Demo=$true
        Invoke-NetworkClick4 $active @{Action=$action}
        $ui.Demo=$false
        $ui.Server=$false
        Invoke-NetworkClick4 $active @{Action=$action}
        $ui.Server=$true
        $active.Process=@{HasExited=$false}
        Invoke-NetworkClick4 $active @{Action=$action}
        $active.Process=$null
    }
    Assert-Desk4 (!$probe.Confirms -and !$probe.Targets) 'Kit operation allowed outside an idle live Server.'
    Invoke-NetworkClick4 $badKit @{Action='CreateKit'}
    Assert-Desk4 ($probe.Confirms -eq 1 -and $probe.Title -eq 'Create kit' -and !$probe.Creates -and
        $badKit.Form.IsEnabled -and !$badKit.ExportKit.IsEnabled) 'An incompatible active kit blocked creation or enabled export.'
    $active.Qualified='prior qualification'
    Invoke-NetworkClick4 $active @{Action='CreateKit'}
    Assert-Desk4 (!$probe.Creates -and $active.Qualified -and $probe.Detail -like '*fresh private key*export*') 'Missing creation warning or created after cancellation.'
    $probe.Approved=$true
    Invoke-NetworkClick4 $active @{Action='CreateKit'}
    Assert-Desk4 ($probe.Creates -eq 1 -and !$probe.Targets -and !$active.Qualified -and $active.Form.IsEnabled -and
        $active.Digest.Text -ceq ('D'*64) -and $active.Detail.Text -like '*Export to USB*') 'Kit creation state or reentrant export.'
    $probe.Empty=$true
    $refused=$false
    try {Invoke-NetworkClick4 $active @{Action='ExportKit'}} catch {$refused=$_.Exception.Message -like 'Connect the prepared*'}
    Assert-Desk4 ($refused -and $active.Form.IsEnabled) 'Empty USB list did not fail safely.'
    $probe.Empty=$false
    Invoke-NetworkClick4 $active @{Action='ExportKit'}
    Assert-Desk4 (!$probe.Writes -and $active.Form.IsEnabled) 'Exported without USB selection.'
    $probe.Selected=$true
    Invoke-NetworkClick4 $active @{Action='ExportKit'}
    Assert-Desk4 ($probe.Writes -eq 1 -and $active.Detail.Text -like 'Test USB verified*safely eject E:*') 'Missing USB export result.'
    $prior=$probe.Confirms
    foreach ($fault in 'io','invalid',('D'*64)) {
        $probe.Fault=$fault
        $refused=$false
        try {Invoke-NetworkClick4 $active @{Action='ExportKit'}} catch {$refused=$_.Exception.Message -eq 'USB drive changed'}
        Assert-Desk4 ($refused -and $active.Form.IsEnabled -and $probe.Confirms -eq $prior -and !$probe.Replaced) 'Unsafe USB replacement prompt.'
    }
    $probe.Fault='E'*64
    $probe.Approved=$false
    Invoke-NetworkClick4 $active @{Action='ExportKit'}
    Assert-Desk4 (!$probe.Replaced -and $probe.Title -eq 'Replace USB kit' -and $probe.Detail.Contains($stick.Name) -and
        $probe.Detail.Contains($probe.Fault) -and $probe.Detail.Contains($active.Pin)) 'USB replacement lacked a device and digest comparison.'
    $probe.Approved=$true
    Invoke-NetworkClick4 $active @{Action='ExportKit'}
    Assert-Desk4 ($probe.Replaced -and $active.Form.IsEnabled -and $active.State.Text -eq 'USB kit verified') 'Approved USB replacement failed.'
    'PASS Embedded StationNet, active kit, kit creation, deliberate USB export and replacement, 2 GiB multicast, speed and ETA.'
} finally {
    $ui.Demo=$true
}
