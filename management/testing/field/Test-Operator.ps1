#requires -Version 5.1
# Disposable fixtures. ssh -G only prints the local command plan. No network or agent connection.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\..\Field\Operator.ps1"
$backend=(Get-Command Get-FieldEvent).Module
$root=Join-Path $PSScriptRoot ('temp-'+[guid]::NewGuid().ToString('N'))
$public=Join-Path $root 'Media'
$private=Join-Path $root 'Private'
[void][IO.Directory]::CreateDirectory($public)
function Check([bool]$Condition,[string]$Label) {if (!$Condition) {throw "FAIL $Label"}; "PASS $Label"}
function Reject([scriptblock]$Probe,[string]$Label) {
    $rejected=$false
    try {& $Probe | Out-Null} catch {$rejected=$true}
    Check $rejected $Label
}
function Get-FixtureKey([byte]$Value) {
    'ssh-ed25519 '+[Convert]::ToBase64String(([Convert]::FromBase64String('AAAAC3NzaC1lZDI1NTE5AAAAIA==')+[byte[]](,$Value*32)))
}
& $backend {
    param($Workspace)
    $script:RootDir=$Workspace
    $script:EventDir=Join-Path $Workspace 'Event'
    $script:FixtureLock='Local\StationDesk-Test-'+[guid]::NewGuid().ToString('N')
    function script:Get-SetupMutexName {return $script:FixtureLock}
    function script:New-Event {'Create'}
    function script:Set-EventIdentity([bool]$Load) {if ($Load) {'LoadKey'} else {'UnloadKey'}}
    function script:Read-Host {throw 'Unexpected prompt.'}
    function script:Assert-PrivatePath([string]$Path) {Assert-PlainPath $Path}
    function script:Assert-ProtectedKey([string]$Path) {
        if ($Path -cne (Join-Path $EventDir 'operator_ed25519')) {throw 'Unexpected key location.'}
    }
    function script:Test-Client {return $true}
    function script:Test-Agent {return $true}
    function script:Test-AgentIdentity([string]$Fingerprint) {return ($Fingerprint -ceq (Get-EventFingerprint))}
    $script:WiredAdapter=[pscustomobject]@{Type='Ethernet';Address='10.77.40.10'}
    $script:WirelessAdapter=[pscustomobject]@{Type='Wireless80211';Address='10.77.40.12'}
    $script:Adapters=@($script:WiredAdapter)
    $script:Bind='10.77.40.10'
    function script:Get-OperatorAdapters {return $script:Adapters}
    function script:Get-LocalEndpoints {return @{Addresses=@('10.77.40.10');Macs=@('002233445566')}}
    $script:OriginalClient=${function:Invoke-FieldStatusClient}
    function script:Invoke-FieldStatusClient([string]$Arguments) {
        $script:Calls++
        $pin=@(Get-ChildItem -LiteralPath $EventDir -Filter 'verified-*.host')
        $expected=(Read-Roster).Seats[0].HostKey
        if ($pin.Count -ne 1 -or [IO.File]::ReadAllText($pin[0].FullName).Trim() -cne "pc-01,10.77.40.101 $expected") {
            throw 'Unexpected host pin.'
        }
        foreach ($part in @('StrictHostKeyChecking=yes','ForwardAgent=no','BatchMode=yes','HostKeyAlias=pc-01',
            "BindAddress=$script:Bind ",'IdentitiesOnly=yes',' -T 10.77.40.101 ',' -Action Status -ExpectedHost PC-01;')) {
            if (!$Arguments.Contains($part)) {throw "Missing SSH setting $part"}
        }
        if ($script:Calls -eq 1) {
            $plan=& $script:OriginalClient ('-G ' + $Arguments)
            if ($plan -notmatch '(?m)^stricthostkeychecking true\r?$' -or
                $plan -notmatch '(?m)^hostname 10\.77\.40\.101\r?$') {throw 'Invalid SSH status arguments.'}
        }
        return $script:Reply
    }
    $script:Calls=0
    $script:Reply='True'+[char]10+'{"Host":"PC-01","Session":"User","Ok":true}'
} $private
& $backend {
    foreach ($QuickAction in 'Create','LoadKey','UnloadKey') {
        if ((Start-Setup) -cne $QuickAction) {throw 'Wrong quick action.'}
    }
}
Check $true 'console quick actions dispatched without menu'
Check (!(Get-FieldEvent).Exists) 'empty operator workspace'
$fixture=Join-Path $private 'Event'
[void][IO.Directory]::CreateDirectory($fixture)
$pubkey=Join-Path $fixture 'operator_ed25519.pub'
[IO.File]::WriteAllText($pubkey,((Get-FixtureKey 17)+' StationDesk'))
& $backend {
    $roster=[pscustomobject]@{OperatorIP='10.77.40.10';ServerEndpoint='';Seats=@()}
    Save-Roster $roster $EventDir
}
$eventInfo=Get-FieldEvent
Check ($eventInfo.Exists -and $eventInfo.Wired -and $eventInfo.KeyLoaded -and !$eventInfo.Seats.Count) 'event review'
Check ($eventInfo.ActiveAddress -ceq $eventInfo.OperatorIP -and $eventInfo.ConnectionType -ceq 'Ethernet' -and
    $eventInfo.OperatorWifiIP -ceq '') 'existing event loads with a single active address'
