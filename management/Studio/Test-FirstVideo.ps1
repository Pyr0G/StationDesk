#Requires -Version 5.1
# Exercise the real video apply and restore operations in a disposable Steam tree.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\Games.ps1"

function Assert-FirstCase4([bool]$Pass,[string]$Case) {
    if (!$Pass){throw "First video test failed: $Case"}
    $script:checks++
}
function Get-StudioGameLayout {return $script:fixture}
function Get-StudioPreset($Bundle) {return $script:preset}
function Get-StudioGames([switch]$Online) {
    if ($Online){throw 'Unexpected online request.'}
    [pscustomobject]@{Detail='Fixture'}
}
function Assert-StudioGameActor([switch]$Player) {
    if (!$Player -or $script:playing){throw 'Only the idle player may change video.'}
}
function Get-Default4 {return $script:managed}
function Get-CimInstance($ClassName,$ErrorAction,$Property,$OperationTimeoutSec) {
    if ($ClassName -cne 'Win32_VideoController'){throw 'Unexpected hardware query.'}
    return $script:display
}
function Get-StudioVideoTarget($Layout) {
    $cfg="$($Layout.Steam)\userdata\$script:account\730\local\cfg"
    if ($script:swap){$script:account='556'}
    if ($script:late -and ++$script:reads -eq 2) {
        $null=[IO.Directory]::CreateDirectory($cfg)
        [IO.File]::WriteAllText("$cfg\cs2_video.txt",$script:late)
    }
    [pscustomobject]@{Path="$cfg\cs2_video.txt";State="$cfg\StationDesk-Video"}
}
function Invoke-FirstApply4($Profile) {
    Invoke-StudioGames ApplyVideo -Automatic -ExpectedProfile $Profile.Path -ExpectedMap $script:stamp
}
function Assert-NoSeed4($Profile,[string]$Case) {
    $result=Invoke-FirstApply4 $Profile
    Assert-FirstCase4 (!$result.Ok -and ![IO.File]::Exists($Profile.Path) -and
        ![IO.File]::Exists("$($Profile.State)\original.json")) $Case
}

$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name='first-video-'+[guid]::NewGuid().ToString('N')
$root=[IO.Path]::Combine($temp,$name)
$fixture=[pscustomobject]@{Steam="$root\Steam";Cfg="$root\event.cfg";Bundle="$root\preset"}
$display=[pscustomobject]@{PNPDeviceID='PCI\VEN_10DE&DEV_2684&SUBSYS_12345678';Name='NVIDIA'
    CurrentHorizontalResolution=2560;CurrentVerticalResolution=1440;CurrentRefreshRate=240}
