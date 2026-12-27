#Requires -Version 5.1
# Synthetic lists and Steam indicators only. Never read a live station, launcher or registry.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
. "$PSScriptRoot\Sensors.ps1"

function Check-Flexible4($Condition,$Message) {
    if (!$Condition) {throw $Message}
}
function Refuse-Flexible4([scriptblock]$Body) {
    try {$null=& $Body}
    catch {
        if ($_.FullyQualifiedErrorId -cne $_.Exception.Message) {throw}
        return
    }
    throw "Unexpected acceptance of $Body"
}

$root=Join-Path ([IO.Path]::GetTempPath()) ('flexible-'+[guid]::NewGuid().ToString('N'))
$csv="$root\source.csv"
$seats="$root\Seats"
$fixture=@{Seat='PC-01';Apps=@{steam=@(404)};Version='1798128000';File='';Cases=0}
$mockKey=[pscustomobject]@{Values=@{pid=404;ActiveUser=101}}
$mockKey | Add-Member -MemberType ScriptMethod -Name GetValueKind -Value {param($Name) 'DWord'}
$mockKey | Add-Member -MemberType ScriptMethod -Name GetValue -Value {param($Name) $this.Values[$Name]}
function Get-StationData4($Child) {
    if ($Child -cne 'Seats') {throw 'Unexpected request for station data.'}
    return $seats
}
function Get-StudioAppMap {return $fixture.Apps}
function Get-StudioSteamSignal($Apps,[long]$Expected,[long[]]$EventAccounts) {
    if (!$Apps.ContainsKey('steam')) {return 'Closed'}
    Get-StudioSteamIndicator $mockKey $Apps.steam $Expected $EventAccounts
}
# Let the real launch check read the current file and reevaluate the current indicator.
$readSeat=(Get-Command Get-StudioSteamSeat -CommandType Function).ScriptBlock
function Get-StudioSteamSeat($Apps) {& $readSeat $Apps $fixture.Seat}
function Set-FixtureList4($Document) {
    if ($fixture.File) {[IO.File]::Delete($fixture.File)}
    $fixture.Stamp="$($fixture.Version).$($Document.Hash)"
    $fixture.File="$seats\$($fixture.Stamp).csv"
    [IO.File]::WriteAllBytes($fixture.File,$Document.Bytes)
}
function Test-FlexibleCase4($Seat,[int]$Active,$Signal,$Assignment,$Status,[bool]$Flexible,[int]$ProcessId=404) {
    $fixture.Seat=$Seat
    $fixture.Apps=if ($ProcessId) {@{steam=@($ProcessId)}} else {@{}}
    $mockKey.Values.ActiveUser=$Active
    $row=Get-StudioSteamSeat $fixture.Apps
    Check-Flexible4 ($row.Signal -ceq $Signal -and $row.Assignment -ceq $Assignment -and
        $row.Check.Status -ceq $Status -and $row.Flexible -is [bool] -and $row.Flexible -eq $Flexible) "Unexpected $Seat result for $Assignment"
    Check-Flexible4 (($row | ConvertTo-Json -Compress -Depth 4) -notmatch '765611979602|/profiles/|4294967294|62154988') 'Steam identifiers in status'
    if ($Status -ceq 'PASS' -and $Signal -ceq 'Account active') {
        $verified=Assert-PlayerAccount4 $fixture.Stamp
        Check-Flexible4 ($verified.Assignment -ceq $Assignment) 'Launch disagrees with seat status'
    } else {
        Refuse-Flexible4 {Assert-PlayerAccount4 $fixture.Stamp}
    }
    $fixture.Cases++
}

