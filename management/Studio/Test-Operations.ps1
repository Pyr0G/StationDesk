$ErrorActionPreference='Stop'
. "$PSScriptRoot\App.ps1" -Role Server -Preview
function Confirm-Test($test,$reason){if(!$test){throw $reason}}
function Expect-Stop([scriptblock]$body){$blocked=$false;try{&$body}catch{$blocked=$true};if(!$blocked){throw "Allowed $body"}}
Dispatch page Games
Dispatch group A
Dispatch seat PC-01
Confirm-Test ($ui.Focus -ceq 'PC-02' -and 'PC-01' -notin $ui.Selected) 'Focus followed a removed PC'
Dispatch group None
Confirm-Test (!$ui.Focus -and !$ui.Selected.Count) 'Clear left stale recipients'
Dispatch seat PC-03
Dispatch page Diagnostics
Dispatch seat PC-08
Confirm-Test ($ui.Focus -eq 'PC-08' -and ($ui.Selected -join ',') -ceq 'PC-03') 'Inspection changed recipients'
Dispatch page Games
Confirm-Test ($ui.Focus -ceq 'PC-03') 'Inspection contaminated Games'
$ui.Idle['PC-03']=$true
& {
    $prior=$ui.Status['PC-03']
    $flex=$prior.PSObject.Copy()
    $ui.Status['PC-03']=$flex
    try {
        $action=New-RecipientRequest4 PublishMap
        $action.RequiresFlexible=$true
        $flex|Add-Member -NotePropertyName Flexible -NotePropertyValue $null -Force
        Expect-Stop {Assert-CurrentRecipients4 $action}
        $flex.Flexible=$false
        Assert-CurrentRecipients4 $action
        $flex.Assignment='Player account'
        $flex|Add-Member -NotePropertyName MapHash -NotePropertyValue ('A'*64) -Force
        Expect-Stop {Assert-Eligible @('PC-03') Launch}
        $flex.Flexible=$true
        foreach($op in 'Launch','Join','ApplyVideo','RestoreVideo'){Assert-Eligible @('PC-03') $op}
        $queued=New-RecipientRequest4 Launch
        $flex.MapHash='B'*64
        Expect-Stop {Assert-CurrentRecipients4 $queued}
        $flex.MapHash='A'*64
        $flex.SteamState='Sign-in required'
        Expect-Stop {Assert-CurrentRecipients4 $queued}
        $flex.SteamState='Account mismatch';$flex.Assignment='Wrong account'
        Expect-Stop {Assert-CurrentRecipients4 $queued}
        $flex.SteamState='Account active';$flex.Assignment='Matched'
        Assert-CurrentRecipients4 $queued
        'PASS Flexible compatibility, account checks and list changes'
    } finally {$ui.Status['PC-03']=$prior}
}
$req=New-RecipientRequest4 Join $ui.Event.ServerEndpoint
$ui.Event.ServerEndpoint='192.0.2.2:27015'
Expect-Stop {Assert-CurrentRecipients4 $req}
$req=New-RecipientRequest4 PublishPreset
$pin=$ui.Status['PC-03'].PresetHash
$ui.Status['PC-03'].PresetHash='F'*64
Expect-Stop {Assert-CurrentRecipients4 $req}
$ui.Status['PC-03'].PresetHash=$pin
'PASS recipient preflight rejects a changed preset'
$req=New-RecipientRequest4 Launch
$client=$ui.Status['PC-03'].ClientBuild
$ui.Status['PC-03'].ClientBuild='E'*64
Expect-Stop {Assert-CurrentRecipients4 $req}
$ui.Status['PC-03'].ClientBuild=$client
'PASS recipient preflight rejects a same-boot package replacement'
$old=$ui.Seats[2].Fingerprint
$ui.Seats[2].Fingerprint='changed'
Expect-Stop {Assert-CurrentRecipients4 $req}
$ui.Seats[2].Fingerprint=$old
Dispatch seat PC-07
Expect-Stop {Assert-CurrentRecipients4 $req}
$ui.Idle['PC-07']=$true
$ui.Status['PC-03'].Assignment='Unknown'
Expect-Stop {Assert-Eligible @('PC-03') Launch}
$ui.Status['PC-03'].Assignment='Matched'
$ui.Demo=$false;$ui.Auto=$false
function Log-Action($key,$value){}
$script:sent=@()
function Run-Job4($kind,$options){$script:sent+=@{Kind=$kind;O=$options}}
function Check-Targets4 {
    $script:sent=@()
    Start-RecipientCheck4 (New-RecipientRequest4 Launch)
    Confirm-Test ($sent.Count -eq 2 -and @($sent|Where-Object {$_.O.Action -ne 'Status'}).Count -eq 0) 'Sent without verifying all targets'
    foreach ($j in $sent){Complete-Recipient4 $j @{Success=$true;Data=@($ui.Status[$j.O.Seat.Host])}}
}
Check-Targets4
$ui.Status['PC-07'].Games='CS2'
Submit-Recipients4
Confirm-Test ($sent.Count -eq 2 -and $ui.Outcomes['PC-03'].State -eq 'Stopped') 'Game race'
$ui.Status['PC-07'].Games=''
foreach ($n in $ui.Selected){$ui.Idle[$n]=$true}
Check-Targets4
Dispatch protect
Submit-Recipients4
Confirm-Test ($sent.Count -eq 2 -and !$ui.Approvals.Count) 'Guard did not cancel preflight'
foreach ($n in $ui.Selected){$ui.Idle[$n]=$true}
Check-Targets4
Submit-Recipients4
Confirm-Test ($sent.Count -eq 4 -and (($sent[2..3]|ForEach-Object {$_.O.Seat.Host}) -join ',') -ceq 'PC-03,PC-07') 'Wrong recipients'
Confirm-Test ($sent[2].O.ExpectedClient -ceq $client -and $client.Length -eq 64) 'Client release stamp was lost at dispatch'
Confirm-Test ($ui.Approvals.Count -eq 2 -and !$ui.Idle.Count) 'Missing tickets or stale idle status'
Dispatch protect
Confirm-Test (!$sent[2].O.Authority.Count) 'Queued authority survived protection'
$ui.Idle['PC-03']=$true
$ui.Reports['PC-03']=@{Time=Get-Date;Rows=@()}
$ui.Status['PC-03']|Add-Member -NotePropertyName BootId -NotePropertyValue '1798100000' -Force
$again=$ui.Status['PC-03'].PSObject.Copy()
$again.BootId='1798100100'
$ui.Selected=@('PC-03')
$req=New-RecipientRequest4 SetIdle
$ui.Status['PC-03'].BootId=$again.BootId
Expect-Stop {Assert-CurrentRecipients4 $req}
$ui.Status['PC-03'].BootId='1798100000'
$ui.BatchId='current'
$ui.Approvals['PC-03']='current'
$ui.Outcomes['PC-03']=@{State='Pending'}
Complete-Recipient4 @{Kind='Terminal';O=@{Seat=$ui.Seats[2];Ticket='previous';Action='SSH'}} @{Success=$true;Data=@('Finished')}
Confirm-Test ($ui.Approvals['PC-03'] -eq 'current' -and $ui.Outcomes['PC-03'].State -eq 'Pending') 'Old terminal cancelled or hid a newer approval'
Dispatch seat PC-07
Confirm-Test (!$ui.Approvals.Count) 'Queued authority survived a changed recipient set'
'PASS boot-bound request, late terminal exit and cancellation after dispatch'
$key=Get-MaintenanceKey4 (Get-Seat4 'PC-03')
$ui.Servicing[$key]=@{Hardware=@{Ok=$true}}
function Sample-Add {}
Save-Reading PC-03 $again
Confirm-Test (!$ui.Idle['PC-03'] -and !$ui.Reports['PC-03'] -and !$ui.Servicing[$key]) 'Restart retained an unsafe approval or report'
$ui.Selected=@('PC-03')
$ui.Idle['PC-03']=$true
$ui.Servicing[$key]=@{Hardware=@{Ok=$true}}
$ui.Reports['PC-03']=@{Time=Get-Date;Rows=@()}
$upgrade=$again.PSObject.Copy()
$upgrade.ClientBuild='B'*64
Save-Reading PC-03 $upgrade
Confirm-Test (!$ui.Idle['PC-03'] -and !$ui.Reports['PC-03'] -and !$ui.Servicing[$key]) 'Client upgrade retained approval or report'
$ui.Idle['PC-03']=$true
$script:pinCalls=0
function Save-ApprovedMapPin4 {$script:pinCalls++}
$script:sent=@()
Start-RecipientCheck4 (New-RecipientRequest4 PublishMap)
Cancel-Recipients4
Submit-Recipients4
Confirm-Test ($pinCalls -eq 0 -and $sent.Count -eq 1) 'Cancelled review changed map'
Start-RecipientCheck4 (New-RecipientRequest4 PublishMap)
Complete-Recipient4 $sent[-1] @{Success=$false;Data=@()}
Submit-Recipients4
Confirm-Test ($pinCalls -eq 0 -and $sent.Count -eq 2) 'Failed preflight changed map'
$ui.Idle['PC-03']=$true
Start-RecipientCheck4 (New-RecipientRequest4 PublishMap)
Complete-Recipient4 $sent[-1] @{Success=$true;Data=@($ui.Status['PC-03'])}
Submit-Recipients4
Confirm-Test ($pinCalls -eq 1 -and $sent.Count -eq 4 -and $sent[-1].O.Action -ceq 'PublishMap') 'Missing successful dispatch and pin'
'PASS cancelled and failed preflights preserve event pin, confirmed distribution saves it once'
$ui.Times['PC-03']=(Get-Date).AddSeconds(-130)
Expect-Stop {Assert-Eligible @('PC-03') Message}
'PASS selection, clear, inspection, changed target, endpoint, account, protection, freshness and per-seat dispatch'