$stamp='1798128000.'+('B'*64)
$checks=0
$account='555'
$swap=$false
$late=''
$reads=0
$playing=$false
$managed='StationDesk'
$null=[IO.Directory]::CreateDirectory($root)
try {
    foreach ($number in '555','556','557') {
        $null=[IO.Directory]::CreateDirectory("$($fixture.Steam)\userdata\$number")
    }
    [IO.File]::WriteAllText($fixture.Cfg,'fps_max 1000')
    $quality=Get-StudioVideoFields ([IO.File]::ReadAllBytes("$PSScriptRoot\..\Presets\CS2\Graphics\quality-only.txt")) -QualityOnly
    $preset=[pscustomobject]@{Video=$quality;Hash=(Get-StudioGameHash (Read-StudioGameBytes $fixture.Cfg));ManifestHash=('A'*64)}
    $one=Get-StudioVideoTarget $fixture
    Assert-FirstCase4 ($quality.Count -eq 13) 'expected the reviewed thirteen-field preset'
    Assert-FirstCase4 ((Get-MissingVideoStatus4 $one.Path $one.State) -ceq 'New profile / video pending') 'fresh profile status'

    $account='558'
    Assert-NoSeed4 (Get-StudioVideoTarget $fixture) 'no Steam account root'
    Assert-FirstCase4 (![IO.Directory]::Exists("$($fixture.Steam)\userdata\558")) 'Steam owns the account root'
    $account='555'
    $gpu=$display
    $display=@($gpu,$gpu)
    Assert-NoSeed4 $one 'ambiguous graphics adapters'
    $display=$gpu
    $playing=$true
    Assert-NoSeed4 $one 'running game'
    $playing=$false
    $managed='Custom file'
    Assert-NoSeed4 $one 'unmanaged default'
    $managed='StationDesk'
    [IO.File]::WriteAllText($fixture.Cfg,'fps_max 200')
    Assert-NoSeed4 $one 'changed event.cfg'
    [IO.File]::WriteAllText($fixture.Cfg,'fps_max 1000')
    $preset.Video=[ordered]@{msaa_samples='8'}
    Assert-NoSeed4 $one 'incomplete quality preset'
    $preset.Video=[ordered]@{defaultres='1920';defaultresheight='1080';refreshrate_numerator='60';refreshrate_denominator='1'}
    Assert-NoSeed4 $one 'display preset is not a quality preset'
    $preset.Video=$quality
    $account='556'
    $two=Get-StudioVideoTarget $fixture
    Assert-NoSeed4 $one 'profile changed before apply'
    $account='555'
    $swap=$true
    Assert-NoSeed4 $one 'profile changed during apply'
    Assert-FirstCase4 ($account -ceq '556' -and ![IO.File]::Exists($two.Path)) 'second profile untouched'
    $swap=$false
    $account='555'
    $result=Invoke-FirstApply4 $one
    Assert-FirstCase4 ($result.Ok -and [IO.File]::Exists($one.Path)) "fresh profile: $($result.Detail)"
    $bytes=Read-StudioGameBytes $one.Path
    $text=[Text.Encoding]::UTF8.GetString($bytes)
    $fields=Get-StudioVideoFields $bytes -PartialDisplay
    Assert-FirstCase4 ($text -cmatch '^"video\.cfg"' -and $text -match '"Version"\s+"17"' -and
        $text -match '"Autoconfig"\s+"2"' -and $text -match '"setting\.coop_fullscreen"\s+"1"') 'Valve v17 desktop defaults'
    foreach ($key in $quality.Keys) {
        Assert-FirstCase4 ($fields[$key] -ceq $quality[$key]) "quality field $key"
    }
    Assert-FirstCase4 ($fields.defaultres -eq '2560' -and $fields.defaultresheight -eq '1440' -and
        $fields.fullscreen -eq '0' -and $fields.nowindowborder -eq '1' -and
        $fields.refreshrate_numerator -ceq '0' -and $fields.refreshrate_denominator -ceq '0') 'borderless with desktop refresh'
    Assert-FirstCase4 (!$fields.Contains('r_low_latency') -and !$fields.Contains('aspectratiomode')) 'driver and aspect settings left to CS2'
    Assert-FirstCase4 ($text -match '"VendorID"\s+"4318"' -and $text -match '"DeviceID"\s+"9860"') 'local NVIDIA IDs'
    $saved="$($one.State)\original.json"
    $original=[IO.File]::ReadAllText($saved) | ConvertFrom-Json
    Assert-FirstCase4 ($original.Hash -ceq '' -and $original.Content -ceq '') 'originally absent'
    $hash=Get-StudioGameHash $bytes
    $backupHash=Get-StudioGameHash (Read-StudioGameBytes $saved)
    Assert-FirstCase4 ((Invoke-FirstApply4 $one).Ok -and
        (Get-StudioGameHash (Read-StudioGameBytes $one.Path)) -ceq $hash -and
        (Get-StudioGameHash (Read-StudioGameBytes $saved)) -ceq $backupHash) 'repeat is idempotent'
    $result=Invoke-StudioGames RestoreVideo -ExpectedProfile $one.Path -ExpectedMap $stamp
    Assert-FirstCase4 ($result.Ok -and ![IO.File]::Exists($one.Path) -and
        [IO.File]::Exists("$($one.State)\manual.txt")) 'restore unchanged seed and opt out'
    Assert-FirstCase4 ((Get-MissingVideoStatus4 $one.Path $one.State) -ceq 'Restored / automatic video off') 'missing after restore'
    Assert-FirstCase4 (!(Invoke-FirstApply4 $one).Ok -and ![IO.File]::Exists($one.Path)) 'retain opt-out'

    $account='556'
    Assert-FirstCase4 ((Invoke-FirstApply4 $two).Ok) 'another account has separate state'
    [IO.File]::Delete($two.Path)
    Assert-FirstCase4 ((Get-MissingVideoStatus4 $two.Path $two.State) -ceq 'Missing video / review') 'earlier application requires review'
    Assert-FirstCase4 (!(Invoke-FirstApply4 $two).Ok -and ![IO.File]::Exists($two.Path)) 'missing after application'

    $account='557'
    $three=Get-StudioVideoTarget $fixture
    Assert-FirstCase4 ((Invoke-FirstApply4 $three).Ok) 'create edit fixture'
    $edited=[regex]::Replace([IO.File]::ReadAllText($three.Path),'"setting\.msaa_samples"\s+"8"','"setting.msaa_samples" "2"')
    [IO.File]::WriteAllText($three.Path,$edited)
    Assert-FirstCase4 (!(Invoke-FirstApply4 $three).Ok -and
        [IO.File]::ReadAllText($three.Path) -ceq $edited) 'preserve player or Cloud edits'
    $restore=Invoke-StudioGames RestoreVideo -ExpectedProfile $three.Path -ExpectedMap $stamp
    Assert-FirstCase4 (!$restore.Ok -and [IO.File]::ReadAllText($three.Path) -ceq $edited) 'refuse to delete changed profile'
    $account='559'
    $backup=Get-StudioVideoTarget $fixture
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($backup.Path))
    [IO.File]::WriteAllText("$($backup.Path).bak",'Valve backup')
    Assert-NoSeed4 $backup 'existing Valve backup'
    $account='560'
    $null=[IO.Directory]::CreateDirectory("$($fixture.Steam)\userdata\560")
    $arrival=Get-StudioVideoTarget $fixture
    $late=$text.Replace('"2560"','"1920"')
    $result=Invoke-FirstApply4 $arrival
    Assert-FirstCase4 (!$result.Ok -and $reads -ge 2 -and [IO.File]::ReadAllText($arrival.Path) -ceq $late -and
        ![IO.File]::Exists("$($arrival.State)\original.json")) 'preserve a profile arriving during initialization'
    # Exercise the actual standard-player paths without running Steam or a game.
    & {
        . "$PSScriptRoot\Preferences.ps1"
        function Get-Default4 {return 'StationDesk'}
        function Assert-PlayerAccount4($Stamp) {
            if ($Stamp -and $Stamp -cne $script:stamp){throw 'Wrong test stamp.'}
            [pscustomobject]@{Version='1798128000';Hash=('B'*64)}
        }
        function Get-SeatGamesClient {return @{FilePath='fixture'}}
        function Start-Process($FilePath,$ArgumentList){
            if ($FilePath -cne 'fixture' -or $ArgumentList -cne '-applaunch 730'){throw 'Unexpected launcher'}
            $null=$calls.Add((Get-StudioGameHash (Read-StudioGameBytes $target.Path)))
        }
        function Start-PlayerJoin4($Options,$Layout,$Endpoint,$Stamp) {
            if ($Endpoint -cne '10.77.40.111:27015' -or $Stamp -cne $script:stamp){throw 'Unexpected Join'}
            $null=$calls.Add((Get-StudioGameHash (Read-StudioGameBytes $target.Path)))
        }
        $script:late=$null
        $calls=[Collections.Generic.List[string]]::new()
        foreach($script:account in '601','602','603'){
            $null=[IO.Directory]::CreateDirectory("$($fixture.Steam)\userdata\$script:account")
            $target=Get-StudioVideoTarget $fixture
            if ($script:account -eq '601'){
                Assert-FirstCase4 ((Invoke-VideoDefault4) -ceq 'Verified') 'idle before launch'
            } elseif ($script:account -eq '602'){
                $null=Start-PlayerCs4 '' $script:stamp
            } else {
                $null=Start-PlayerCs4 '10.77.40.111:27015' $script:stamp
            }
            Assert-FirstCase4 ((Get-StudioGameHash (Read-StudioGameBytes $target.Path)) -ceq $hash) 'all paths prepare the active profile'
        }
        Assert-FirstCase4 ($calls.Count -eq 2 -and $calls[0] -ceq $hash -and $calls[1] -ceq $hash) 'both launches follow preparation'
    }
    "PASS $checks first video checks. Synthetic Steam profiles only."
} finally {
    $dir=Get-Item -LiteralPath $root -Force
    if ($dir.FullName -cne [IO.Path]::Combine($temp,$name) -or $dir.Name -cnotmatch '^first-video-[0-9a-f]{32}\z' -or
        ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected fixture path. Cleanup skipped.'}
    Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}
