#Requires -Version 5.1
# Opt-in continuity test for one enrolled station. Only roster, route and Status reads are permitted.
[CmdletBinding()]
param([string]$AppRoot,
    [Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat,
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-F]{64}\z')][string]$ExpectedClient,
    [ValidateRange(3,30)][int]$PollCycles=6,
    [switch]$SuppressFirstReply)
$ErrorActionPreference='Stop'
if (!$AppRoot){$AppRoot=$PSScriptRoot}
. "$AppRoot\App.ps1" -Role Server
$pilot=$Seat
$ui.Auto=$false
$ui.Pool=[runspacefactory]::CreateRunspacePool(1,6)
$ui.Pool.Open()
$base=Join-Path ([IO.Path]::GetTempPath()) ('pilot-recovery-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $base
function DataDir {return $base}
$runActual=(Get-Command Run-Job4).ScriptBlock
$completeActual=(Get-Command Complete-Job4).ScriptBlock
$script:requests=0
$script:received=0
$script:withheld=$false
$script:unsafeRequest=$false
function Run-Job4($kind,[hashtable]$options){
    if ($kind -ceq 'Query' -and $options.Seat.Host -ceq $script:pilot -and $options.Action -ceq 'Status' -and
        !$options.DuringScan -and $ui.Seats.Count -eq 1 -and $ui.Seats[0].Host -ceq $script:pilot -and
        $script:requests -eq $script:received){
        $script:requests++
    }elseif($kind -cnotin 'Roster','Routes'){
        $script:unsafeRequest=$true
        throw 'Only one status read on the named pilot is allowed.'
    }
    & $script:runActual $kind $options
}
function Complete-Job4($job,$result) {
    if ($job.Kind -eq 'Query'){
        $script:received++
        if ($script:SuppressFirstReply -and $script:received -eq 2 -and $result.Success){
            $reply=@($result.Data)[-1]
            if ($reply.Ok -and $reply.Host -ceq $script:pilot -and $reply.ClientBuild -ceq $script:ExpectedClient){
                # Drop the response locally. Do not disturb the real network or station.
                $script:withheld=$true
                $result=@{Success=$false;Problem='Synthetic missed reply in isolated test state.';Data=@()}
            }
        }
    }
    & $script:completeActual $job $result
}
function Wait-Reply4([int]$Count){
    $end=(Get-Date).AddSeconds(110)
    do{
        Tick-Studio
        if ($script:unsafeRequest -or $ui.PendingAction -or $ui.Approvals.Count -or $ui.Idle.Count -or $ui.Rollout){
            throw 'Unexpected request, selection protection or approval.'
        }
        if ((Get-Date) -ge $end){throw 'Timed out before the next dashboard reading.'}
        Start-Sleep -Milliseconds 250
    } while($script:received -lt $Count -or (Busy4))
    if ($script:requests -ne $Count -or $script:received -ne $Count -or $ui.Seats.Count -ne 1 -or
        $ui.Selected.Count -ne 1 -or $ui.Selected[0] -cne $script:pilot -or $ui.Seats[0].Host -cne $script:pilot -or
        !$ui.Event.KeyLoaded -or !$ui.Times[$script:pilot]){throw 'Wrong recipient, request count or reply.'}
}
try{
    Read-Roster4
    Wait-Reply4 1
    $initial=$ui.Status[$pilot]
    if (!$initial.Ok -or $initial.Host -cne $pilot -or $initial.ClientBuild -cne $ExpectedClient -or
        $initial.BootId -cnotmatch '^[1-9][0-9]{9}\z' -or $initial.Protocol -cne '4.1'){throw "Start with verified live pilot status. $(Protect-ReportText4 $initial.Detail)"}
    $key=Get-MaintenanceKey4 (Get-Seat4 $pilot)
    $last=$ui.Times[$pilot]
    $ui.Page='Monitoring'
    $ui.Auto=$true
    $late=0;$resumed=0;$offline=$false
    for ($i=1;$i -le $PollCycles;$i++){
        $before=$ui.GameAt[$pilot]
        Wait-Reply4 ($i+1)
        $elapsed=($ui.Times[$pilot]-$last).TotalSeconds
        if ($elapsed -le 0){throw 'No fresh dashboard timestamp.'}
        $last=$ui.Times[$pilot]
        $current=$ui.Status[$pilot]
        $state=Get-State $pilot
        $games=@(Get-ReportRows4 exportGames)
        if ($current.Host -cne $pilot){throw 'Wrong seat.'}
        if ($current.Ok){
            if ($current.ClientBuild -cne $ExpectedClient -or $current.BootId -cne $initial.BootId -or
                $state -cnotin 'Review','Online' -or @($games|Where-Object {$_.Title -in 'CS2','VALORANT','Fortnite' -and $_.LocalCheckUTC}).Count -ne 3){
                throw 'Unverified station or missing fresh game status.'
            }
            $result=if($offline){$resumed++;'Recovered'}else{'Live'}
            $offline=$false
        }else{
            if ($state -cne 'Offline' -or (Readiness $pilot) -cne 'FAIL' -or $ui.Servicing[$key] -or $ui.ExpiredService[$key] -or
                $ui.Reports[$pilot] -or $ui.UpdateAt[$pilot] -or $ui.Infos[$pilot] -or $games.Count -ne 1 -or
                $games[0].Title -cne 'Games' -or $games[0].Reading -cne 'Offline' -or $games[0].Build -or $games[0].OnlineCheckUTC -or
                ($games[0].LocalCheckUTC -and (!$before -or $games[0].LocalCheckUTC -cne $before.ToUniversalTime().ToString('o')))){throw 'Lost contact preserved live data.'}
            if($i -eq 1 -and $script:withheld){$result='Synthetic missed reply'}
            elseif($current.Detail -like '*timed out*'){$late++;$result='Live timeout'}
            else{throw "Stopped after a non-timeout failure at poll $i. Check the station and trust locally. $(Protect-ReportText4 $current.Detail)"}
            $offline=$true
        }
        "Sample $i   $result   $([math]::Round($elapsed,1)) s   $($ui.Route)   Seat protected"
    }
    $ui.Auto=$false
    if ($offline -or ($SuppressFirstReply -and !$script:withheld) -or (($late -or $script:withheld) -and !$resumed)){throw 'Missing a verified return to live status.'}
    "PASS $PollCycles status cycles. Real timeouts $late. Simulated loss $script:withheld. Recoveries $resumed. No actions, approvals or stale game results."
}finally{
    $ui.Pool.Dispose()
    $w.Close()
    if ([IO.Path]::GetDirectoryName($base) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($base) -cnotmatch '^pilot-recovery-[a-f0-9]{32}\z' -or
        (Resolve-Path -LiteralPath $base).Path -ine $base -or
        ([IO.File]::GetAttributes($base) -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected test folder.'}
    $entries=@(Get-ChildItem -LiteralPath $base -Force)
    if (@($entries | Where-Object {$_.PSIsContainer -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $_.Name -cnotmatch '^(?:activity-\d{8}|trend-[A-F0-9]{20})\.jsonl\z'}).Count){throw 'Inspect unexpected test output.'}
    foreach($entry in $entries){Remove-Item -LiteralPath $entry.FullName -ErrorAction Stop}
    [IO.Directory]::Delete($base,$false)
}
