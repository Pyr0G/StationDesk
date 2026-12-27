#Requires -Version 5.1
# Run in a new Windows PowerShell 5.1 process after verifying both packages.
# Exercise the packaged dashboard's deployment controls, worker, disk transactions
# and Client public interchange. The native key prompts and agent are test doubles.
# No private keys, SSH calls, real stations or existing event data are used.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $Release).ProviderPath
$desk="$root\Server\Studio"
$fixtureStation=(Resolve-Path -LiteralPath "$PSScriptRoot\..\Station").ProviderPath
if ($env:COMPUTERNAME -in 'PC-01','PC-06' -or
    [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
    (Get-Command Get-FieldEvent -ErrorAction SilentlyContinue)){throw 'Use a fresh, standard operator process on the development computer.'}
. "$desk\App.ps1" -Role Server -Preview
. "$desk\Transport.ps1"
$testBackend=(Get-Command Get-FieldEvent).Module
$testDir=[IO.Path]::Combine([IO.Path]::GetTempPath(),('desk-event-'+[guid]::NewGuid().ToString('N')))
$operatorRoot=Join-Path $testDir 'Operator'
$eventRoot=Join-Path $operatorRoot 'Event'
$fixture=@{Root=$operatorRoot;Loaded=$false;Confirm=$true;Creates=0;Prompts=0;Cancel=$false;Agent=$true;Path='';Reads=0}
$steps=[Collections.Generic.Queue[object]]::new()
function Require-Event4($ok,[string]$Reason){if (!$ok){throw $Reason}}
function DataDir {return $testDir}
function Get-EventMapPin4 {return $null}
function Get-ServiceLedger4 {return @()}
function Get-GameLedger4 {return @()}
function ChoosePath {return $fixture.Path}
function CheckPrompt($heading,$text){
    if ($args.Count){throw 'Unexpected typed confirmation.'}
    $fixture.Prompts++
    $fixture.Heading=$heading
    $fixture.Warning=$text
    return $fixture.Confirm
}
function Read-Seats { $fixture.Reads++ }
function Run-Job4($kind,[hashtable]$options) {
    if ($kind -cnotin 'Roster','Event','Trust','Retire','Wifi','Import','Export' -or
        ($kind -ceq 'Event' -and $options.Action -cnotin 'Preflight','Create','SaveEndpoint','Load','Unload','Archive','Resume')){
        throw 'Only the named local setup jobs are permitted.'
    }
    $options.Server=$true
    $steps.Enqueue(@{Kind=$kind;O=$options})
}
function Get-TestPublic4([byte]$Value){
    'ssh-ed25519 '+[Convert]::ToBase64String(([Convert]::FromBase64String('AAAAC3NzaC1lZDI1NTE5AAAAIA==')+[byte[]](,$Value*32)))
}
function Test-EventClient4([string]$Folder,[int]$Number,[int]$Token){
    . "$root\Client\Field\Station.ps1"
    function Get-FieldInstall {return $fixtureStation}
    function Get-FieldStation {return @{Seat='Test only'}}
    if (!$Number){return Get-FieldMaterial $Folder}
    $name='PC-{0:00}' -f $Number
    $public=Get-TestPublic4 $Token
    $id=[pscustomobject]@{
        Host=$name;Address="10.77.40.$(100+$Number)";Mac=('08-00-27-AA-BB-{0:00}' -f $Token)
        HostKey=$public;Admin='administrator';OperatorIP='10.77.40.10';PrivateTestData='DO NOT RETURN'
        Fingerprint=(& $testBackend {param($key) Get-KeyFingerprint $key} $public)
    }
    Export-FieldIdentity $Folder $id
}
function Complete-EventSteps4([string]$Failure=''){
    Require-Event4 ($steps.Count -eq 1) 'Expected exactly one control request.'
    $index=0
    while ($steps.Count){
        if (++$index -gt 3){throw 'Unexpected repeated setup request.'}
        $job=$steps.Dequeue()
        Require-Event4 ((Get-Command Get-FieldEvent).Module -eq $testBackend -and
            (& $testBackend {param($folder) $script:EventDir -ceq $folder -and $script:GuardRoot -ceq $folder} $eventRoot)) 'Fixture changed.'
        $response=& "$testDir\Worker.ps1" $job.Kind $job.O
        Require-Event4 ($response.Success -is [bool]) 'No worker response.'
        if ($Failure){
            Require-Event4 (!$response.Success -and $response.Problem -like $Failure) "Expected $Failure from $($job.Kind). Actual $($response.Problem)"
            $Failure=''
        } elseif (!$response.Success){throw "$($job.Kind) $($job.O.Action) failed. $($response.Problem)"}
        Complete-Job4 $job $response
    }
    $ui.Dirty=$false
    Render-Page -Refresh
    Require-Event4 (!$ui.Idle.Count -and !$ui.Approvals.Count -and !$ui.PendingAction -and !$ui.Jobs.Count) 'Setup introduced authority.'
}
function Invoke-EventUI4([string]$Task,[string]$Failure=''){
    Dispatch setup $Task
    Complete-EventSteps4 $Failure
}
function Remove-EventFixtures4([string]$Folder) {
    if (!$Folder.StartsWith($testDir,[StringComparison]::OrdinalIgnoreCase) -or
        ($Folder -ine $testDir -and !($Folder.StartsWith($testDir+'\',[StringComparison]::OrdinalIgnoreCase))) -or
        ([IO.File]::GetAttributes($Folder) -band [IO.FileAttributes]::ReparsePoint)){throw 'Test area changed.'}
    foreach($part in [IO.Directory]::EnumerateFileSystemEntries($Folder)){
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link.'}
        $leaf=[IO.Path]::GetFileName($part)
        if ([IO.Directory]::Exists($part)){
            if ($leaf -cnotmatch '^(Operator|Event|Audit|Public|Returns|Swap|New-[a-f0-9]{32}|(Station-Enrollment|Archive)-[0-9]{8}-[0-9]{6})\z'){throw "Unexpected folder $leaf."}
            Remove-EventFixtures4 $part
        } else {
            if ($leaf -cnotmatch '^((Worker|Transport)\.ps1|operator_ed25519(\.pub)?|roster\.json|Enroll\.txt|Event\.ini|PC-0[16]\.json|(actions|activity-[0-9]{8})\.jsonl)\z'){throw "Unexpected fixture $leaf."}
            [IO.File]::Delete($part)
        }
    }
    [IO.Directory]::Delete($Folder)
}
Require-Event4 ($ui.Demo -and $ui.Event.Fingerprint -ceq 'Preview only' -and !$ui.Pool -and
    $testBackend.Name -ceq 'StationDeskFieldOperator' -and !(Test-Path -LiteralPath $testDir)) 'Use the packaged Server and a fresh directory.'
$null=New-Item -ItemType Directory -Path $testDir
try {
    foreach ($child in 'Operator','Public','Returns','Swap'){$null=New-Item -ItemType Directory -Path "$testDir\$child"}
    & $testBackend {
        param($data,$marker)
        $script:FixtureData=$data
        $script:RootDir=$data.Root
        $script:EventDir=Join-Path $data.Root 'Event'
        $script:GuardRoot=$EventDir
        $script:MutexLabel='Local\StationDesk-Lab-'+[guid]::NewGuid().ToString('N')
        $script:Keygen='test-generator'
        $script:AgentTool='test-agent'
        $script:FixturePublic=$marker
        Set-PrivatePath $RootDir
        function script:Get-SetupMutexName {
            if ($RootDir -cne $script:FixtureData.Root -or $EventDir -cne $script:GuardRoot){throw 'Not a fixture.'}
            return $script:MutexLabel
        }
        function script:Get-OperatorAdapters {return [pscustomobject]@{Type='Ethernet';Address='10.77.40.10'}}
        function script:Get-LocalEndpoints {return @{Addresses=@('10.77.40.10');Macs=@('002233445566')}}
        function script:Test-Client {return $true}
        function script:Test-Agent {return $script:FixtureData.Agent}
        function script:Test-AgentIdentity($fingerprint) {return ($script:FixtureData.Loaded -and $fingerprint -ceq (Get-EventFingerprint))}
        function script:Assert-ProtectedKey([string]$Path) {
            if (!$Path.StartsWith($RootDir+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Unexpected test marker.'}
            Assert-PrivatePath $Path
            if ([IO.File]::ReadAllText($Path) -cne 'LAB PLACEHOLDER'){throw 'Missing test marker.'}
        }
        function script:Set-EventIdentity([bool]$Load) {
            if ($Load){throw 'Unexpected load.'}
            $script:FixtureData.Loaded=$false
        }
        function script:Start-Process([string]$FilePath,[string]$ArgumentList,$WindowStyle,[switch]$PassThru,[switch]$Wait){
            if ($WindowStyle -ne 'Normal' -or !$PassThru -or !$Wait){throw 'Unexpected prompt type.'}
            if ($FilePath -ceq 'test-agent' -and $ArgumentList -ceq ('"'+$EventDir+'\operator_ed25519"')){
                $script:FixtureData.Loaded=$true
                return @{ExitCode=0}
            }
            if ($FilePath -cne 'test-generator' -or $ArgumentList -cnotmatch ' -f "([^"]+)" -C StationDesk\z'){throw 'Unexpected process request.'}
            $markerFile=$Matches[1]
            if ($markerFile -cnotmatch ('^'+[regex]::Escape($RootDir)+'\\New-[0-9a-f]{32}\\operator_ed25519\z')){throw 'Wrong test file root.'}
            $script:FixtureData.Creates++
            [IO.File]::WriteAllText($markerFile,'LAB PLACEHOLDER')
            [IO.File]::WriteAllText($markerFile+'.pub',$script:FixturePublic+' StationDesk')
            if ($script:FixtureData.Cancel){return @{ExitCode=1}}
            return @{ExitCode=0}
        }
    } $fixture (Get-TestPublic4 17)
    # Copy the exact Worker next to a transport guard. It may use only the already
    # loaded, isolated module. No imports can fall through to a real event.
    [IO.File]::Copy("$desk\Worker.ps1","$testDir\Worker.ps1",$false)
    $guard='if ((Get-Command Get-FieldEvent).Module -ne $testBackend -or !$Options.Server){throw "Missing test module."}'
    [IO.File]::WriteAllText("$testDir\Transport.ps1",$guard)
    Require-Event4 ((Get-FileHash -LiteralPath "$testDir\Worker.ps1").Hash -ceq (Get-FileHash -LiteralPath "$desk\Worker.ps1").Hash -and
        [IO.File]::ReadAllText("$testDir\Transport.ps1") -ceq $guard) 'Worker binding changed.'
    $ui.Demo=$false;$ui.Auto=$false
    Dispatch refresh
    Complete-EventSteps4
    Require-Event4 (!$ui.Event.Exists -and !$ui.Seats.Count -and $ui.Page -ceq 'Deployment') 'Initial state mismatch.'
    $fixture.Agent=$false
    Invoke-EventUI4 Preflight '*OpenSSH*'
    $fixture.Agent=$true
    Invoke-EventUI4 Preflight
    $ui.Fields['ip'].Text='10.77.40.10'
    $ui.Fields['wifi'].Text='10.77.40.11'
    $fixture.Confirm=$false
    Dispatch setup Create
    Require-Event4 (!$steps.Count -and !$fixture.Creates) 'Cancelled wizard ran.'
    $fixture.Confirm=$true;$fixture.Cancel=$true
    Invoke-EventUI4 Create '*Key generation did not finish*'
    Require-Event4 (!$ui.Event.Exists -and ![IO.Directory]::GetFileSystemEntries($operatorRoot).Length) 'Cancelled key prompt left files.'
    $fixture.Cancel=$false
    Invoke-EventUI4 Create
    $fp=$ui.Event.Fingerprint
    Require-Event4 ($ui.Event.Exists -and $ui.Event.Wired -and $fp -clike 'SHA256:*' -and !$ui.Event.KeyLoaded -and
        $ui.Event.OperatorWifiIP -ceq '10.77.40.11' -and $fixture.Creates -eq 2) 'New event state mismatch.'
    Invoke-EventUI4 Load
    Require-Event4 $ui.Event.KeyLoaded 'Key state missing.'
    'PASS Prerequisite failure, setup cancellation, cancelled native prompt cleanup, event creation and load with test doubles.'
    $mapFile="$eventRoot\roster.json"
    $start=(Get-FileHash -LiteralPath $mapFile).Hash
    $first='10.77.40.20:27015'
    $other='10.77.40.21:27016'
    $ui.Fields['endpoint'].Text=$first
    $fixture.Confirm=$false
    Dispatch setup SaveEndpoint
    Require-Event4 (!$steps.Count -and (Get-FileHash -LiteralPath $mapFile).Hash -ceq $start) 'A declined endpoint was written.'
    $fixture.Confirm=$true
    $ui.Fields['endpoint'].Text='192.0.2.21:27015'
    Invoke-EventUI4 SaveEndpoint '*private IPv4*'
    $ui.Fields['endpoint'].Text='10.77.40.20:65536'
    Invoke-EventUI4 SaveEndpoint '*65535*'
    $ui.Fields['endpoint'].Text=$first
    Invoke-EventUI4 SaveEndpoint
    Require-Event4 ($ui.Event.ServerEndpoint -ceq $first -and $ui.Event.Fingerprint -ceq $fp) 'Endpoint missing after save.'
    Run-Job4 Event @{Action='SaveEndpoint';Endpoint=$other;Previous='';Fingerprint=$fp}
    Complete-EventSteps4 '*has changed*'
    $fixture.Path=$operatorRoot
    Invoke-EventUI4 Export '*separate public*'
    $fixture.Path="$testDir\Public"
    Invoke-EventUI4 Export
    $out=@([IO.Directory]::GetDirectories($fixture.Path))
    Require-Event4 ($out.Count -eq 1 -and ((Get-ChildItem -LiteralPath $out[0] -Name|Sort-Object) -join ',') -ceq
        'Enroll.txt,Event.ini,operator_ed25519.pub') 'Unexpected public material.'
    $guide=[IO.File]::ReadAllText(($out[0]+'\Enroll.txt'))
    $info=Test-EventClient4 $out[0]
    Require-Event4 ($info.Fingerprint -ceq $fp -and $info.OperatorIP -ceq $ui.Event.OperatorIP -and
        $info.OperatorWifiIP -ceq $ui.Event.OperatorWifiIP -and $info.ServerEndpoint -ceq $first -and
        $guide.Contains($fp) -and $guide.Contains('Review public folder') -and !$guide.Contains('LAB PLACEHOLDER')) 'Client disagrees on enrollment settings.'
    $settings=$out[0]+'\Event.ini'
    $saved=[IO.File]::ReadAllBytes($settings)
    [IO.File]::AppendAllText($settings,"OperatorIP=10.77.40.12`r`n")
    $stopped=$false
    try {$null=Test-EventClient4 $out[0]}catch {$stopped=$_.Exception.Message -like 'Unexpected event settings*'}
    finally {[IO.File]::WriteAllBytes($settings,$saved)}
    Require-Event4 $stopped 'Client accepted duplicate public settings.'
    'PASS Declined, invalid and stale CS2 settings refused. Exactly three public files exported and accepted by the Client parser.'
    $returns="$testDir\Returns"
    $swap="$testDir\Swap"
    $one=Test-EventClient4 $returns 1 21
    $six=Test-EventClient4 $returns 6 26
    $newOne=Test-EventClient4 $swap 1 31
    Require-Event4 ($one -ceq (Test-EventClient4 $returns 1 21) -and ![IO.File]::ReadAllText($one).Contains('DO NOT RETURN')) 'Non-public field or changed identity on repeat.'
    $fixture.Path=$returns
    Invoke-EventUI4 Folder
    Require-Event4 ($ui.Candidates.Count -eq 2 -and !@($ui.Candidates|Where-Object Problem).Count) 'Identity batch incomplete.'
    $fixture.Confirm=$false
    Dispatch trust $ui.Candidates[0]
    Require-Event4 (!$steps.Count -and !$ui.Seats.Count -and $fixture.Heading -ceq 'Trust physical station' -and
        $fixture.Warning -like '*PC-01*') 'Trust without a station review.'
    $fixture.Confirm=$true
    Dispatch trust $ui.Candidates[0]
    Complete-EventSteps4
    Require-Event4 ($ui.Candidates.Count -eq 1 -and $ui.Candidates[0].Host -ceq 'PC-06' -and
        $ui.Seats.Count -eq 1 -and $ui.Seats[0].Host -ceq 'PC-01') 'Trust did not preserve the pending identity.'
    Dispatch trust $ui.Candidates[0]
    Complete-EventSteps4
    Require-Event4 (!$ui.Candidates.Count -and $ui.Seats.Count -eq 2 -and ($ui.Seats.Group -join ',') -ceq 'A,B') 'Team mapping failed.'
    $oldSeat=$ui.Seats[0]
    $steady=$ui.Seats[1]
    $roster=(Get-FileHash -LiteralPath $mapFile).Hash
    $ui.Fields['endpoint'].Text='10.77.40.106:27015'
    Invoke-EventUI4 SaveEndpoint '*cannot be seats*'
    Invoke-EventUI4 Archive '*retire all*'
    Require-Event4 ((Get-FileHash -LiteralPath $mapFile).Hash -ceq $roster) 'Conflict or early archive changed the active event.'
    'PASS Client identity export, retry, cancelled trust, remaining candidate, two teams, endpoint collision and early archive refusal.'
    $ui.Fields['wifi'].Text='10.77.40.101'
    Invoke-EventUI4 Wifi '*cannot be seats*'
    Require-Event4 ((Get-FileHash -LiteralPath $mapFile).Hash -ceq $roster) 'Wi-Fi collision changed the private event.'
    $ui.Fields['wifi'].Text=''
    Invoke-EventUI4 Wifi
    Require-Event4 (!$ui.Event.OperatorWifiIP -and $ui.Event.Wired -and $ui.Seats.Count -eq 2) 'Failed to remove the optional reservation.'
    $fixture.Path=$swap
    Invoke-EventUI4 Export
    $single=@([IO.Directory]::GetDirectories($swap))
    $info=Test-EventClient4 $single[0]
    Require-Event4 ($single.Count -eq 1 -and $info.Fingerprint -ceq $fp -and !$info.OperatorWifiIP -and
        $info.OperatorIP -ceq $ui.Event.OperatorIP -and $info.ServerEndpoint -ceq $first) 'Single-interface interchange failed.'
    $ui.Fields['wifi'].Text='10.77.40.12'
    Invoke-EventUI4 Wifi
    Require-Event4 ($ui.Event.OperatorWifiIP -ceq '10.77.40.12' -and $ui.Event.Wired -and $ui.Seats.Count -eq 2) 'Failed to update the secondary reservation.'
    $roster=(Get-FileHash -LiteralPath $mapFile).Hash
    'PASS Duplicate Client settings refused. Both network formats agreed. A conflicting reservation left the private roster intact.'
    # Keep the roster readable while refusing replacement. Check both the disk
    # state and the audit of this interrupted transaction before retrying.
    $ui.Fields['endpoint'].Text=$other
    $held=[IO.File]::Open($mapFile,'Open','Read','Read')
    try {Invoke-EventUI4 SaveEndpoint '*Replace*'} finally {$held.Dispose()}
    Require-Event4 ((Get-FileHash -LiteralPath $mapFile).Hash -ceq $roster -and $ui.Event.ServerEndpoint -ceq $first -and
        ![IO.Directory]::GetFiles($eventRoot,'*.tmp*').Length) 'Interrupted commit changed the roster or leaked a partial.'
    $ui.Fields['endpoint'].Text=$other
    Invoke-EventUI4 SaveEndpoint
    Require-Event4 ($ui.Event.ServerEndpoint -ceq $other -and $ui.Event.KeyLoaded -and $ui.Seats[0].Fingerprint -ceq $oldSeat.Fingerprint -and
        $ui.Seats[1].Fingerprint -ceq $steady.Fingerprint) 'Editing the server changed trust.'
    $ui.Fields['endpoint'].Text=''
    Invoke-EventUI4 SaveEndpoint
    Require-Event4 (!$ui.Event.ServerEndpoint -and $ui.Event.Fingerprint -ceq $fp) 'Clearing the CS2 server failed.'
    $audit=@([IO.File]::ReadAllLines("$operatorRoot\Audit\actions.jsonl")|ForEach-Object {$_|ConvertFrom-Json}|Where-Object action -ceq 'SaveEndpoint')
    Require-Event4 ($audit.Count -eq 8 -and !@($audit|Where-Object host -cne Server).Count) 'Missing change records.'
    $pairs=@()
    foreach ($k in 0,2,4,6){
        $lead=$audit[$k].outcome
        Require-Event4 ($lead -cmatch '^reviewed ([0-9a-f]{32}) ') 'Missing review ID.'
        $id=$Matches[1]
        $outcome=if ($k -eq 2){'unverified'}else{'verified'}
        $pair=$lead.Substring(42)
        $pairs+=$pair
        Require-Event4 ($audit[$k+1].outcome -ceq "$outcome $id") 'Wrong confirmation or missing interruption audit.'
    }
    Require-Event4 (($pairs -join ',') -ceq "disabled -> $first,$first -> $other,$first -> $other,$other -> disabled") 'Audit destinations differ.'
    'PASS Locked roster stayed intact. The retry preserved both identities. Clearing disabled Join. All four audit pairs matched.'
    $fixture.Confirm=$false
    Dispatch retire $oldSeat
    Require-Event4 (!$steps.Count -and $fixture.Heading -ceq 'Retire PC-01') 'Retirement did not require a separate confirmation.'
    $fixture.Confirm=$true
    Dispatch retire $oldSeat
    Complete-EventSteps4
    Require-Event4 ($ui.Seats.Count -eq 1 -and $ui.Seats[0].Host -ceq 'PC-06') 'Retired the wrong seat.'
    $fixture.Path=$newOne
    Invoke-EventUI4 Import
    Require-Event4 ($ui.Candidates.Count -eq 1 -and !$ui.Candidates[0].Problem) 'Failed to inspect replacement.'
    Dispatch trust $ui.Candidates[0]
    Complete-EventSteps4
    Require-Event4 ($ui.Seats.Count -eq 2 -and $ui.Seats[0].Fingerprint -cne $oldSeat.Fingerprint -and
        $ui.Seats[1].Fingerprint -ceq $steady.Fingerprint) 'Replaced unrelated identity.'
    Run-Job4 Retire @{Seat=$oldSeat;Confirmation='RETIRE PC-01'}
    Complete-EventSteps4 '*differs from*'
    Require-Event4 ($ui.Seats.Count -eq 2) 'Stale retirement affected replacement.'
    foreach ($row in @($ui.Seats)){Dispatch retire $row;Complete-EventSteps4}
    Invoke-EventUI4 Unload
    Require-Event4 (!$ui.Event.KeyLoaded -and !$ui.Seats.Count -and !$fixture.Loaded) 'Retirement or unload incomplete.'
    $lastDigest=(Get-FileHash -LiteralPath $mapFile).Hash
    $fixture.Confirm=$false
    Dispatch setup Archive
    Require-Event4 (!$steps.Count -and $fixture.Heading -ceq 'Archive event') 'Archive did not require confirmation.'
    $fixture.Confirm=$true
    Invoke-EventUI4 Archive
    $history=@([IO.Directory]::GetDirectories($operatorRoot,'Archive-*'))
    Require-Event4 (!$ui.Event.Exists -and ![IO.Directory]::Exists($eventRoot) -and $history.Count -eq 1) 'Archive failed.'
    $ui.Fields['archive'].Text='Archive-20000101-000000'
    Invoke-EventUI4 Resume '*listed archive*'
    $ui.Fields['archive'].Text=[IO.Path]::GetFileName($history[0])
    Invoke-EventUI4 Resume
    Require-Event4 ($fixture.Heading -ceq 'Resume event' -and !$ui.Event.KeyLoaded -and $ui.Event.Exists -and
        !$ui.Seats.Count -and $ui.Event.Fingerprint -ceq $fp -and $ui.Event.OperatorWifiIP -ceq '10.77.40.12' -and !$ui.Event.ServerEndpoint -and
        (Get-FileHash -LiteralPath $mapFile).Hash -ceq $lastDigest -and ![IO.Directory]::Exists($history[0])) 'Restored event differs.'
    'PASS Replacement, stale retirement, unload, cancelled archive, unlisted archive refusal and exact locked event recovery.'
} finally {
    $ui.Demo=$true;$ui.Auto=$false
    $w.Close()
    if ([IO.Path]::GetDirectoryName($testDir) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($testDir) -cnotmatch '^desk-event-[a-f0-9]{32}\z'){throw 'Invalid fixture root.'}
    Remove-EventFixtures4 $testDir
}
