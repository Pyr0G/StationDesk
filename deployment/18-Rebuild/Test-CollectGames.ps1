#Requires -Version 5.1
# Run in Windows PowerShell -STA. The worker dot-sources this same fixture.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Collect-Games.ps1"
function Assert-CollectUser18 {}
function Assert-GamePath18([string]$Path,[switch]$Create) {
    if ($Create) {$script:created = $Path}
    if ($Path -eq 'D:\missing') {throw 'Fixture missing.'}
    return $Path
}
function Test-Path([string]$LiteralPath) {return $false}
function New-GameContentPackage([string]$Game,[string]$Source,[string]$ContentRoot,[switch]$VerifiedCleanSource) {
    $expected = 'C:\' + (Get-GameLayout18 $Game).Target
    if (!$VerifiedCleanSource -or $Source -cne $expected -or $ContentRoot -cne $script:created -or
        $ContentRoot -cnotmatch '^D:\\trusted\\GameContent-[0-9]{8}-[0-9]{6}-[a-f0-9]{8}$') {throw 'Unsafe request.'}
    if ($Game -eq $script:fail) {throw 'Interrupted collection.'}
    $hash = switch ($Game) {'CS2' {'A'*64}; 'VALORANT' {'B'*64}; 'Fortnite' {'C'*64}}
    [pscustomobject]@{Game=$Game; Files=4; Bytes=123; ManifestHash=$hash; Destination="$ContentRoot\$Game"}
}
$script:created = ''
$script:fail = ''
if ($MyInvocation.InvocationName -eq '.') {return}

function Assert-CollectFixture($Condition,[string]$Message) {if (!$Condition) {throw $Message}}
function Assert-CollectStopped([scriptblock]$Action,[string]$Reason) {
    try {& $Action} catch {if ($_.Exception.Message -like "*$Reason*") {return}; throw}
    throw "Expected rejection for $Reason"
}
Assert-CollectFixture (Test-CollectUser18 'PC-01' 'PC-01\User' $false $true) 'Local User rejected.'
Assert-CollectFixture (!(Test-CollectUser18 'PC-02' 'PC-02\User' $false $true)) 'Wrong station.'
Assert-CollectFixture (!(Test-CollectUser18 'PC-01' 'PC-01\Administrator' $true $true)) 'Administrator accepted.'
Assert-CollectFixture (!(Test-CollectUser18 'PC-01' 'PC-01\User' $false $false)) 'Remote user accepted.'
$paths = @{}
foreach ($game in 'CS2','VALORANT','Fortnite') {$paths[$game] = 'C:\' + (Get-GameLayout18 $game).Target}
$state = @{Activity=''; Report=''; Complete=$false}
$paths.Output = 'D:\trusted'
Assert-CollectStopped {Invoke-CollectGames18 $paths $false $state} 'Confirm all'
$paths.Output = $paths.CS2 + '\out'
Assert-CollectStopped {Invoke-CollectGames18 $paths $true $state} 'outside'
$paths.Output = 'D:\missing'
Assert-CollectStopped {Invoke-CollectGames18 $paths $true $state} 'Fixture missing'
$paths.Output = 'D:\trusted'
Assert-CollectFixture (!$script:created) 'Output created too early.'
$script:fail = 'VALORANT'
Assert-CollectStopped {Invoke-CollectGames18 $paths $true $state} 'Interrupted'
Assert-CollectFixture (!$state.Complete -and $state.Report.Contains('A'*64) -and !$state.Report.Contains('C'*64)) 'Partial collection reported incorrectly.'
$previous = $script:created
$script:fail = ''
Invoke-CollectGames18 $paths $true $state
Assert-CollectFixture ($previous -ne $script:created -and $state.Complete) 'Repeat should use a new folder.'

$win = New-CollectWindow18
try {
    Assert-CollectFixture ($win.Tag.Script -eq "$PSScriptRoot\Collect-Games.ps1") 'Incorrect worker path.'
    $win.Tag.Script = $PSCommandPath
    $box = $win.FindName('Verified')
    $button = $win.FindName('Collect')
    $output = $win.FindName('Output')
    $output.Text = 'D:\trusted'
    Assert-CollectFixture (!$button.IsEnabled) 'Collection initially enabled.'
    $box.IsChecked = $true
    $box.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Assert-CollectFixture ($button.IsEnabled) 'Collect button still disabled.'
    $output.Text = 'D:\missing'
    Assert-CollectFixture (!$button.IsEnabled -and !$box.IsChecked) 'Changed path retained approval.'
    foreach ($folder in 'D:\missing','D:\trusted') {
        $output.Text = $folder
        $box.IsChecked = $true
        $box.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        $button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        $deadline = [DateTime]::UtcNow.AddSeconds(12)
        while ($win.Tag.Busy -and [DateTime]::UtcNow -lt $deadline) {
            $win.Dispatcher.Invoke([Action]{},[Windows.Threading.DispatcherPriority]::Background)
            Start-Sleep -Milliseconds 50
        }
        $status = $win.FindName('Status').Text
        Assert-CollectFixture (!$win.Tag.Busy) "Worker timeout. $status"
        if ($folder -eq 'D:\missing') {
            Assert-CollectFixture ($status -match 'incomplete' -and !$box.IsChecked -and !$button.IsEnabled) "Failure handling. $status"
        } else {
            Assert-CollectFixture ($status -match 'All three packages verified') "Collection failed. $status"
            $report = $win.FindName('Report').Text
            foreach ($value in ('A'*64),('B'*64),('C'*64),'D:\trusted\GameContent-','4 files','123 bytes') {
                Assert-CollectFixture ($report.Contains($value)) 'Incomplete release report.'
            }
        }
    }
} finally {$win.Close()}
'PASS Collect-Games user and path guards, attestation, unique output, interrupted run, WPF worker retry and manifest report. Mock sources only.'
