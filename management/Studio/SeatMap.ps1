# This is event data, separate from the signed application. Each immutable version
# is addressed by its generation and the exact hash of the reviewed public CSV.
function Get-StationData4([string]$Child,[switch]$Create) {
    if ($Child -cnotin 'Seats','Desktop','Games','Servicing','Drivers','Chrome','Sensors','Incoming'){throw 'Invalid station data category.'}
    $base='C:\Program Files\StationDesk Data'
    foreach ($path in @('C:\Program Files',$base,"$base\$Child")){
        if ($Create -and ![IO.Directory]::Exists($path)){$null=[IO.Directory]::CreateDirectory($path)}
        if ([IO.Directory]::Exists($path) -and ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint)){
            throw 'Unexpected link in station data.'
        }
    }
    return "$base\$Child"
}
function New-PlayerSignIn4 {
    $lines=@('Seat,PublicProfileURL')+@(foreach($i in 1..15){'PC-{0:00},' -f $i})
    $body=($lines -join "`r`n")+"`r`n"
    $bytes=[Text.Encoding]::ASCII.GetBytes($body)
    $map=ConvertFrom-StudioSteamSeats $body
    return [pscustomobject]@{Hash=Get-StudioGameHash $bytes;Map=$map;Bytes=$bytes;Count=0;Flexible=[string[]]@();HasMode=$false}
}
function Get-StrictEventAccounts4($Source) {
    if (!$Source -or $Source.Count -ne 10 -or !$Source.Bytes -or
        $Source.Bytes.Length -gt 4096 -or (Get-StudioGameHash $Source.Bytes) -cne $Source.Hash) {
        throw 'Choose the reviewed list of ten event accounts first.'
    }
    $original=ConvertFrom-StudioSteamSeats ([Text.UTF8Encoding]::new($false,$true).GetString($Source.Bytes)) -AsDocument
    if ($original.HasMode) {throw 'Choose the original two-column event list.'}
    foreach ($i in 1..10) {
        $name='PC-{0:00}' -f $i
        if (!$original.Map[$name] -or $original.Map[$name] -ne $Source.Map[$name]) {
            throw 'The event list changed. Check all ten source assignments.'
        }
    }
    return $original.Map
}
# A single event version can mix assigned and player-owned accounts. Rebuild
# from the reviewed ten-profile source each time. Omit IDs for player seats.
function New-MixedSignIn4($Source,[string[]]$PlayerSeats) {
    $original=Get-StrictEventAccounts4 $Source
    if (!$PlayerSeats -or $PlayerSeats.Count -ge 10) {throw 'For a mixed list, choose one to nine player seats.'}
    $own=@{}
    foreach($name in $PlayerSeats) {
        if ($name -cnotmatch '^PC-(?:0[1-9]|10)\z' -or $own.ContainsKey($name)){throw 'Invalid or duplicate player seat.'}
        $own[$name]=$true
    }
    $lines=@('Seat,PublicProfileURL')+@(foreach($i in 1..15){
        $name='PC-{0:00}' -f $i
        if ($i -gt 10 -or $own.ContainsKey($name)){"$name,"}
        else {"$name,"+(76561197960265728L+$original[$name]).ToString([Globalization.CultureInfo]::InvariantCulture)}
    })
    $body=($lines -join "`r`n")+"`r`n"
    $map=ConvertFrom-StudioSteamSeats $body
    $bytes=[Text.Encoding]::ASCII.GetBytes($body)
    return [pscustomobject]@{Hash=Get-StudioGameHash $bytes;Map=$map;Bytes=$bytes;Count=(10-$own.Count);Flexible=[string[]]@();HasMode=$false}
}
function New-FlexibleSignIn4($Source,[string[]]$FlexibleSeats) {
    $original=Get-StrictEventAccounts4 $Source
    if (!$FlexibleSeats -or $FlexibleSeats.Count -gt 10) {throw 'Choose one to ten flexible seats.'}
    $allowed=@{}
    foreach ($name in $FlexibleSeats) {
        if ($name -cnotmatch '^PC-(?:0[1-9]|10)\z' -or $allowed.ContainsKey($name)) {throw 'Invalid or duplicate flexible seat.'}
        $allowed[$name]=$true
    }
    # Keep every event assignment. Older clients reject this three-column format.
    $lines=@('Seat,PublicProfileURL,Mode')+@(foreach ($i in 1..15) {
        $name='PC-{0:00}' -f $i
        if ($i -gt 10) {"$name,,Player"}
        else {
            $mode=if ($allowed.ContainsKey($name)) {'Flexible'} else {'Event'}
            $profile=(76561197960265728L+$original[$name]).ToString([Globalization.CultureInfo]::InvariantCulture)
            "$name,$profile,$mode"
        }
    })
    $body=($lines -join "`r`n")+"`r`n"
    $parsed=ConvertFrom-StudioSteamSeats $body -AsDocument
    $bytes=[Text.Encoding]::ASCII.GetBytes($body)
    return [pscustomobject]@{Hash=Get-StudioGameHash $bytes;Map=$parsed.Map;Bytes=$bytes;Count=10;Flexible=$parsed.Flexible;HasMode=$true}
}
function Get-SeatDocument4([string]$Path,[string]$Digest='') {
    if (!(Test-StudioSensorPath $Path -BuildInput) -or [IO.FileInfo]::new($Path).Length -gt 4096){throw 'Use a local Steam seat CSV of at most 4096 bytes.'}
    $bytes=[IO.File]::ReadAllBytes($Path)
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$actual=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}finally{$sha.Dispose()}
    if ($Digest -and $actual -cne $Digest){throw 'Seat list checksum changed. Review the approved version.'}
    $parsed=ConvertFrom-StudioSteamSeats ([Text.UTF8Encoding]::new($false,$true).GetString($bytes)) -AsDocument
    $map=$parsed.Map
    foreach ($i in 1..10){if (!$map.ContainsKey(('PC-{0:00}' -f $i))){throw 'Expected PC-01 through PC-10 exactly once.'}}
    $count=@($map.Values|Where-Object {$_ -gt 0}).Count
    # Each playing PC has an explicit row. A blank profile means player sign-in.
    # ConvertFrom-StudioSteamSeats checks uniqueness, type and extra seats.
    [pscustomobject]@{Hash=$actual;Map=$map;Bytes=$bytes;Count=$count;Flexible=$parsed.Flexible;HasMode=$parsed.HasMode}
}
function Read-SeatMap4([string]$Root=(Get-StationData4 Seats)) {
    if (![IO.Directory]::Exists($Root)){return}
    if (!(Test-StudioSensorPath $Root -Folder -BuildInput)){throw 'Invalid seat data folder.'}
    $current=$null
    $seen=@{}
    foreach($path in [IO.Directory]::EnumerateFileSystemEntries($Root)){
        $name=[IO.Path]::GetFileName($path)
        if ($name -cmatch '^pending-[0-9a-f]{32}\z'){continue}
        if ($name -cnotmatch '^([1-9][0-9]{9})\.([0-9A-F]{64})\.csv\z' -or $seen.ContainsKey($Matches[1])){
            throw 'Unexpected or conflicting seat list. Review the station locally.'
        }
        $version=$Matches[1];$hash=$Matches[2];$seen[$version]=$true
        if (!$current -or $version -cgt $current.Version){$current=@{Version=$version;Hash=$hash;Path=$path}}
    }
    if ($current){
        $doc=Get-SeatDocument4 $current.Path $current.Hash
        $current.Map=$doc.Map;$current.Count=$doc.Count
        $current.Flexible=$doc.Flexible;$current.HasMode=$doc.HasMode
        return [pscustomobject]$current
    }
}
function Install-SeatMap4([string]$Path,[string]$Hash,[string]$Version,[string]$Root=(Get-StationData4 Seats -Create)){
    if ($Version -cnotmatch '^[1-9][0-9]{9}\z' -or $Hash -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid assignment version or digest.'}
    $doc=Get-SeatDocument4 $Path $Hash
    $prev=Read-SeatMap4 $Root
    if ($prev -and ($prev.Version -cgt $Version -or ($prev.Version -ceq $Version -and $prev.Hash -cne $Hash))){throw 'Stale or conflicting seat map. Review the current version.'}
    if (!$prev -or $prev.Version -cne $Version) {
        $tmp="$Root\pending-$([guid]::NewGuid().ToString('N'))"
        try {
            [IO.File]::WriteAllBytes($tmp,$doc.Bytes)
            $null=Get-SeatDocument4 $tmp $Hash
            [IO.File]::Move($tmp,"$Root\$Version.$Hash.csv")
        } finally {if([IO.File]::Exists($tmp)){[IO.File]::Delete($tmp)}}
    }
    $check=Read-SeatMap4 $Root
    if ($check.Hash -cne $Hash -or $check.Version -cne $Version){throw 'Could not verify the installed seat assignment.'}
    return "Verified seat list $Version with $($doc.Count) event assignments."
}
function Test-ActiveSeat4($Seat) {
    if ($Seat.Signal -cne 'Account active') {return $false}
    if ($Seat.Assignment -cin 'Matched','Unassigned') {return $true}
    return ($Seat.Assignment -ceq 'Player account' -and $Seat.Flexible -is [bool] -and $Seat.Flexible -and
        $Seat.Version -cmatch '^[1-9][0-9]{9}\z' -and $Seat.Hash -cmatch '^[A-F0-9]{64}\z')
}
function Assert-PlayerAccount4([string]$Stamp='') {
    $result=Get-StudioSteamSeat (Get-StudioAppMap)
    if (!(Test-ActiveSeat4 $result)){
        throw 'Check the Steam assignment. Open Steam and sign in to the correct account.'
    }
    if ($Stamp -and $Stamp -cne "$($result.Version).$($result.Hash)"){throw 'Steam assignments changed. Refresh first.'}
    return $result
}
