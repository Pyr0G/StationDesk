# All files here are synthetic or bundled application art. Never open a launcher or edit a User desktop.
$ErrorActionPreference='Stop'
foreach($part in 'Games','Sensors','Preferences','Desktop','Publishing','Receive'){. "$PSScriptRoot\$part.ps1"}
function Check-Publish4($ok,$msg){if(!$ok){throw $msg}}
function Refuse-Publish4([scriptblock]$body){$refused=$false;try{$null=&$body}catch{$refused=$true};if(!$refused){throw "Unexpected success $body"}}
$root=[IO.Path]::Combine([IO.Path]::GetTempPath(),('publish-'+[guid]::NewGuid().ToString('N')))
$null=[IO.Directory]::CreateDirectory($root)
$fixture=$root
function Assert-StudioGameActor([switch]$Local,[switch]$Player){}
function Invoke-PlayerSession4($kind,$hash){if($script:fail){throw 'synthetic User refresh failure'};$script:seen=$hash}
function Get-StationData4([string]$Child,[switch]$Create){
    if($Create){$null=[IO.Directory]::CreateDirectory("$fixture\$Child")}
    return "$fixture\$Child"
}
function Get-StudioGameLayout {
    $package=if([IO.Directory]::Exists("$fixture\Games\CurrentPreset")){"$fixture\Games\CurrentPreset"}else{"$fixture\Factory"}
    [pscustomobject]@{Backup="$fixture\Games";Bundle=$package;Cfg="$fixture\event.cfg"}
}
function Get-StudioGames {return @{}}
try{
    $csv="$root\seats.csv"
    $rows=@('Seat,PublicProfileURL')+@(foreach($i in 1..10){('PC-{0:00},https://steamcommunity.com/profiles/{1}' -f $i,(76561197960265728L+$i))})
    [IO.File]::WriteAllLines($csv,[string[]]$rows)
    $d=Get-SeatDocument4 $csv
    Check-Publish4 ($d.Count -eq 10 -and $d.Map['PC-10'] -eq 10) 'ID precision'
    & {
        $mixRows=@($rows)
        $mixRows[2]='PC-02,';$mixRows[8]='PC-08,'
        $mapPath="$root\mixed.csv"
        [IO.File]::WriteAllLines($mapPath,[string[]]$mixRows)
        $doc=Get-SeatDocument4 $mapPath
        Check-Publish4 ($doc.Count -eq 8 -and $doc.Map['PC-02'] -eq 0 -and $doc.Map['PC-10'] -eq 10) 'Mixed input'
        $mixed=New-MixedSignIn4 $d @('PC-08','PC-02')
        $again=New-MixedSignIn4 $d @('PC-02','PC-08')
        Check-Publish4 ($mixed.Count -eq 8 -and $mixed.Hash -ceq $again.Hash -and
            $mixed.Hash -ceq (Get-StudioGameHash $mixed.Bytes) -and $mixed.Map.Count -eq 15 -and
            !$mixed.Map['PC-02'] -and !$mixed.Map['PC-08'] -and $mixed.Map['PC-01'] -eq 1 -and
            $d.Map['PC-02'] -eq 2 -and $d.Map['PC-08'] -eq 8) 'Selection is deterministic and preserves the source'
        Check-Publish4 ([Text.Encoding]::ASCII.GetString($mixed.Bytes) -notmatch '7656119796026573(0|6)') 'Player seats leaked account IDs'
        foreach($count in 1..9){
            $chosen=@(foreach($i in 1..$count){'PC-{0:00}' -f $i})
            $partial=New-MixedSignIn4 $d $chosen
            [IO.File]::WriteAllBytes($mapPath,$partial.Bytes)
            $verified=Get-SeatDocument4 $mapPath $partial.Hash
            Check-Publish4 ($verified.Count -eq (10-$count) -and $verified.Map['PC-10'] -eq 10 -and
                !$verified.Map['PC-01'] -and !$verified.Map[$chosen[-1]]) 'Mixed sizes 1..9'
        }
        Refuse-Publish4 {New-MixedSignIn4 $doc @('PC-01')}
        Refuse-Publish4 {New-MixedSignIn4 $d @('PC-01','PC-01')}
        Refuse-Publish4 {New-MixedSignIn4 $d @('PC-11')}
        Refuse-Publish4 {New-MixedSignIn4 $d @('pc-02')}
        Refuse-Publish4 {New-MixedSignIn4 $d @()}
        Refuse-Publish4 {New-MixedSignIn4 $d @(1..10|ForEach-Object {'PC-{0:00}' -f $_})}
        $altered=Get-SeatDocument4 $csv
        $altered.Map['PC-04']=1003
        Refuse-Publish4 {New-MixedSignIn4 $altered @('PC-01')}
        [IO.File]::WriteAllLines($mapPath,[string[]]($mixRows+@('PC-10,')))
        Refuse-Publish4 {Get-SeatDocument4 $mapPath}
        [IO.File]::WriteAllLines($mapPath,[string[]]$mixRows[0..9])
        Refuse-Publish4 {Get-SeatDocument4 $mapPath}
        [IO.File]::WriteAllLines($mapPath,[string[]]($mixRows+@('PC-11,76561197960265761')))
        Refuse-Publish4 {Get-SeatDocument4 $mapPath}
        [IO.File]::WriteAllBytes($mapPath,$mixed.Bytes)
        & {
            $ui=@{Server=$true;Demo=$false;ShowSteamPlan=$true;PlayerSeats=@('PC-08','PC-02');MapPin=$null}
            $attempt=@{}
            function Busy4 {return $false}
            function New-RecipientRequest4($action){return @{Action=$action;Names=@('PC-03','PC-02')}}
            function Select-PublicFile4 {return $csv}
            function Confirm-Distribution4($req,$summary,$preview,$image) {
                if ($args.Count){throw 'Unexpected typed confirmation.'}
                $attempt.Text=$preview;$attempt.Summary=$summary
                return !$attempt.Cancel
            }
            function Log-Action($title,$value) {$attempt.Log="$title $value"}
            function Assert-CurrentRecipients4($req){$attempt.Verified=$req.Names -join ','}
            function Start-RecipientCheck4($req){$attempt.Commit=$req}
            $attempt.Cancel=$true
            Request-Distribution4 MixedSignIn
            Check-Publish4 (!$attempt.Commit -and !$attempt.Verified -and $attempt.Summary -like '*Confirm permission for the event accounts*') 'Cancelled mixed assignment'
            $attempt.Clear()
            Request-Distribution4 MixedSignIn
            Check-Publish4 ($attempt.Commit.Action -ceq 'PublishMap' -and
                $attempt.Verified -ceq 'PC-03,PC-02' -and $attempt.Commit.Payload.Hash -ceq $mixed.Hash -and
                $attempt.Summary -like '*8 Event*2 player*Confirm permission for the event accounts*' -and
                $attempt.Text.Contains($mixed.Hash) -and $attempt.Text.Contains($d.Hash) -and
                $attempt.Text -match 'PC-02    Team A    Player sign-in' -and
                $attempt.Text -match 'PC-08    Team B    Player sign-in' -and
                $attempt.Text -match 'PC-03    Team A    Event profile ending' -and
                $attempt.Text -notmatch '765611979602657' -and $attempt.Log -notmatch '765611979602657') 'Publish an approved draft without leaking IDs'
            $attempt.Clear()
            $ui.PlayerSeats=@()
            Refuse-Publish4 {Request-Distribution4 MixedSignIn}
            Check-Publish4 (!$attempt.Commit) 'Refuse an empty mixed draft'
            $ui.ShowSteamPlan=$false
            Request-Distribution4 PlayerSignIn
            Check-Publish4 ($attempt.Commit.Payload.Hash -ceq (New-PlayerSignIn4).Hash -and $attempt.Summary -like '*Player sign-in for all*') 'Player-only list'
            Request-Distribution4 PublishMap
            Check-Publish4 ($attempt.Commit.Payload.Hash -ceq $d.Hash -and $attempt.Summary -like '*Confirm permission for all ten*') 'All assigned'
            $attempt.Clear()
            $ui.FlexibleSeats=@(Get-DefaultFlexibleSeats4)
            $flex=New-FlexibleSignIn4 $d $ui.FlexibleSeats
            $attempt.Cancel=$true
            Request-Distribution4 FlexibleSignIn
            Check-Publish4 (!$attempt.Commit -and !$attempt.Verified -and $attempt.Text.Contains($flex.Hash)) 'Cancelled Flexible review'
            $attempt.Clear()
            Request-Distribution4 FlexibleSignIn
            Check-Publish4 ($attempt.Commit.RequiresFlexible -and $attempt.Commit.Action -ceq 'PublishMap' -and
                $attempt.Commit.Payload.Hash -ceq $flex.Hash -and $attempt.Verified -ceq 'PC-03,PC-02' -and
                $attempt.Text.Contains($d.Hash) -and $attempt.Text -notmatch '765611979602657' -and
                $attempt.Summary -like '*Flexible*') 'Verify Flexible recipients, preview and hashes'
            $ui.FlexibleSeats=@('PC-01')
            Refuse-Publish4 {Request-Distribution4 FlexibleSignIn}
            $ui.ShowSteamPlan=$true
            Request-Distribution4 FlexibleSignIn
            Check-Publish4 ($attempt.Commit.Payload.Hash -ceq (New-FlexibleSignIn4 $d @('PC-01')).Hash) 'Single Flexible seat'
            $ui.ShowSteamPlan=$false
            $ui.FlexibleSeats=@()
            Request-Distribution4 StrictSignIn
            Check-Publish4 (!$attempt.Commit.RequiresFlexible -and $attempt.Commit.Payload.Hash -ceq $d.Hash) 'Explicit strict mode'
            function Select-PublicFile4 {return $mapPath}
            Request-Distribution4 PublishMap
            Check-Publish4 ($attempt.Commit.Payload.Hash -ceq $mixed.Hash -and $attempt.Summary -like '*Confirm permission for the event accounts*') 'Import reviewed mixed CSV'
            'PASS real distribution request with simulated confirmation, recheck, cancellation and three list types'
        }
        $sub="$root\mixed"
        $null=[IO.Directory]::CreateDirectory($sub)
        $null=Install-SeatMap4 $mapPath $mixed.Hash '1798128002' $sub
        $check=Read-SeatMap4 $sub
        Check-Publish4 ($check.Hash -ceq $mixed.Hash -and $check.Count -eq 8 -and !$check.Map['PC-02']) 'Mixed install'
        Refuse-Publish4 {Install-SeatMap4 $csv $d.Hash '1798128002' $sub}
        Refuse-Publish4 {Install-SeatMap4 $csv $d.Hash '1798128001' $sub}
        $null=Install-SeatMap4 $csv $d.Hash '1798128003' $sub
        Check-Publish4 ((Read-SeatMap4 $sub).Map['PC-02'] -eq 2) 'Return to assigned seats with newer version'
        'PASS per-PC selection, all nine mixed sizes, identity omissions, conflict, privacy and return to assigned'
    }
    $null=Install-SeatMap4 $csv $d.Hash '1798128000'
    $null=Install-SeatMap4 $csv $d.Hash '1798128000'
    Refuse-Publish4 {Install-SeatMap4 $csv $d.Hash '1798127999'}
    [IO.File]::WriteAllLines($csv,[string[]]$rows[0..9])
    Refuse-Publish4 {Get-SeatDocument4 $csv}
    [IO.File]::WriteAllLines($csv,[string[]]($rows -replace ',https.*$',','))
    $blank=Get-SeatDocument4 $csv
    $player=New-PlayerSignIn4
    Check-Publish4 ($player.Map.Count -eq 15 -and $player.Count -eq 0 -and $player.Hash -ceq (Get-StudioGameHash $player.Bytes) -and !@($player.Map.Values | Where-Object {$_}).Count) 'Player sign-in without an account CSV'
    Refuse-Publish4 {Install-SeatMap4 $csv $blank.Hash '1798128000'}
    $null=Install-SeatMap4 $csv $blank.Hash '1798128001'
    $latest=Read-SeatMap4
    Check-Publish4 ($latest.Count -eq 0 -and $latest.Hash -ceq $blank.Hash) 'Explicit player flow'
    [IO.File]::AppendAllText($latest.Path,'tamper')
    Refuse-Publish4 {Read-SeatMap4}
    Check-Publish4 ((Get-StudioSteamSeat @{} PC-01).Assignment -eq 'Invalid map') 'Corrupt map cannot be unassigned'
    'PASS version, duplicate, stale, unsigned account IDs, missing rows, tamper and player mode'
    & {
        function DataDir {return $fixture}
        $ui=@{Server=$true;Demo=$false;Event=@{Fingerprint='Fixture'};Status=@{'PC-01'=@{MapVersion='1798128000';MapHash=$d.Hash}}}
        $request=@{Action='PublishMap';Names=@('PC-01');PreviousPin='.';Payload=@{Tag='1798127999';Hash=$player.Hash;Bytes=$player.Bytes}}
        Refuse-Publish4 {Save-ApprovedMapPin4 $request}
        Check-Publish4 (!(Get-EventMapPin4)) 'Changed global map despite a newer station list'
        $request.Payload.Tag='1798128001'
        Save-ApprovedMapPin4 $request
        Check-Publish4 ((Get-EventMapPin4).Hash -ceq $player.Hash) 'Missing approved assignment pin'
        Refuse-Publish4 {Save-ApprovedMapPin4 $request}
        $request.PreviousPin="1798128001.$($player.Hash)"
        $request.Payload.Hash=$d.Hash
        Refuse-Publish4 {Save-ApprovedMapPin4 $request}
        Check-Publish4 ((Get-EventMapPin4).Hash -ceq $player.Hash) 'Concurrent map changed'
        'PASS seat preflight, concurrent event pin and changed payload all fail closed'
    }
    $bytes=[IO.File]::ReadAllBytes("$PSScriptRoot\Mark.png")
    $path="$root\desktop.bmp"
    [IO.File]::WriteAllBytes($path,[byte[]]@(66,77,32,1))
    $old=(Get-FileHash $path).Hash
    $null=Set-StationDesktop4 $bytes -Path $path
    $new=(Get-FileHash $path).Hash
    Check-Publish4 ($new -ne $old -and $seen -eq $new) 'Desktop verify'
    $script:fail=$true
    Refuse-Publish4 {Set-StationDesktop4 -Restore -Path $path}
    Check-Publish4 ((Get-FileHash $path).Hash -eq $new) 'Rollback after refresh error'
    $script:fail=$false
    $null=Set-StationDesktop4 -Restore -Path $path
    Check-Publish4 ((Get-FileHash $path).Hash -eq $old) 'Original restore'
    Refuse-Publish4 {Read-Wallpaper4 ([byte[]]::new(1024))}
    'PASS wallpaper decode, staged backup, refresh, automatic rollback, restore and invalid picture'
    [IO.File]::WriteAllText("$root\event.cfg",'sensitivity 1.5')
    $first=New-StudioPreset $root "$root\Factory"
    $null=[IO.Directory]::CreateDirectory("$root\Next")
    [IO.File]::WriteAllText("$root\Next\event.cfg",'sensitivity 2')
    $second=New-StudioPreset "$root\Next" "$root\Release"
    $data=New-PresetTransfer4 "$root\Release" $second.ManifestHash
    Refuse-Publish4 {New-PresetTransfer4 "$root\Release" $first.ManifestHash}
    $id=[guid]::NewGuid().ToString('N')
    $part="$root\transfer-$id.part"
    [IO.File]::WriteAllBytes($part,$bytes)
    Refuse-Publish4 {Receive-StationFile4 PublishPreset "$id.$($data.Hash).$($data.Tag)" $root}
    Check-Publish4 (![IO.File]::Exists($part) -and [IO.File]::ReadAllText("$root\event.cfg") -eq 'sensitivity 1.5') 'Bad transfer'
    [IO.File]::WriteAllBytes($part,$data.Bytes)
    $null=Receive-StationFile4 PublishPreset "$id.$($data.Hash).$($data.Tag)" $root
    Check-Publish4 ([IO.File]::ReadAllText("$root\event.cfg") -eq 'sensitivity 2') 'Preset not applied'
    $pointer="$root\Games\previous.json"
    $pending="$root\Games\publishing.json"
    $goodPin=(Get-FileHash -LiteralPath $pointer).Hash
    Check-Publish4 ((Get-StudioPreset "$root\Factory").ManifestHash -ceq $first.ManifestHash) 'Factory package changed'
    Refuse-Publish4 {Publish-StationPreset4 -Rollback -Expected $first.ManifestHash}
    [IO.File]::WriteAllText("$root\event.cfg",'sensitivity 3')
    Refuse-Publish4 {Publish-StationPreset4 -Rollback}
    Check-Publish4 ([IO.File]::ReadAllText("$root\event.cfg") -eq 'sensitivity 3') 'Local change lost'
    [IO.File]::WriteAllText("$root\event.cfg",'sensitivity 2')
    $saved=${function:Install-StudioPreset}
    try {
        function Install-StudioPreset {throw 'fixture package commit failed'}
        Refuse-Publish4 {Publish-StationPreset4 -Rollback}
    } finally {Set-Item -Path Function:\Install-StudioPreset -Value $saved}
    Check-Publish4 ((Get-FileHash -LiteralPath $pointer).Hash -ceq $goodPin -and ![IO.File]::Exists($pending) -and
        [IO.File]::ReadAllText("$root\event.cfg") -eq 'sensitivity 2') 'Failed commit lost rollback or live config'
    $interrupted=@{Manifest=$second.ManifestHash;Current=$first.ManifestHash;Present=$true;Pointer=[Convert]::ToBase64String([IO.File]::ReadAllBytes($pointer))}
    [IO.File]::WriteAllText($pending,($interrupted|ConvertTo-Json -Compress))
    $null=Install-StudioPreset "$root\Factory" $first.ManifestHash -Remote
    [IO.File]::WriteAllText("$root\event.cfg",'sensitivity 1.5')
    Refuse-Publish4 {Publish-StationPreset4 $data.Bytes $data.Tag}
    $recovery=Publish-StationPreset4 -Rollback
    Check-Publish4 ($recovery -like 'Recovered*' -and (Get-FileHash $pointer).Hash -ceq $goodPin -and
        [IO.File]::ReadAllText("$root\event.cfg") -eq 'sensitivity 2' -and ![IO.File]::Exists($pending) -and
        (Get-StudioPreset (Get-StudioGameLayout).Bundle).ManifestHash -ceq $second.ManifestHash) 'Interruption recovery'
    'PASS stale approval, local edits, package commit failure and power loss after swap'
    $null=Publish-StationPreset4 -Rollback -Expected $second.ManifestHash
    Check-Publish4 ([IO.File]::ReadAllText("$root\event.cfg") -eq 'sensitivity 1.5') 'Preset rollback failed'
    'PASS package review, corrupt transport, atomic deployment, previous package recovery'
    $script:account='Matched';$script:started=0
    function Get-StudioAppMap {return @{}}
    function Get-StudioSteamSeat($Apps){[pscustomobject]@{Signal='Account active';Assignment=$script:account;Version='1798128000';Hash='F'*64}}
    function Get-SeatGamesClient($action){$script:account='Wrong account';return @{FilePath='fake'}}
    function Start-Process { $script:started++ }
    Refuse-Publish4 {Start-PlayerCs4}
    Check-Publish4 (!$script:started -and $script:account -eq 'Wrong account') 'Steam account switched'
    $script:account='Matched'
    Refuse-Publish4 {Assert-PlayerAccount4 ('1798128001.'+('F'*64))}
    'PASS Steam account switched after refresh and mismatched map at execution'
} finally {
    if([IO.Path]::GetDirectoryName($fixture) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($fixture) -notmatch '^publish-[a-f0-9]{32}$'){throw 'Invalid fixture folder'}
    Remove-Item -LiteralPath $fixture -Recurse -Force
}
