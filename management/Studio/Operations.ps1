# Selection, inspection and dispatch use the same validated roster. A monitoring
# click is never an implicit change of recipients.
function Test-StaleMap4($Row) {
    return ($ui.Server -and $ui.MapPin -and $Row.Host -cmatch '^PC-(0[1-9]|10)$' -and
        ($Row.MapHash -cne $ui.MapPin.Hash -or $Row.MapVersion -cne $ui.MapPin.Version))
}
function Sync-Selection4 {
    if (!$ui.Server){return}
    $names=@($ui.Seats | ForEach-Object Host)
    $ui.Selected=@($names | Where-Object {$_ -cin $ui.Selected})
    if ($ui.Page -in 'Monitoring','Diagnostics') {
        if ($ui.Inspect -cnotin $names){$ui.Inspect=if($ui.Selected.Count){$ui.Selected[0]}else{$names[0]}}
        $ui.Focus=[string]$ui.Inspect
    } elseif ($ui.Focus -cnotin $ui.Selected) {$ui.Focus=[string]$ui.Selected[0]}
}

function Get-RecipientStamp4($Names) {
    $rows=foreach($n in $Names){
        $matches4=@($ui.Seats|Where-Object Host -ceq $n)
        if ($matches4.Count -ne 1) {throw "$n is missing or duplicated. Refresh the roster."}
        $s=$matches4[0]
        if (!$s.Fingerprint -or !$s.Address -or !$s.Mac -or $s.EventFingerprint -cne $ui.Event.Fingerprint){
            throw "$n identity changed. Read the event again."
        }
        "$($s.Host)|$($s.Group)|$($s.Address)|$($s.Mac)|$($s.Admin)|$($s.Fingerprint)|$($s.EventFingerprint)"
    }
    return ($rows -join ';')
}
function Assert-CurrentRecipients4($Request) {
    if (!$ui.Event.KeyLoaded -or ($Request.Names -join ',') -cne ($ui.Selected -join ',') -or
        (Get-RecipientStamp4 $Request.Names) -cne $Request.Stamp){
        throw "Recipients or event changed. Review $($Request.Names -join ', ') again."
    }
    if ($Request.Action -eq 'Join' -and (!$Request.Message -or $Request.Message -cne $ui.Event.ServerEndpoint)){
        throw 'CS2 destination changed. Review the endpoint again.'
    }
    if ([datetime]::UtcNow -ge $Request.Expires){throw 'Confirmation expired. Refresh and review the recipients again.'}
    Assert-Eligible $Request.Names $Request.Action
    foreach ($n in $Request.Names){
        if ($Request.Action -ceq 'PublishMap' -and $Request.RequiresFlexible -and $ui.Status[$n].Flexible -isnot [bool]){
            throw "$n needs a matching StationDesk Client with Flexible sign-in. Update the client and refresh before publishing."
        }
        if ($Request.Clients -and [string]$Request.Clients[$n] -cne [string]$ui.Status[$n].ClientBuild){
            throw "$n client package changed. Review the installation before approving actions."
        }
        if ([string]$Request.Boots[$n] -cne [string]$ui.Status[$n].BootId){
            throw "$n restarted or its boot time is unavailable. Review the station again."
        }
        if ($Request.Presets -and $Request.Presets[$n] -and $Request.Presets[$n] -cne $ui.Status[$n].PresetHash){
            throw "$n preset changed. Review the current package before continuing."
        }
        if ($Request.Stamps[$n] -and $Request.Stamps[$n] -cne "$($ui.Status[$n].MapVersion).$($ui.Status[$n].MapHash)"){
            throw "$n assignment changed. Refresh first."
        }
    }
}
function New-RecipientRequest4($Action,[string]$Message='',$Payload=$null) {
    $names=@($ui.Selected)
    Assert-Eligible $names $Action
    $req=@{Names=$names;Stamp=Get-RecipientStamp4 $names;Action=$Action;Message=$Message;Payload=$Payload
        Stamps=@{};Boots=@{};Clients=@{};Presets=@{};Expires=[datetime]::UtcNow.AddSeconds(120);Id=[guid]::NewGuid().ToString('N')}
    foreach($n in $names){
        $req.Boots[$n]=[string]$ui.Status[$n].BootId
        $req.Clients[$n]=[string]$ui.Status[$n].ClientBuild
    }
    if ($Action -in 'Apply','Restore','EnableDefault','DisableDefault','PublishPreset','RollbackPreset','ApplyVideo','RestoreVideo'){
        foreach ($n in $names){
            if ($ui.Status[$n].PresetHash -cnotmatch '^[A-F0-9]{64}\z'){throw "$n needs an approved local preset. Inspect the client and refresh."}
            $req.Presets[$n]=$ui.Status[$n].PresetHash
        }
    }
    if ($Action -in 'Launch','Join','ApplyVideo','RestoreVideo'){
        foreach($n in $names){$req.Stamps[$n]="$($ui.Status[$n].MapVersion).$($ui.Status[$n].MapHash)"}
    }
    Assert-CurrentRecipients4 $req
    return $req
}
function Set-Outcome4($Name,$Action,$State,$Detail) {
    $ui.Outcomes[$Name]=[pscustomobject]@{Seat=$Name;Action=$Action;State=$State;Detail=$Detail;At=Get-Date}
    $ui.Dirty=$true
}
function Stop-Approval4($Name) {
    if($ui.Approvals){$ui.Approvals.Remove($Name)}
    $ui.Idle.Remove($Name)
}
function Start-RecipientCheck4($Request) {
    if($ui.Demo -or (Busy4) -or $ui.PendingAction){throw 'Finish the pending checks before sending an action.'}
    Assert-CurrentRecipients4 $Request
    $ui.PendingAction=$Request
    $ui.Batch=$Request.Names
    $ui.BatchId=$Request.Id
    $ui.Outcomes=@{}
    $Request.Checked=@{}
    try {
        foreach ($n in $Request.Names) {
            Set-Outcome4 $n $Request.Action 'Checking' 'Verifying current station and session'
            Run-Job4 Query @{Seat=Get-Seat4 $n;Action='Status';CheckId=$Request.Id}
        }
        Notice "Checking all recipients before $($Request.Action). Changing selection cancels this request." $accent
        Render-Page
    } catch {$ui.PendingAction=$null;throw}
}
function Submit-Recipients4 {
    $request=$ui.PendingAction
    if (!$request -or (Busy4)){return}
    $ui.PendingAction=$null
    $op=$request.Action
    try {
        foreach($n in $request.Names){
            if (!$request.Checked[$n]){throw "$n failed the fresh status check. No action sent."}
        }
        Assert-CurrentRecipients4 $request
        # A cancelled or failed all-seat check cannot change the event's list.
        # After dispatch begins, keep one target version even if only some PCs answer.
        if ($op -eq 'PublishMap'){Save-ApprovedMapPin4 $request}
        if ($op -eq 'SetIdle') {
            foreach($n in $request.Names){$ui.Idle[$n]=$true;Set-Outcome4 $n $op 'Idle' 'Player finished. Changes allowed.'}
            Log-Action 'Set idle' ($request.Names -join ', ');Notice 'Idle confirmed on all selected PCs.' $good
            return
        }
        foreach($n in $request.Names){
            $ui.Approvals[$n]=$request.Id
            $options=@{Seat=Get-Seat4 $n;Action=$op;Message=$request.Message;Payload=$request.Payload
                Authority=$ui.Approvals;Ticket=$request.Id;ExpectedBoot=$request.Boots[$n];ExpectedClient=$request.Clients[$n];Expires=$request.Expires;MapStamp=$request.Stamps[$n];PresetStamp=$request.Presets[$n]}
            $kind=switch($op){'RDP'{'Desktop'};{$_ -in 'SSH','SFTP'}{'Terminal'};default{'Query'}}
            if ($kind -eq 'Desktop'){$options.Thumbprint=$request.Payload}
            if ($kind -eq 'Terminal'){$options.Confirmation=$request.Message}
            $waiting=if ($op -eq 'Join'){"Waiting for CS2 to connect to $($request.Message)"}else{'Waiting for station response'}
            Set-Outcome4 $n $op 'Pending' $waiting
            Run-Job4 $kind $options
            if ($op -in 'Launch','Join','Restart','Shutdown','RDP'){$ui.Idle.Remove($n)}
        }
        Notice "$op requested for $($request.Names -join ', '). Check each result."
    } catch {
        foreach($n in $request.Names){
            Stop-Approval4 $n
            if ($ui.Outcomes[$n].State -eq 'Checking'){Set-Outcome4 $n $op 'Stopped' $_.Exception.Message}
        }
        Notice $_.Exception.Message $bad
        Log-Action "$op stopped" $_.Exception.Message
    }
}
function Cancel-Recipients4 {
    $request=$ui.PendingAction
    $ui.PendingAction=$null
    if ($ui.Rollout){
        $ui.Rollout=$null
        Log-Action 'Rollout stopped' 'Remaining approvals revoked. Check any active job in station history.'
    }
    $ui.Approvals.Clear()
    if ($request){
        foreach($n in $request.Names){Set-Outcome4 $n $request.Action 'Cancelled' 'Cancelled before dispatch'}
        Log-Action "$($request.Action) cancelled" ($request.Names -join ', ')
    }
    Notice 'Pending approvals revoked. Already dispatched operations may still finish.' $accent
}
function Stop-ChangedSelection4 {
    if ($ui.PendingAction -or $ui.Approvals.Count -or $ui.Rollout){Cancel-Recipients4}
}
function Complete-Recipient4($job,$result) {
    $o=$job.O;$n=$o.Seat.Host
    $reply=@($result.Data)[-1]
    if($o.CheckId){
        if($ui.PendingAction.Id -ceq $o.CheckId){$ui.PendingAction.Checked[$n]=($result.Success -and $reply.Ok -and $reply.Host -ceq $n)}
        return
    }
    if(!$o.Ticket -or $o.JobId){return}
    # A terminal can remain open across several later requests. Its completion
    # cannot revoke a newer action or replace the latest request's results.
    if ($ui.Approvals[$n] -ceq $o.Ticket){$ui.Approvals.Remove($n)}
    if ($ui.BatchId -cne $o.Ticket){return}
    if (!$result.Success) {
        Set-Outcome4 $n $o.Action 'Check locally' $result.Problem
        Stop-Approval4 $n
    } elseif ($job.Kind -eq 'Query') {
        if ($o.Action -eq 'Join' -and $reply.Host -ceq $n){
            if ($reply.Ok){Set-Outcome4 $n $o.Action 'Connected' $reply.Detail}
            else {Set-Outcome4 $n $o.Action 'Check in CS2' $reply.Detail;Stop-Approval4 $n}
        } elseif ($reply.Host -cne $n -or !$reply.Ok){Set-Outcome4 $n $o.Action 'Refused' $reply.Detail;Stop-Approval4 $n}
        else {Set-Outcome4 $n $o.Action 'Accepted' $reply.Detail}
    } else {Set-Outcome4 $n $o.Action 'Finished' ([string]$reply)}
}
function Draw-Outcomes4($parent) {
    if (!$ui.Server -or !$ui.Outcomes.Count){return}
    $p=Card $parent 'Latest request'
    if($ui.PendingAction -or $ui.Approvals.Count){Btn (Panel $p wrap) 'Cancel pending requests' cancelBatch $null danger}
    foreach($n in $ui.Batch){
        $row=$ui.Outcomes[$n];if(!$row){continue}
        $r=Panel $p dock '0,4'
        $fg=if($row.State -in 'Idle','Accepted','Finished','Connected'){$good}elseif($row.State -in 'Checking','Pending','Check in CS2'){$accent}else{$bad}
        Txt $r "$n    $($row.Action)" 13 $white SemiBold '0,0,10,0';$r.Children[0].Width=180
        Txt $r $row.State 13 $fg SemiBold '0,0,10,0';$r.Children[1].Width=110
        Txt $r $row.Detail 13 $muted
    }
}
