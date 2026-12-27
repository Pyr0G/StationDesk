#Requires -Version 5.1
# Verify all ten-seat arrangements in both packages without launching the UI or contacting a station.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Release,
    [Parameter(Mandatory)][ValidatePattern('^[A-Fa-f0-9]{64}\z')][string]$ReceiptSHA256,
    [ValidatePattern('^[A-Fa-f0-9]{40}\z')][string]$RequiredPublisher,
    [string]$SourceCsv,
    [ValidatePattern('^[A-Fa-f0-9]{64}\z')][string]$SourceSHA256
)
$ErrorActionPreference='Stop'
if ([bool]$SourceCsv -ne [bool]$SourceSHA256){throw 'Supply both the reviewed source CSV and its independent SHA-256, or omit both for synthetic profiles.'}
if ($SourceCsv -and ($SourceCsv -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($SourceCsv) -ine $SourceCsv -or
    [IO.DriveInfo]::new($SourceCsv.Substring(0,3)).DriveType -notin 'Fixed','Removable')){throw 'Use an absolute local path for the public seat list.'}
$params=@{Release=$Release;ReceiptSHA256=$ReceiptSHA256}
if ($RequiredPublisher){$params.RequiredPublisher=$RequiredPublisher}
$packages=@(& "$PSScriptRoot\Test-StudioRelease.ps1" @params)
if ($packages.Count -ne 2){throw 'Check the release receipt.'}
$directory=(Resolve-Path -LiteralPath $Release).Path
$baseId=76561197960265728L
$labels=@(foreach($i in 1..15){'PC-{0:00}' -f $i})
$mockNumbers=@(1L,42L,117L,65537L,1000000000L,2147483647L,2147483648L,3000000000L,4294967294L,4294967295L)
$mode=if ($SourceCsv){'Reviewed public file'}else{'Synthetic range and boundary values'}
$toolHash=(Get-FileHash -LiteralPath $PSCommandPath).Hash

