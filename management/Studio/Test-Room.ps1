#Requires -Version 5.1
# Full-room synthetic control test. No pool, child process, network or actual event.
param([string]$AppRoot=$PSScriptRoot)
$ErrorActionPreference='Stop'
. "$AppRoot\App.ps1" -Role Server -Preview
function Check-Room4($ok,[string]$why){if (!$ok){throw $why}}
function Reject-Room4([scriptblock]$action){try{& $action|Out-Null}catch{return};throw 'Expected a stopped operation.'}
function Log-Action {}
function Sample-Add {}
function DataDir {throw 'No event or history storage in room tests.'}
function CheckPrompt {throw 'No interactive approvals in a simulated room.'}
$script:requests=[Collections.Generic.List[object]]::new()
function Run-Job4($kind,$options){
    if ($kind -cne 'Query' -or $options.Action -cnotin 'Status','Join','Message','SetWallpaper','CheckUpdates' -or
        $options.Seat.Address -notlike '192.0.2.*'){throw 'Only simulated room actions are allowed.'}
    $script:requests.Add(@{Kind=$kind;O=$options})
}
function Start-Room4([string]$action='Join') {
    $msg=switch($action){Join{$ui.Event.ServerEndpoint};Message{'Room test only'};default{''}}
    $script:requests.Clear()
    $req=New-RecipientRequest4 $action $msg
    Start-RecipientCheck4 $req
    Check-Room4 ($requests.Count -eq $req.Names.Count -and !@($requests|Where-Object {$_.O.Action -cne 'Status'}).Count) 'Review each intended seat exactly once.'
    return $req
}
function Complete-RoomChecks4($Except=''){
    # Replies return in reverse order and a failed seat may be the last one.
    $all=$requests.ToArray()
    for ($i=$all.Count-1;$i -ge 0;$i--){
        $entry=$all[$i]
        $n=$entry.O.Seat.Host
        $reply=$ui.Status[$n].PSObject.Copy()
        if ($n -ceq $Except){$reply.Ok=$false;$reply.Detail='Unreachable pilot'}
        Complete-Job4 $entry @{Success=$true;Data=@($reply)}
    }
}
function Room-Idle4{
    $ui.Idle=@{}
    foreach ($n in $ui.Selected){$ui.Idle[$n]=$true}
}
try {
    Check-Room4 (!$ui.Pool -and $ui.Demo -and $ui.Seats.Count -eq 10) 'Expected the isolated preview.'
    $seed=$ui.Status['PC-03']
    $ui.Seats=@(foreach($i in 1..15){
        $n='PC-{0:00}' -f $i
        $s=$seed.PSObject.Copy()
        $s.Host=$n;$s.Games='';$s.Cpu=$i*6;$s.BootId=[string](1798121000+$i)
        $s.Assignment=if ($i -le 10){'Matched'}else{'Unassigned'}
        $s|Add-Member -NotePropertyName MapHash -NotePropertyValue ('E'*64) -Force
        Save-Reading $n $s $true
        [pscustomobject]@{
            Host=$n;Address="192.0.2.$(100+$i)";Fingerprint="Preview identity $i";Admin='Test'
            EventFingerprint=$ui.Event.Fingerprint;Mac=('02-00-00-01-00-{0:00}' -f $i)
            Group=if($i -le 5){'A'}elseif($i -le 10){'B'}else{'Extra'}
        }
    })
    $ui.MapPin=@{Version='1798128000';Hash=('E'*64)}
    foreach ($width in 819,960,1180,1366,1920){
        $height=if($width -eq 819){566}else{720}
        Resize-Desk $width $height ($width -eq 819)
        foreach($page in $ui.Pages){
            Dispatch page $page
            $size=[Windows.Size]::new($width,$height)
            $w.Content.Width=$width;$w.Content.Height=$height
            $w.Content.Measure($size);$w.Content.Arrange([Windows.Rect]::new(0,0,$width,$height))
            $w.Content.UpdateLayout()
            Check-Room4 ($ui.Body.Children.Count -gt 0 -and $ui.Body.ActualWidth -gt 0 -and $ui.Scroll.ViewportHeight -gt 100) "$page unusable at $width."
            Check-Room4 ($ui.Scroll.ExtentWidth -le $ui.Scroll.ViewportWidth+2) "Horizontal overflow on $page at $width."
        }
    }
    'PASS 15 synthetic seats, all pages at 819 x 566 maximized and at 960, 1180, 1366 and 1920.'
    Dispatch page Games
    Dispatch group None
    Check-Room4 (!$ui.Selected.Count -and !$ui.Focus) 'Clearing left a Games recipient.'
    foreach ($group in 'A','B','Extra'){
        Dispatch group $group
        $expected=@($ui.Seats|Where-Object Group -ceq $group|ForEach-Object Host)
        Check-Room4 ($ui.Selected.Count -eq 5 -and ($ui.Selected -join ',') -ceq ($expected -join ',')) "Incorrect team $group."
        Dispatch page Diagnostics
        Dispatch seat PC-01
        Dispatch page Games
        Check-Room4 (($ui.Selected -join ',') -ceq ($expected -join ',') -and $ui.Focus -cin $expected) 'Inspection crossed teams.'
    }
    'PASS teams and extra seats stay independent of inspection.'
    $ui.Auto=$false;$ui.Demo=$false
    Dispatch group All
    Room-Idle4
    $first=Start-Room4
    Complete-RoomChecks4 PC-01
    Submit-Recipients4
    Check-Room4 ($requests.Count -eq 15 -and !$ui.Approvals.Count -and !$ui.Idle.Count -and
        @($ui.Outcomes.Values|Where-Object State -ceq Stopped).Count -eq 15) 'A failed last check must stop the entire batch.'
    $ui.Status['PC-01'].Ok=$true
    Room-Idle4
    $second=Start-Room4
    Complete-RoomChecks4
    $ui.Status['PC-15'].Games='CS2'
    Submit-Recipients4
    Check-Room4 ($requests.Count -eq 15 -and !$ui.Approvals.Count) 'A game starting on an extra seat did not stop dispatch.'
    $ui.Status['PC-15'].Games=''
    Room-Idle4
    $third=Start-Room4
    Dispatch seat PC-15
    Complete-RoomChecks4
    Submit-Recipients4
    Check-Room4 ($requests.Count -eq 15 -and !$ui.PendingAction -and !$ui.Approvals.Count -and
        @($ui.Outcomes.Values|Where-Object State -eq Cancelled).Count -eq 15) 'Cancelled checks completed into an action.'
    'PASS one late failure, a game starting on the last seat and a changed recipient set all stop dispatch.'
    Dispatch group All
    Room-Idle4
    $current=Start-Room4
    Complete-RoomChecks4
    Submit-Recipients4
    $jobs=@($requests|Where-Object {$_.O.Action -ceq 'Join'})
    Check-Room4 ($jobs.Count -eq 15 -and $ui.Approvals.Count -eq 15 -and !$ui.Idle.Count) 'Expected 15 Join requests and restored protection.'
    Check-Room4 (@($ui.Outcomes.Values|Where-Object {$_.State -ceq 'Pending' -and $_.Detail -like "*$($ui.Event.ServerEndpoint)"}).Count -eq 15) 'Each pending Join should identify its destination.'
    $seen=@{}
    for ($i=$jobs.Count-1;$i -ge 0;$i--){
        $j=$jobs[$i];$n=$j.O.Seat.Host
        Check-Room4 (!$seen[$n] -and $j.O.ExpectedBoot -ceq $ui.Status[$n].BootId -and $j.O.Message -ceq $ui.Event.ServerEndpoint -and
            $j.O.Authority[$n] -ceq $current.Id -and $j.O.MapStamp -ceq ('1798128000.'+'E'*64)) "Mismatched or duplicate action for $n."
        $seen[$n]=$true
        $record=@{Host=$n;Ok=$n -cne 'PC-02';Detail="CS2 connected to $($ui.Event.ServerEndpoint)."}
        if (!$record.Ok){$record.Detail='Connection unconfirmed. Check CS2 on the station.'}
        Complete-Job4 $j @{Success=$n -cne 'PC-13';Problem='Connection lost';Data=@($record)}
    }
    Check-Room4 ($ui.Outcomes['PC-02'].State -ceq 'Check in CS2' -and $ui.Outcomes['PC-13'].State -ceq 'Check locally' -and
        @($ui.Outcomes.Values|Where-Object State -eq Connected).Count -eq 13 -and !$ui.Approvals.Count -and $requests.Count -eq 30) 'Lost replies, duplicate requests or incorrect outcomes.'
    'PASS 15 unique Join requests with exact boot, assignment and address, 13 connections, one unconfirmed result and one lost reply without retry.'
    Dispatch group B
    Room-Idle4
    $msg=Start-Room4 Message
    Complete-RoomChecks4
    Submit-Recipients4
    $recipients=@($requests|Where-Object {$_.O.Action -eq 'Message'}|ForEach-Object {$_.O.Seat.Host})
    Check-Room4 (($recipients -join ',') -ceq 'PC-06,PC-07,PC-08,PC-09,PC-10') 'Message leaked across teams.'
    Dispatch protect
    Check-Room4 (!$ui.Approvals.Count -and !($requests[-1].O.Authority.Count)) 'Queued actions remain after protection.'
    Dispatch group All
    Room-Idle4
    $pattern=Start-Room4 SetWallpaper
    Complete-RoomChecks4
    $pattern.Expires=[datetime]::UtcNow.AddSeconds(-1)
    Submit-Recipients4
    Check-Room4 ($requests.Count -eq 15 -and !$ui.Approvals.Count -and !$ui.Idle.Count) 'Expired wallpaper action reached a station.'
    Room-Idle4
    $ui.Status['PC-10'].MapHash='D'*64
    Reject-Room4 {New-RecipientRequest4 Join $ui.Event.ServerEndpoint}
    'PASS team B only, revoked tickets, expired 15-seat approval and stale Steam assignment.'
} finally {$ui.Demo=$true;$w.Close()}
