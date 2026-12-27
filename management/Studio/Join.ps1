# Join runs as the interactive player. Never change Steam launch options, send
# keystrokes or overwrite the player's log. Only read data from this launch.
function New-JoinCursor4([string]$Path) {
    $cursor=[pscustomobject]@{Path=$Path;Offset=0L;Anchor='';Started=$false}
    Assert-StudioGamePath $Path -MissingOK
    if ([IO.File]::Exists($Path)){
        $file=[IO.File]::Open($Path,'Open','Read','ReadWrite,Delete')
        try {
            $cursor.Offset=$file.Length
            $file.Position=[Math]::Max(0L,$cursor.Offset-256)
            $cursor.Anchor=[Convert]::ToBase64String(([IO.BinaryReader]::new($file)).ReadBytes([int]($cursor.Offset-$file.Position)))
        } finally {$file.Dispose()}
    }
    return $cursor
}

function Read-JoinLog4($Cursor) {
    if (![IO.File]::Exists($Cursor.Path)){return ''}
    Assert-StudioGamePath $Cursor.Path
    $file=[IO.File]::Open($Cursor.Path,'Open','Read','ReadWrite,Delete')
    try {
        $reader=[IO.BinaryReader]::new($file)
        $size=$file.Length
        if ($Cursor.Offset){
            $file.Position=[Math]::Max(0L,$Cursor.Offset-256)
            $anchor=[Convert]::ToBase64String($reader.ReadBytes([int]($Cursor.Offset-$file.Position)))
            if ($size -lt $Cursor.Offset -or $Cursor.Anchor -cne $anchor){
                # CS2 can truncate console.log on startup. Never rewind once
                # we have observed this launch or sent the connection request.
                if ($Cursor.Started){throw 'Join log changed.'}
                $Cursor.Offset=0L
            }
        }
        $file.Position=$Cursor.Offset
        $count=$size-$Cursor.Offset
        if ($count -gt 4MB){throw 'Join log too large.'}
        if (!$count){return ''}
        $Cursor.Started=$true
        $text=[Text.Encoding]::UTF8.GetString($reader.ReadBytes([int]$count))
        return $text.Substring(0,$text.LastIndexOf([char]10)+1)
    } finally {$file.Dispose()}
}

function Get-JoinPhase4([string]$Text,[string]$Endpoint,[switch]$Sent) {
    # Ignore chat and unrelated console output. A menu loopback connection
    # and generic "connection succeeded" messages do not prove arrival.
    $line='(?m)^\d{2}/\d{2} \d{2}:\d{2}:\d{2} '
    $ui=$line+'ChangeGameUIState: \S+ -> CSGO_GAME_UI_STATE_'
    $client=$line+"\[Client\] CL: +Connected to '"
    $hostLine=$line+'\[HostStateManager\] '
    $target=[regex]::Escape($Endpoint)
    if (!$Sent){
        if ($Text -match ($ui+'(?:LOADINGSCREEN|INGAME|PAUSEMENU)') -or
            $Text -match ($hostLine+'(?:.*Remote Connect|.*Quitting|CHostStateMgr::QueueNewRequest\( (?!Idle ))') -or
            $Text -match ($client+"(?!loopback:1')") -or $Text -match ($line+'\[CommandLine\] .*?(?:\+connect|DELAYED COMMAND: connect)')){return 'Busy'}
        $launch=[regex]::Match($Text,$line+'\[CommandLine\] -steam\b[^\r\n]* -condebug\b')
        $menu=[regex]::Match($Text,$ui+'MAINMENU\r?$')
        $loop=[regex]::Match($Text,$client+"loopback:1'\r?$")
        if ($launch.Success -and $menu.Index -gt $launch.Index -and $loop.Index -gt $menu.Index){return 'Ready'}
    } else {
        if ($Text -match ($client+"(?!$target'\r?$)") -or $Text -match ($hostLine+".*Remote Connect \((?!$target\))") -or
            $Text -match ($hostLine+'Host activate: (?!Remote Connect )') -or $Text -match ($ui+'MAINMENU')){return 'Busy'}
        $connected=[regex]::Match($Text,$client+"$target'\r?$")
        $game=[regex]::Match($Text,$ui+'INGAME\r?$')
        $activated=[regex]::Match($Text,$hostLine+"Host activate: Remote Connect \($target\)\r?$")
        if ($connected.Success -and $game.Index -gt $connected.Index -and $activated.Index -gt $connected.Index){return 'Connected'}
    }
    return 'Waiting'
}