Reject {Export-FieldSetup $public 'mismatch'} 'reject stale export request'
Reject {Export-FieldSetup $fixture $eventInfo.Fingerprint} 'reject private workspace as export target'
$folder=Export-FieldSetup -Folder $public -EventFingerprint $eventInfo.Fingerprint
Check (((Get-ChildItem -LiteralPath $folder -Name | Sort-Object) -join ',') -ceq 'Enroll.txt,Event.ini,operator_ed25519.pub') 'public files only'
function Write-FixtureSeat([int]$Number,[int]$KeyNumber) {
    $name='PC-{0:00}' -f $Number
    $key=Get-FixtureKey $KeyNumber
    $fp=& $backend {param($Value) Get-KeyFingerprint $Value} $key
    $record=[pscustomobject]@{Host=$name;Address="10.77.40.$(100+$Number)";Mac=('08-00-27-AA-BB-{0:00}' -f $Number)
        Admin='administrator';HostKey=$key;Fingerprint=$fp;OperatorIP='10.77.40.10'}
    [IO.File]::WriteAllText((Join-Path $folder "$name.json"),($record | ConvertTo-Json))
}
Write-FixtureSeat 1 17
Check ([bool](Get-FieldCandidates $folder).Problem) 'refuse operator key as station identity'
Write-FixtureSeat 1 21
Write-FixtureSeat 6 21
Check (@(Get-FieldCandidates $folder | Where-Object Problem -like 'Duplicate Fingerprint*').Count -eq 2) 'flag both new seats sharing a host key'
Write-FixtureSeat 6 26
[IO.File]::WriteAllText((Join-Path $folder 'bad.json'),'invalid')
$candidates=@(Get-FieldCandidates -Path $folder)
$first=$candidates | Where-Object Host -eq 'PC-01'
Check ($candidates.Count -eq 3 -and !$first.Problem -and !$first.AlreadyTrusted -and
    @($candidates | Where-Object Problem).Count -eq 1) 'batch preview isolates invalid files'
Reject {Confirm-FieldSeat $first 'PC-02'} 'reject wrong confirmation'
Write-FixtureSeat 1 31
Reject {Confirm-FieldSeat $first 'PC-01'} 'refuse identity changed after preview'
Write-FixtureSeat 1 21
[IO.File]::WriteAllText($pubkey,((Get-FixtureKey 19)+' StationDesk'))
Reject {Confirm-FieldSeat $first 'PC-01'} 'refuse different event after preview'
[IO.File]::WriteAllText($pubkey,((Get-FixtureKey 17)+' StationDesk'))
Check (!(Get-FieldEvent).Seats.Count) 'no writes from failed confirmation'
Confirm-FieldSeat -Candidate $first -Confirmation 'PC-01'
$previews=@(Get-FieldCandidates $folder)
Check (($previews | Where-Object Host -eq 'PC-01').AlreadyTrusted) 'exact repeats require no import'
Reject {Confirm-FieldSeat $first 'PC-01'} 'prevent repeated trust'
Write-FixtureSeat 1 31
$previews=@(Get-FieldCandidates $folder)
Check ([bool]($previews | Where-Object Host -eq 'PC-01').Problem) 'conflict remains untrusted'
$second=Get-FieldCandidates (Join-Path $folder 'PC-06.json')
Confirm-FieldSeat $second 'PC-06'
$review=Get-FieldEvent
Check ($review.Seats.Count -eq 2 -and $review.Seats[1].Group -eq 'B') 'single identity import and sorted roster'
$seat=$review.Seats[0]
$status=Test-FieldSeat -Seat $seat
Check ($status.Ok -and $status.Delayed -and $status.Session -ceq 'User') 'pinned read-only status'
Reject {Set-FieldOperatorWifi '10.77.40.12' 'mismatch' $review.OperatorIP} 'reject Wi-Fi change after event replacement'
Reject {Set-FieldOperatorWifi '10.77.40.12' $review.Fingerprint '10.77.40.11'} 'reject Wi-Fi change after primary IP change'
Reject {Set-FieldOperatorWifi $seat.Address $review.Fingerprint $review.OperatorIP} 'reject Wi-Fi collision with an enrolled seat'
Check ((Get-FieldEvent).OperatorWifiIP -ceq '') 'failed edits leave the existing roster unchanged'
Set-FieldOperatorWifi -Address '10.77.40.12' -ExpectedFingerprint $review.Fingerprint -OperatorIP $review.OperatorIP
& $backend {$script:Adapters=@($script:WirelessAdapter,$script:WiredAdapter)}
$dual=Get-FieldEvent
Check ($dual.OperatorWifiIP -ceq '10.77.40.12' -and $dual.Wired -and $dual.ActiveAddress -ceq $review.OperatorIP -and
    $dual.Seats.Count -eq 2 -and $dual.Seats[0].Fingerprint -ceq $seat.Fingerprint) 'prefer wired address and preserve existing trust'