function Test-PackageAssignments4([string]$Role) {
    $package=@($packages|Where-Object Role -ceq $Role)
    if ($package.Count -ne 1 -or $package[0].Manifest -cnotmatch '^[A-F0-9]{64}\z'){throw 'Check the package identity.'}
    . "$directory\$Role\Studio\Games.ps1"
    . "$directory\$Role\Studio\Sensors.ps1"
    if ($SourceCsv){
        $source=Get-SeatDocument4 $SourceCsv $SourceSHA256.ToUpperInvariant()
    }else{
        $rows=@('Seat,PublicProfileURL')+@(foreach($i in 0..9){
            $labels[$i]+',https://steamcommunity.com/profiles/'+($baseId+$mockNumbers[$i]).ToString([Globalization.CultureInfo]::InvariantCulture)+'/'
        })
        $csv=($rows -join "`r`n")+"`r`n"
        $data=[Text.Encoding]::ASCII.GetBytes($csv)
        $source=[pscustomobject]@{Bytes=$data;Hash=Get-StudioGameHash $data;Count=10;Map=ConvertFrom-StudioSteamSeats $csv}
    }
    if ($source.Count -ne 10){throw 'The source needs a different reviewed public profile on each of PC-01 through PC-10.'}

    # Read the expected numeric values independently of the package parser.
    $reference=@{}
    $inputText=([Text.UTF8Encoding]::new($false,$true).GetString($source.Bytes)).TrimStart([char]0xfeff)
    foreach ($row in ConvertFrom-Csv -InputObject $inputText){
        $pc=$row.Seat.Trim()
        $profile=$row.PublicProfileURL.Trim()
        if (!$profile){continue}
        if ($profile -cnotmatch '([0-9]{17})/?\z' -or $reference.ContainsKey($pc)){throw 'Invalid public source records.'}
        $reference[$pc]=[long]$Matches[1]-$baseId
    }
    if ($reference.Count -ne 10){throw 'Check the public seat count.'}
    foreach ($i in 0..9){
        $key=$labels[$i]
        if ($reference[$key] -ne $source.Map[$key] -or (!$SourceCsv -and $reference[$key] -ne $mockNumbers[$i])){
            throw 'The source parser changed an assignment.'
        }
    }

    # Replace the local registry, PID and installed-list readers only within this function.
    # No player process, roster, profile service or actual Steam session is queried.
    $marker=[pscustomobject]@{Values=@{pid=404;ActiveUser=0}}
    $marker|Add-Member -MemberType ScriptMethod -Name GetValueKind -Value {param($Name) 'DWord'}
    $marker|Add-Member -MemberType ScriptMethod -Name GetValue -Value {param($Name) $this.Values[$Name]}
    function Read-SeatMap4 {return $fixture}
    function Get-StudioSteamSignal($Apps,[long]$Expected=0) {
        if ($Expected -ne $wanted){throw 'The sensor requested the wrong profile.'}
        Get-StudioSteamIndicator $marker $Apps.steam $Expected
    }
    $steam=@{steam=@(404)}
    $unique=@{}
    $assigned=0
    $player=0
    $start=[DateTime]::UtcNow
    for ($mask=0;$mask -lt 1024;$mask++){
        $own=@(foreach ($i in 0..9){if ($mask -band (1 -shl $i)){$labels[$i]}})
        if (!$mask){$doc=$source}
        elseif ($mask -eq 1023){$doc=New-PlayerSignIn4}
        else {$doc=New-MixedSignIn4 $source $own}
        if ($doc.Count -ne 10-$own.Count -or $doc.Hash -cne (Get-StudioGameHash $doc.Bytes) -or $unique.ContainsKey($doc.Hash)){
            throw "Check assignment counts and list digests for $Role."
        }
        $unique[$doc.Hash]=$true
        $text=[Text.UTF8Encoding]::new($false,$true).GetString($doc.Bytes)
        $parsed=ConvertFrom-StudioSteamSeats $text
        $fixture=@{Version='1798128000';Hash=$doc.Hash;Map=$parsed}
        $expectedRows=[Collections.Generic.List[string]]::new()
        $expectedRows.Add('Seat,PublicProfileURL')
        foreach ($i in 0..14){
            $seat=$labels[$i]
            $wanted=0L
            if ($i -lt 10 -and $seat -notin $own){$wanted=$reference[$seat]}
            $expectedRow="$seat,"
            if ($wanted){$expectedRow+=($baseId+$wanted).ToString([Globalization.CultureInfo]::InvariantCulture)}
            $expectedRows.Add($expectedRow)
            if (($i -lt 10 -or $mask) -and (!$parsed.ContainsKey($seat) -or $parsed[$seat] -ne $wanted -or $doc.Map[$seat] -ne $wanted)){
                throw 'An assignment changed during serialization.'
            }
            $marker.Values.ActiveUser=0
            $out=Get-StudioSteamSeat $steam $seat
            if ($out.Signal -cne 'Sign-in required'){throw 'Check the simulated signed-out state.'}
            $marker.Values.ActiveUser=if ($wanted -eq 23L){24}else{23}
            $other=Get-StudioSteamSeat $steam $seat
            if (!$wanted){
                if ($out.Assignment -cne 'Unassigned' -or $other.Assignment -cne 'Unassigned' -or
                    $other.Signal -cne 'Account active' -or $other.Check.Status -cne 'PASS'){throw 'Unexpected account check on a player seat.'}
                $player++
            }else{
                $marker.Values.ActiveUser=[BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]$wanted),0)
                $correct=Get-StudioSteamSeat $steam $seat
                if ($out.Assignment -cne 'Signed out' -or $out.Check.Status -cne 'REVIEW' -or
                    $other.Assignment -cne 'Wrong account' -or $other.Check.Status -cne 'FAIL' -or
                    $correct.Assignment -cne 'Matched' -or $correct.Check.Status -cne 'PASS'){
                    throw 'The package misclassified an assigned account.'
                }
                $assigned++
            }
        }
        # A player row must be completely blank apart from the seat label. Keep no discarded IDs.
        if ($mask -and $text -cne (($expectedRows -join "`r`n")+"`r`n")){throw 'Check the complete derived list.'}
    }
    if ($assigned -ne 5120 -or $player -ne 10240 -or $unique.Count -ne 1024 -or (Get-StudioGameHash $source.Bytes) -cne $source.Hash){
        throw 'Not all assignment models passed.'
    }
    if ($SourceCsv -and (Get-FileHash -LiteralPath $SourceCsv).Hash -cne $source.Hash){throw 'Source changed during the test.'}
    [pscustomobject][ordered]@{
        Role=$Role;Manifest=$package[0].Manifest;Tool=$toolHash;Source=$mode
        Models=$unique.Count;Mixed=1022;Assigned=$assigned;Player=$player
        Observations=3*$assigned+2*$player;StartedUTC=$start.ToString('o');FinishedUTC=[DateTime]::UtcNow.ToString('o')
        Scope='In-memory lists and simulated Steam readings. No sign-in, network request, station change or publication.'
    }
}
foreach ($kind in 'Server','Client'){Test-PackageAssignments4 $kind}
