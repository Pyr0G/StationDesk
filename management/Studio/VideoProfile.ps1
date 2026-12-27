# Automatic writes run only in the local, standard User session.
# Dashboard probes return status text and never the account number or a path.
function Get-VideoReview4($Layout,$Pack) {
    $apps=Get-StudioAppMap
    $seat=Get-StudioSteamSeat $apps
    if (!(Test-ActiveSeat4 $seat)){return 'Verify the active Steam seat'}
    if ($apps['cs2']){return 'Game open / check after exit'}
    $account=[Security.Principal.NTAccount]::new([Environment]::MachineName,'User')
    $sid=$account.Translate([Security.Principal.SecurityIdentifier]).Value
    $key=[Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\Software\Valve\Steam\ActiveProcess",$false)
    if (!$key){return 'Check Steam locally'}
    try {
        $number=[long]$key.GetValue('ActiveUser') -band 4294967295L
        if (!$number -or (Get-StudioSteamIndicator $key $apps['steam'] $number) -ne 'Account active'){return 'Check Steam locally'}
    } finally {$key.Close()}
    $folder="$($Layout.Steam)\userdata\$number\730\local\cfg"
    $state="$folder\StationDesk-Video"
    if (![IO.File]::Exists("$folder\cs2_video.txt")){
        if (!$Pack.Video -or $Pack.Video.Contains('defaultres') -or $Pack.Video.Count -ne 13){return 'Missing video / review'}
        return Get-MissingVideoStatus4 "$folder\cs2_video.txt" $state
    }
    Assert-StudioGamePath $folder -Folder
    if ([IO.File]::Exists("$state\manual.txt")){return 'Restored / automatic video off'}
    $patch=Get-StudioVideoPatch (Read-StudioGameBytes "$folder\cs2_video.txt") $Pack.Video
    if (!$patch.Changed){return "$($patch.Found) of $($Pack.Video.Count) quality fields match"}
    if ([IO.File]::Exists("$state\applied.sha256") -and [Text.Encoding]::ASCII.GetString((Read-StudioGameBytes "$state\applied.sha256" 64)) -ceq $Pack.ManifestHash){
        return 'Local or Steam Cloud changes / review'
    }
    return "$($patch.Changed) quality fields pending"
}
function Invoke-VideoDefault4 {
    $lock=[Threading.Mutex]::new($false,'Local\StationDesk-VideoDefault')
    $held=$false
    try {
        try {$held=$lock.WaitOne(0)}catch [Threading.AbandonedMutexException]{$held=$true}
        if (!$held){return 'Waiting'}
        Assert-StudioGameActor -Player
        if ((Get-Default4) -ne 'StationDesk'){return 'Off'}
        $seat=Assert-PlayerAccount4
        $layout=Get-StudioGameLayout
        $pack=Get-StudioPreset $layout.Bundle
        if (!$pack.Video -or $pack.Video.Contains('defaultres')){return 'Off'}
        $profile=Get-StudioVideoTarget $layout
        if ([IO.File]::Exists("$($profile.State)\manual.txt")){return 'Manual'}
        $result=Invoke-StudioGames ApplyVideo -Automatic -ExpectedProfile $profile.Path -ExpectedMap "$($seat.Version).$($seat.Hash)"
        if (!$result.Ok){return 'Review'}
        return 'Verified'
    } finally {if ($held){$lock.ReleaseMutex()};$lock.Dispose()}
}
function Watch-FirstVideo4 {
    # Keep the one-hour startup window across switches. The last identity
    # stays in this User process only. Do not repeatedly write a handled file.
    $end=[datetime]::UtcNow.AddHours(1)
    $last=''
    while([datetime]::UtcNow -lt $end){
        Start-Sleep -Seconds 12
        try {
            if ((Get-Default4) -ne 'StationDesk'){return}
            if (Get-Process -Name cs2,VALORANT,VALORANT-Win64-Shipping,FortniteClient-Win64-Shipping -ErrorAction SilentlyContinue){continue}
            if (!(Get-Process -Name steam -ErrorAction SilentlyContinue)){$last='';continue}
            $active=Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam\ActiveProcess' -ErrorAction Stop
            if (!$active.ActiveUser){$last='';continue}
            $session="$($active.pid)/$($active.ActiveUser)"
            if ($last -ceq $session){continue}
            $result=Invoke-VideoDefault4
            if ($result -eq 'Off'){return}
            if ($result -in 'Verified','Review','Manual'){$last=$session}
        } catch {
            # Steam and the user's account folder may still be starting.
            # Do not log player file paths or make a partial write.
        }
    }
}