function Get-JoinSteam4([string]$Stamp,[string]$SteamPath) {
    $null=Assert-SeatGamesUser
    $null=Assert-PlayerAccount4 $Stamp
    $active=Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam\ActiveProcess' -ErrorAction Stop
    $steam=Get-Process -Id $active.pid -ErrorAction Stop
    if (!$active.ActiveUser -or $steam.SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId -or
        $steam.Path -ine $SteamPath){throw 'Check the Steam player session.'}
    return "$($steam.Id)/$($steam.StartTime.Ticks)/$($active.ActiveUser)"
}

function Get-JoinProcess4([string]$Path,[datetime]$Since) {
    $games=@(Get-Process -Name cs2,VALORANT,VALORANT-Win64-Shipping,FortniteClient-Win64-Shipping -ErrorAction SilentlyContinue)
    if (!$games.Count){return ''}
    $game=$games[0]
    if ($games.Count -ne 1 -or $game.SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId -or
        $game.StartTime -lt $Since -or $game.Path -ine $Path){throw 'Join session changed.'}
    return "$($game.Id)/$($game.StartTime.Ticks)"
}

function Start-PlayerJoin4($Options,$Layout,[string]$Endpoint,[string]$Stamp) {
    $mutex=[Threading.Mutex]::new($false,'Local\StationDesk-CS2-Join')
    $owned=$false
    try {
        $owned=$mutex.WaitOne(0)
        if (!$owned){throw 'Join session changed.'}
        $identity=Get-JoinSteam4 $Stamp $Options.FilePath
        $exe="$($Layout.Game)\bin\win64\cs2.exe"
        $path="$($Layout.Game)\csgo\console.log"
        Assert-StudioGamePath $exe
        $cursor=New-JoinCursor4 $path
        Assert-StudioGameActor -Player
        $since=Get-Date
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $Options.ArgumentList='-applaunch 730 -condebug'
        Start-Process @Options -ErrorAction Stop
        $process=''
        $readyAt=$null
        $sent=$false
        while ($timer.Elapsed.TotalSeconds -lt 100){
            Start-Sleep -Milliseconds 500
            $current=Get-JoinProcess4 $exe $since
            if ($process -and $current -cne $process){throw 'Join session changed.'}
            if (!$sent -and $timer.Elapsed.TotalSeconds -ge 55){throw 'Join menu timeout.'}
            if (!$current){continue}
            $process=$current
            $phase=Get-JoinPhase4 (Read-JoinLog4 $cursor) $Endpoint -Sent:$sent
            if ($phase -eq 'Busy'){throw 'Join session changed.'}
            if ($phase -eq 'Waiting'){continue}
            if ($sent){
                if ($phase -eq 'Connected' -and (Get-JoinSteam4 $Stamp $Options.FilePath) -ceq $identity){
                    return "CS2 connected to $Endpoint."
                }
                throw 'Join session changed.'
            }
            if ($null -eq $readyAt){$readyAt=$timer.Elapsed.TotalSeconds;continue}
            if ($timer.Elapsed.TotalSeconds -lt ($readyAt+2)){continue}
            $warm=Get-SeatGamesClient Steam
            $proc=Get-CimInstance Win32_Process -Filter ('ProcessId='+($process.Split('/')[0]))
            if ($warm.FilePath -ine $Options.FilePath -or (Get-JoinSteam4 $Stamp $warm.FilePath) -cne $identity -or
                !$proc -or $proc.CommandLine -notmatch '\s-condebug(?:\s|$|\x22)' -or $proc.CommandLine -match '\+connect' -or
                (Invoke-CimMethod -InputObject $proc -MethodName GetOwner).User -ine 'User' -or
                (Get-JoinProcess4 $exe $since) -cne $process -or (Get-JoinPhase4 (Read-JoinLog4 $cursor) $Endpoint) -ne 'Ready'){
                throw 'Join session changed.'
            }
            if ($timer.Elapsed.TotalSeconds -ge 55){throw 'Join menu timeout.'}
            $cursor=New-JoinCursor4 $path
            $cursor.Started=$true
            $warm.ArgumentList="steam://connect/$Endpoint"
            Start-Process @warm -ErrorAction Stop
            $sent=$true
        }
        throw 'Join unconfirmed.'
    } finally {
        if ($owned){$mutex.ReleaseMutex()}
        $mutex.Dispose()
    }
}