$null=[IO.Directory]::CreateDirectory($seats)
try {
    $rows=@('Seat,PublicProfileURL')+@(foreach ($i in 1..10) {
        $account=if ($i -eq 10) {4294967294L} else {100+$i}
        'PC-{0:00},https://steamcommunity.com/profiles/{1}' -f $i,(76561197960265728L+$account)
    })
    [IO.File]::WriteAllLines($csv,[string[]]$rows)
    $source=Get-SeatDocument4 $csv
    $doc=New-FlexibleSignIn4 $source @('PC-10','PC-01')
    $again=New-FlexibleSignIn4 $source @('PC-01','PC-10')
    Check-Flexible4 ($doc.Hash -ceq $again.Hash -and $doc.Hash -cne $source.Hash -and
        $doc.Hash -ceq (Get-StudioGameHash $doc.Bytes) -and $doc.Count -eq 10 -and
        $doc.Flexible -is [string[]] -and ($doc.Flexible -join ',') -ceq 'PC-01,PC-10') 'Flexible list should be deterministic'
    $all=New-FlexibleSignIn4 $source @(1..10 | ForEach-Object {'PC-{0:00}' -f $_})
    Check-Flexible4 ($all.Flexible.Count -eq 10 -and $all.Hash -cne $doc.Hash) 'All ten seats may be flexible'
    $lines=[Text.Encoding]::ASCII.GetString($doc.Bytes).TrimEnd() -split '\r?\n'
    Check-Flexible4 ($lines[0] -ceq 'Seat,PublicProfileURL,Mode') 'Missing mode header'
    Set-FixtureList4 $doc
    $installed=Read-SeatMap4
    Check-Flexible4 ($installed.Count -eq 10 -and ($installed.Flexible -join ',') -ceq 'PC-01,PC-10') 'Installed list lost modes'
    foreach ($i in 1..10) {
        $name='PC-{0:00}' -f $i
        $mode=if ($i -in 1,10) {'Flexible'} else {'Event'}
        Check-Flexible4 ($installed.Map[$name] -eq $source.Map[$name] -and $lines[$i].EndsWith(",$mode")) "Lost ID or mode on $name"
    }
    Test-FlexibleCase4 PC-01 101 'Account active' Matched PASS $true
    Test-FlexibleCase4 PC-01 62154988 'Account active' 'Player account' PASS $true
    Refuse-Flexible4 {Assert-PlayerAccount4 ("1798128001."+$doc.Hash)}
    Refuse-Flexible4 {Assert-PlayerAccount4 ($fixture.Version+'.'+$source.Hash)}
    & {
        $stale=Get-StudioSteamSeat $fixture.Apps
        function Get-StudioSteamSeat($Apps) {return $stale}
        $stale.Flexible=$false
        Refuse-Flexible4 {Assert-PlayerAccount4}
        $stale.Flexible='True'
        Refuse-Flexible4 {Assert-PlayerAccount4}
        $stale.Flexible=$true
        $stale.Version=''
        Refuse-Flexible4 {Assert-PlayerAccount4}
        $stale.Version=$fixture.Version
        $stale.Hash=''
        Refuse-Flexible4 {Assert-PlayerAccount4}
    }
    # Each other seat's event account stays blocked, including a signed DWORD above 2^31.
    foreach ($id in @(102..109)+@(-2)) {
        Test-FlexibleCase4 PC-01 $id 'Account mismatch' 'Wrong account' FAIL $true
    }
    Test-FlexibleCase4 PC-10 -2 'Account active' Matched PASS $true
    Test-FlexibleCase4 PC-01 0 'Sign-in required' 'Signed out' REVIEW $true
    Test-FlexibleCase4 PC-01 101 Closed 'Steam closed' REVIEW $true 0
    Test-FlexibleCase4 PC-01 62154988 Running Unknown REVIEW $true 777
    Test-FlexibleCase4 PC-02 102 'Account active' Matched PASS $false
    Test-FlexibleCase4 PC-02 62154988 'Account mismatch' 'Wrong account' FAIL $false
    Test-FlexibleCase4 PC-02 101 'Account mismatch' 'Wrong account' FAIL $false

    Refuse-Flexible4 {New-FlexibleSignIn4 $source @()}
    Refuse-Flexible4 {New-FlexibleSignIn4 $source @('PC-01','PC-01')}
    Refuse-Flexible4 {New-FlexibleSignIn4 $source @('PC-11')}
    Refuse-Flexible4 {New-FlexibleSignIn4 $source @('pc-02')}
    Refuse-Flexible4 {New-FlexibleSignIn4 $doc @('PC-02')}
    $changed=Get-SeatDocument4 $csv
    $changed.Map['PC-02']=444
    Refuse-Flexible4 {New-FlexibleSignIn4 $changed @('PC-01')}
    Refuse-Flexible4 {Get-SeatDocument4 $fixture.File $source.Hash}
    foreach ($badRow in 'PC-02,,Player','PC-02,,Flexible','PC-02,76561197960265830,Other',
            'PC-02,76561197960265830,flexible','PC-02,76561197960265830,event','PC-02,76561197960265829,Event','PC-02,76561197960265830') {
        $broken=$lines.Clone()
        $broken[2]=$badRow
        [IO.File]::WriteAllLines($csv,[string[]]$broken)
        Refuse-Flexible4 {Get-SeatDocument4 $csv}
    }
    [IO.File]::WriteAllBytes($fixture.File,$source.Bytes)
    Test-FlexibleCase4 PC-01 101 'Account active' 'Invalid map' REVIEW $false
    [IO.File]::Delete($fixture.File)
    Test-FlexibleCase4 PC-01 62154988 'Account active' 'Invalid map' REVIEW $false

    # Two-column maps retain strict assignments and explicit player seats.
    Set-FixtureList4 $source
    Test-FlexibleCase4 PC-01 101 'Account active' Matched PASS $false
    Test-FlexibleCase4 PC-01 62154988 'Account mismatch' 'Wrong account' FAIL $false
    $mixed=New-MixedSignIn4 $source @('PC-01')
    Refuse-Flexible4 {New-FlexibleSignIn4 $mixed @('PC-02')}
    Set-FixtureList4 $mixed
    Test-FlexibleCase4 PC-01 62154988 'Account active' Unassigned PASS $false
    Test-FlexibleCase4 PC-02 62154988 'Account mismatch' 'Wrong account' FAIL $false
    "PASS flexible Steam lists, validation, legacy fallback and $($fixture.Cases) seat and launch checks."
} finally {
    if ($fixture.File) {[IO.File]::Delete($fixture.File)}
    [IO.File]::Delete($csv)
    [IO.Directory]::Delete($seats)
    [IO.Directory]::Delete($root)
}