& $backend {$script:Adapters=@()}
Write-FixtureSeat 2 22
$file=Join-Path $folder 'PC-02.json'
$id=[IO.File]::ReadAllText($file) | ConvertFrom-Json
$id.Address=$dual.OperatorWifiIP
[IO.File]::WriteAllText($file,($id | ConvertTo-Json))
Check ([bool](Get-FieldCandidates $file).Problem) 'block identity with the reserved Wi-Fi address even when disconnected'
$inactive=Get-FieldEvent
Check (!$inactive.Wired -and !$inactive.ActiveAddress -and !$inactive.ConnectionType) 'show no connection when neither source is active'
Reject {Test-FieldSeat $seat} 'no implicit source fallback'
Check ((& $backend {$script:Calls}) -eq 1) 'no client launched without an eligible adapter'
& $backend {$script:Adapters=@($script:WirelessAdapter);$script:Bind=$script:WirelessAdapter.Address}
$wireless=Get-FieldEvent
Check (!$wireless.Wired -and $wireless.ActiveAddress -ceq $dual.OperatorWifiIP -and $wireless.ConnectionType -ceq 'Wi-Fi') 'Wi-Fi selected after Ethernet disconnects'
Reject {Test-FieldSeat $seat -RemoteDesktop} 'RDP requires a listener certificate'
& $backend {$script:Reply=('A'*40)+[char]10+$script:Reply}
$rdp=Test-FieldSeat $seat -RemoteDesktop
Check ($rdp.Address -ceq $seat.Address -and $rdp.Host -ceq $seat.Host -and $rdp.Thumbprint -ceq ('A'*40)) 'trusted RDP endpoint and certificate'
Set-FieldOperatorWifi -Address '' -ExpectedFingerprint $review.Fingerprint -OperatorIP $review.OperatorIP
$single=Get-FieldEvent
Check (!$single.OperatorWifiIP -and !$single.ActiveAddress -and $single.Seats.Count -eq 2 -and
    $single.Fingerprint -ceq $review.Fingerprint) 'clear optional address without changing trust or accepting unlisted Wi-Fi'
& $backend {$script:Adapters=@($script:WiredAdapter);$script:Bind=$script:WiredAdapter.Address}
& $backend {$script:Reply='False'+[char]10+'{"Host":"PC-01","Session":"User","Ok":true}'}
Check (!(Test-FieldSeat $seat).Ok) 'missing delay requires review'
& $backend {$script:Reply='True'+[char]10+'{"Host":"PC-06","Session":"User","Ok":true}'}
Reject {Test-FieldSeat $seat} 'wrong host refused'
Check (@(Get-ChildItem -LiteralPath $fixture -Filter 'verified-*.host').Count -eq 0) 'temporary pins removed on success and failure'
Reject {Remove-FieldSeat $seat 'PC-01'} 'retirement requires explicit confirmation'
Remove-FieldSeat -Seat $seat -Confirmation 'RETIRE PC-01'
Check ((Get-FieldEvent).Seats.Count -eq 1) 'retire only the confirmed seat'
Reject {Test-FieldSeat $seat} 'retired seat blocked'
Check ((& $backend {$script:Calls}) -eq 5) 'no SSH call for retired seat'
