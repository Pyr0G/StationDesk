#Requires -Version 5.1
# Read-only probes. Run on the station, never on a remote CIM target. No credentials,
# account names, process IDs, raw CSV or provider error messages leave this module.
. "$PSScriptRoot\SeatMap.ps1"
. "$PSScriptRoot\SensorCapture.ps1"
. "$PSScriptRoot\GpuTelemetry.ps1"
. "$PSScriptRoot\HwInfoMemory.ps1"

function Test-StudioSensorPath([string]$Path,[switch]$Folder,[switch]$BuildInput) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or [IO.Path]::GetFullPath($Path) -ine $Path) {return $false}
    $item=$Path.Substring(0,3)
    if ($item -ine 'C:\' -and (!$BuildInput -or [IO.DriveInfo]::new($item).DriveType -notin 'Fixed','Removable')) {return $false}
    foreach ($name in $Path.Substring(3).Split('\')) {
        if (!$name -or $name.Contains(':')) {return $false}
        $item=[IO.Path]::Combine($item,$name)
        if (![IO.File]::Exists($item) -and ![IO.Directory]::Exists($item)) {return $false}
        if ([IO.File]::GetAttributes($item) -band [IO.FileAttributes]::ReparsePoint) {return $false}
    }
    if ($Folder) {return [IO.Directory]::Exists($item)}
    return [IO.File]::Exists($item) -and [IO.FileInfo]::new($item).Length -gt 0
}

function Read-StudioSensorCsv([string]$Path) {
    # Capture sizes can grow to gigabytes. Read a bounded header and tail, allowing
    # a writer to append/rotate the file without ever consuming an incomplete row.
    if (!(Test-StudioSensorPath $Path)) {return}
    $share=[IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $s=[IO.File]::Open($Path,'Open','Read',$share)
    try {
        $length=$s.Length
        $head=[byte[]]::new([int][math]::Min(65536L,$length))
        if ($s.Read($head,0,$head.Length) -ne $head.Length) {return}
        $header=[Text.Encoding]::UTF8.GetString($head)
        $nl=$header.IndexOf([char]10)
        if ($nl -lt 1 -or $header.Contains([char]0)) {return}
        $header=$header.Substring(0,$nl).TrimStart([char]0xfeff).TrimEnd([char]13)
        $tail=[byte[]]::new([int][math]::Min(196608L,$length))
        $s.Position=$length-$tail.Length
        if ($s.Read($tail,0,$tail.Length) -ne $tail.Length) {return}
        $body=[Text.Encoding]::UTF8.GetString($tail)
        $first=$body.IndexOf([char]10)+1
        $last=$body.LastIndexOf([char]10)
        if ($first -le 0 -or $last -le $first) {return}
        $rows=$body.Substring($first,$last-$first).Split([char]10)
        $delimiter=if ($header -match '^\s*"?[^;,"]+"?\s*;') {[char]59} else {[char]44}
        [pscustomobject]@{Header=$header;Delimiter=$delimiter;Rows=$rows}
    } finally {$s.Dispose()}
}

function Convert-StudioCsvFields([string]$Line,[char]$Separator) {
    # HWiNFO may use duplicate column names and quoted sensor names with commas.
    if (!$Line.Contains('"')) {return ,$Line.Split($Separator)}
    $parts=[Collections.Generic.List[string]]::new()
    $field=[Text.StringBuilder]::new()
    $quoted=$false
    foreach ($ch in $Line.ToCharArray()) {
        if ($ch -eq '"') {$quoted=!$quoted}
        elseif (!$quoted -and $ch -eq $Separator) {$parts.Add($field.ToString());$null=$field.Clear()}
        else {$null=$field.Append($ch)}
    }
    if ($quoted) {throw 'Incomplete CSV record.'}
    $parts.Add($field.ToString())
    return ,$parts.ToArray()
}

function Open-StudioHwInfo4 {
    $exe='C:\Program Files\HWiNFO64\HWiNFO64.exe'
    if (Get-Process -Name HWiNFO64 -ErrorAction SilentlyContinue) {
        return 'HWiNFO64 is already running. Open Sensors from its notification area icon.'
    }
    if (!(Test-StudioSensorPath $exe)){
        $exe='C:\Program Files\HWiNFO\HWiNFO64.exe'
        if (!(Test-StudioSensorPath $exe)){throw 'Install HWiNFO64 in C:\Program Files\HWiNFO64 first.'}
    }
    $signature=Get-AuthenticodeSignature -LiteralPath $exe -ErrorAction Stop
    if ($signature.Status -ne 'Valid' -or !$signature.SignerCertificate -or
        $signature.SignerCertificate.GetNameInfo('SimpleName',$false) -ine 'REALiX, s.r.o.') {
        throw 'Check the HWiNFO64 publisher signature before starting it.'
    }
    try {
        Start-Process -FilePath $exe -WorkingDirectory ([IO.Path]::GetDirectoryName($exe)) -Verb RunAs -WindowStyle Normal -ErrorAction Stop
    } catch {
        if ($_.Exception.NativeErrorCode -eq 1223){return 'HWiNFO64 launch cancelled.'}
        throw 'Could not open HWiNFO64. Check installation and administrator approval.'
    }
    return 'Choose Sensors-only, then Start Logging in HWiNFO64.'
}

function Get-StudioHWiNFO($Csv,[datetime]$Now,[switch]$All) {
    if (!$Csv) {return}
    $names=Convert-StudioCsvFields $Csv.Header $Csv.Delimiter
    $values=Convert-StudioCsvFields $Csv.Rows[-1].TrimEnd([char]13) $Csv.Delimiter
    if ($values.Count -ne $names.Count -or $names.Count -lt 3) {return}
    # Windows can postpone updating a file's LastWriteTime until it closes.
    # Read the sensor timestamp in station-local time instead.
    $stamp=[datetime]::MinValue
    $day=$values[0].Trim()
    $time=$values[1].Trim().Replace(',','.')
    # HWiNFO writes e.g. 9:46:0.772 at the minute boundary. Single m and s
    # accept both padded and unpadded fields without relaxing the age check.
    $formats=[string[]]@('d.M.yyyy H:m:s.FFFFFFF','d.M.yyyy H:m:s',
        'yyyy-MM-dd H:m:s.FFFFFFF','yyyy-MM-dd H:m:s','M/d/yyyy H:m:s.FFFFFFF','M/d/yyyy H:m:s',
        'd/M/yyyy H:m:s.FFFFFFF','d/M/yyyy H:m:s','d-M-yyyy H:m:s.FFFFFFF','d-M-yyyy H:m:s')
    if (![datetime]::TryParseExact("$day $time",$formats,[Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AllowWhiteSpaces,[ref]$stamp)) {return}
    $age=($Now-$stamp).TotalSeconds
    if ($age -lt -2 -or $age -gt 15) {return}
    $peak=$null
    $gpu=$null
    $temp=$null
    $gpuCount=0
    $tempCount=0
    for ($i=2;$i -lt $names.Count;$i++) {
        # Also support Pro's "sensor name|value name" header. Match exact
        # measurements, never a GPU hot spot, CPU limit or board temperature.
        $name=($names[$i] -split '\|')[-1].Trim()
        $cpuLabel=$name -match '^CPU (Package|Die \(average\)|\(Tctl/Tdie\)|\(Tdie\))\s*\[[^\]]?C\]$'
        $tempLabel=$name -match '^GPU (Global )?Temperature\s*\[[^\]]?C\]$'
        $gpuLabel=$name -match '^GPU Core Load\s*\[%\]$'
        if ($tempLabel) {$tempCount++}
        if ($gpuLabel) {$gpuCount++}
        if (!$cpuLabel -and !$tempLabel -and !$gpuLabel) {continue}
        $raw=$values[$i].Trim().Replace(',','.')
        if ($raw -notmatch '^\d{1,3}(?:\.\d+)?$') {continue}
        $c=[double]$raw
        if ($cpuLabel -and $c -gt 0 -and $c -le 130 -and ($null -eq $peak -or $c -gt $peak)) {$peak=$c}
        if ($tempLabel -and $c -gt 0 -and $c -le 130) {$temp=[math]::Round($c,1)}
        if ($gpuLabel -and $c -le 100) {$gpu=[math]::Round($c,1)}
    }
    if ($null -ne $peak) {$peak=[math]::Round($peak,1)}
    if (!$All) {return $peak}
    [pscustomobject]@{CpuTempC=$peak;TempC=$(if($tempCount -eq 1){$temp});Gpu=$(if($gpuCount -eq 1){$gpu})}
}

function Add-StudioSensorValues($Data,$Values,[string]$Source,[bool]$SingleGpu) {
    if (!$Values) {return}
    foreach($key in 'CpuTempC','TempC','Gpu'){
        if ($null -ne $Data[$key] -or ($key -ne 'CpuTempC' -and !$SingleGpu)) {continue}
        $v=$Values.$key
        if ($null -eq $v) {continue}
        $label=if($key -eq 'CpuTempC'){'CpuTempSource'}elseif($key -eq 'TempC'){'TempSource'}else{'GpuSource'}
        $Data[$key]=$v
        $Data[$label]=$Source
    }
}

function Read-StudioThermals($Data,$Apps,[bool]$SingleGpu) {
    # A generic sensor label cannot distinguish an iGPU from the event GPU.
    # Only use generic GPU readings when there is one adapter and no native value.
    if ($Apps.ContainsKey('HWiNFO64')) {
        try {Add-StudioSensorValues $Data (Get-StudioHWiNFOMemory) HWiNFO $SingleGpu} catch {}
    }
    try {
        $csv=Read-StudioSensorCsv 'C:\ProgramData\StationDesk\Sensors\HWiNFO.csv'
        Add-StudioSensorValues $Data (Get-StudioHWiNFO $csv ([datetime]::Now) -All) HWiNFO $SingleGpu
    } catch {}
    foreach ($provider in 'LibreHardwareMonitor','OpenHardwareMonitor') {
        if ($null -ne $Data.CpuTempC -and (!$SingleGpu -or ($null -ne $Data.TempC -and $null -ne $Data.Gpu))) {return}
        if (!$Apps.ContainsKey($provider)) {continue}
        try {
            $sensors=Get-CimInstance -Namespace "root\$provider" -ClassName Sensor -Filter "SensorType='Temperature' OR SensorType='Load'" -Property Name,Value,Identifier -OperationTimeoutSec 2 -ErrorAction Stop
            $peak=$null
            $gpu=$null
            $temp=$null
            $adapters=@{}
            foreach ($s in $sensors) {
                if ($SingleGpu -and $s.Identifier -match '^/(gpu(?:intel|nvidia|ati|amd)/\d+)/(temperature|load)/\d+$') {
                    $adapters[$Matches[1]]=$true
                    $type=$Matches[2]
                    if ($null -eq $s.Value -or $s.Name -ine 'GPU Core') {continue}
                    $c=[double]$s.Value
                    if ($type -eq 'temperature' -and $c -gt 0 -and $c -le 130) {$temp=[math]::Round($c,1)}
                    if ($type -eq 'load' -and $c -ge 0 -and $c -le 100) {$gpu=[math]::Round($c,1)}
                    continue
                }
                if ($s.Identifier -notmatch '^/(intelcpu|amdcpu|cpu)/\d+/temperature/\d+$' -or
                    $s.Name -notmatch '^(CPU )?(Package|Die \(average\)|Core \(Tctl/Tdie\)|Tctl/Tdie|Tdie|Core \(Tdie\))$') {continue}
                $c=[double]$s.Value
                if ($c -gt 0 -and $c -le 130 -and ($null -eq $peak -or $c -gt $peak)) {$peak=$c}
            }
            if ($null -ne $peak) {$peak=[math]::Round($peak,1)}
            $values=[pscustomobject]@{CpuTempC=$peak;TempC=$temp;Gpu=$gpu}
            Add-StudioSensorValues $Data $values $provider ($SingleGpu -and $adapters.Count -eq 1)
        } catch {}
    }
}

function Get-StudioFrames($Csv,[hashtable]$GamePids,[long]$QpcNow,[long]$Frequency) {
    if (!$Csv -or !$GamePids.Count -or $Frequency -le 0) {return}
    $header=Convert-StudioCsvFields $Csv.Header $Csv.Delimiter
    $index=@{}
    for ($i=0;$i -lt $header.Count;$i++) {$index[$header[$i].Trim()]=$i}
    foreach ($required in 'Application','ProcessID','SwapChainAddress','CPUStartQPC') {
        if (!$index.ContainsKey($required)) {return}
    }
    $interval=$null
    foreach ($col in 'MsBetweenPresents','FrameTime','MsBetweenAppStart') {
        if ($index.ContainsKey($col)) {$interval=$index[$col];break}
    }
    if ($null -eq $interval) {return}
    $groups=@{}
    $count=0
    # Ignore stale records and never mix processes or swap chains.
    for ($i=$Csv.Rows.Count-1;$i -ge 0 -and $count -lt 1200;$i--) {
        $count++
        $row=$Csv.Rows[$i].Trim().Replace('"','').Split($Csv.Delimiter)
        if ($row.Count -ne $header.Count) {continue}
        $id=$row[$index.ProcessID]
        if (!$GamePids.ContainsKey($id)) {continue}
        $game=$GamePids[$id]
        if ($row[$index.Application] -ine ($game.Process+'.exe')) {continue}
        $swap=$row[$index.SwapChainAddress]
        $stamp=$row[$index.CPUStartQPC]
        $ms=$row[$interval].Replace(',','.')
        if ($stamp -notmatch '^\d{1,18}$' -or $ms -notmatch '^\d{1,5}(\.\d+)?$' -or
            $swap -notmatch '^(?:0x)?[0-9a-f]{1,16}$') {continue}
        $age=($QpcNow-[long]$stamp)/$Frequency
        $number=[double]$ms
        if ($age -lt 0 -or $age -gt 10 -or $number -lt 0.1 -or $number -gt 10000) {continue}
        $key="$id-$swap"
        if (!$groups.ContainsKey($key)) {
            $groups[$key]=[pscustomobject]@{Name=$game.Name;Samples=[Collections.Generic.List[double]]::new();Last=[long]::MaxValue}
        }
        $group=$groups[$key]
        if ([long]$stamp -ge $group.Last) {continue}
        $group.Last=[long]$stamp
        $group.Samples.Add($number)
        if ($group.Samples.Count -eq 240) {break}
    }
    $best=$groups.Values | Sort-Object -Property {$_.Samples.Count} -Descending | Select-Object -First 1
    if (!$best -or $best.Samples.Count -lt 10) {return}
    $n=$best.Samples.Count
    $best.Samples.Sort()
    $mean=($best.Samples | Measure-Object -Average).Average
    $p99=if ($n -ge 100) {[math]::Round($best.Samples[[int][math]::Ceiling($n*0.99)-1],2)}
    [pscustomobject]@{
        FrameGame=$best.Name;FrameSamples=$n;Fps=[math]::Round(1000/$mean,1)
        FrameMs=[math]::Round($mean,2);FrameP99Ms=$p99
    }
}

function Get-StudioAppMap {
    $names=@('steam','RiotClientServices','EpicGamesLauncher','cs2','VALORANT-Win64-Shipping',
        'FortniteClient-Win64-Shipping','LibreHardwareMonitor','OpenHardwareMonitor','HWiNFO64')
    $apps=@{}
    # Keep process identifiers internal solely for joining current samples.
    foreach ($process in (Get-Process -Name $names -ErrorAction SilentlyContinue)) {
        try {
            $name=$process.ProcessName
            if ($name -in $names) {
                if (!$apps.ContainsKey($name)) {$apps[$name]=@()}
                $apps[$name]+=[int]$process.Id
            }
        } catch {}
    }
    return $apps
}

function ConvertFrom-StudioSteamSeats([string]$Text,[switch]$AsDocument) {
    # Narrow CSV schema. Keep IDs as exact integers throughout. No account lookup or profile fetch.
    $rows=$Text.TrimStart([char]0xfeff).TrimEnd([char[]]"`r`n") -split '\r?\n'
    if ($rows.Count -lt 2 -or $rows.Count -gt 16 -or
        $rows[0] -cnotmatch '^(?:Seat|"Seat"),(?:PublicProfileURL|"PublicProfileURL")(?:,(?:Mode|"Mode"))?\z') {
        throw 'Expected Seat,PublicProfileURL with optional Mode.'
    }
    $width=$rows[0].Split(',').Count
    $hasMode=$width -eq 3
    $flexible=[Collections.Generic.List[string]]::new()
    $map=@{}
    $seen=@{}
    for ($i=1;$i -lt $rows.Count;$i++) {
        $columns=$rows[$i].Split(',')
        if ($columns.Count -ne $width) {throw 'Invalid Steam seat row.'}
        for ($index=0;$index -lt $width;$index++) {
            $v=if ($index -eq 2) {$columns[$index]} else {$columns[$index].Trim()}
            if ($v -cmatch '^"([^"]*)"\z') {$v=$Matches[1]}
            $columns[$index]=$v
        }
        $seat=$columns[0]
        if ($seat -cnotmatch '^PC-(?:0[1-9]|1[0-5])\z' -or $map.ContainsKey($seat)) {throw 'Duplicate or invalid seat label.'}
        if ($hasMode) {
            $mode=$columns[2]
            if ($mode -cnotmatch '^(?:Event|Flexible|Player)\z') {throw 'Expected Event, Flexible or Player mode.'}
            if (($mode -ceq 'Player') -ne (!$columns[1])) {throw 'Use a blank profile only for Player seats.'}
            if ($mode -ceq 'Flexible') {$flexible.Add($seat)}
        }
        $map[$seat]=0L
        if (!$columns[1]) {continue}
        if ($seat -cmatch '^PC-1[1-5]\z') {throw 'Only the ten playing seats can have event accounts.'}
        if ($columns[1] -cnotmatch '^(?:https://steamcommunity\.com/profiles/([0-9]{17})/?|([0-9]{17}))\z') {
            throw 'Use an individual SteamID64 or numeric Steam profile URL.'
        }
        $publicId=if ($Matches[1]) {$Matches[1]} else {$Matches[2]}
        # Public individual SteamID, desktop instance, low 32 bits are the account number.
        $number=[long]$publicId - 76561197960265728L
        if ($number -lt 1 -or $number -gt 4294967295L -or $seen.ContainsKey($number)) {throw 'Duplicate or invalid Steam account assignment.'}
        $map[$seat]=$number
        $seen[$number]=$true
    }
    if ($hasMode) {
        foreach ($i in 1..10) {
            if (!$map.ContainsKey(('PC-{0:00}' -f $i))) {throw 'Expected PC-01 through PC-10 exactly once.'}
        }
        # A flexible seat needs all ten assignments to reject another station's event account.
        if ($flexible.Count -and $seen.Count -ne 10) {throw 'Flexible mode requires all ten distinct event profiles.'}
    }
    if ($AsDocument) {return [pscustomobject]@{Map=$map;Flexible=$flexible.ToArray();HasMode=$hasMode}}
    return $map
}

function Read-StudioSteamSeats([string]$Path,[switch]$BuildInput,[switch]$AsDocument) {
    if (!(Test-StudioSensorPath $Path -BuildInput:$BuildInput)) {throw 'Check the protected Steam seat list.'}
    $stream=[IO.File]::Open($Path,'Open','Read','Read')
    try {
        if ($stream.Length -gt 4096) {throw 'Oversized Steam seat list.'}
        $raw=[byte[]]::new([int]$stream.Length)
        if ($stream.Read($raw,0,$raw.Length) -ne $raw.Length) {throw 'Incomplete Steam seat list.'}
        return ConvertFrom-StudioSteamSeats ([Text.UTF8Encoding]::new($false,$true).GetString($raw)) -AsDocument:$AsDocument
    } finally {$stream.Dispose()}
}

function Test-StudioSteamSeats([string]$Path) {
    $map=Read-StudioSteamSeats $Path -BuildInput
    $assigned=@($map.Values | Where-Object {$_ -gt 0}).Count
    $missing=@(1..10 | Where-Object {!$map.ContainsKey(('PC-{0:00}' -f $_))}).Count
    [pscustomobject]@{Assigned=$assigned;Unassigned=10-$assigned;MissingRows=$missing}
}

function Get-StudioSteamIndicator($Key,$ProcessIds,[long]$Expected=0,[long[]]$EventAccounts) {
    if ($Key.GetValueKind('pid') -eq 'DWord' -and $Key.GetValueKind('ActiveUser') -eq 'DWord' -and
        $Key.GetValue('pid') -in $ProcessIds) {
        # GetValue returns a signed Int32 even for unsigned account numbers above 2^31.
        $active=[long]$Key.GetValue('ActiveUser') -band 4294967295L
        if (!$active) {return 'Sign-in required'}
        if ($Expected -and $active -ne $Expected) {
            # Compare the same ActiveUser sample once. No account number leaves this probe.
            if ($EventAccounts -and $EventAccounts.Count -eq 10 -and $Expected -in $EventAccounts -and
                $active -notin $EventAccounts) {return 'Player account'}
            return 'Account mismatch'
        }
        return 'Account active'
    }
    return 'Running'
}

function Get-StudioSteamSignal($Apps,[long]$Expected=0,[long[]]$EventAccounts) {
    if (!$Apps.ContainsKey('steam')) {return 'Closed'}
    # Read only the active-process indicators of the local player. The SSH
    # Administrator's HKCU would describe an unrelated Steam session.
    try {
        $account=[Security.Principal.NTAccount]::new([Environment]::MachineName,'User')
        $sid=$account.Translate([Security.Principal.SecurityIdentifier]).Value
        $key=[Microsoft.Win32.Registry]::Users.OpenSubKey("$sid\Software\Valve\Steam\ActiveProcess",$false)
        if ($key) {
            try {return Get-StudioSteamIndicator $key $Apps['steam'] $Expected $EventAccounts} finally {$key.Close()}
        }
    } catch {}
    return 'Running'
}

function Get-StudioSteamSeat($Apps,[string]$Seat=[Environment]::MachineName,[string]$Path='') {
    $expected=0L
    $invalid=$false;$flexible=$false
    $version='';$digest=''
    if ($Seat -cmatch '^PC-(?:0[1-9]|10)\z') {
        try {
            if ($Path) {$current=Read-StudioSteamSeats $Path -AsDocument}
            else {
                $current=Read-SeatMap4
                if (!$current){throw 'Seat data missing.'}
                $version=$current.Version;$digest=$current.Hash
            }
            $map=$current.Map
            if (!$map.ContainsKey($Seat)) {throw 'Missing seat row.'}
            $expected=$map[$Seat]
            if ($current.PSObject.Properties['Flexible'] -or ($current -is [Collections.IDictionary] -and $current.Contains('Flexible'))) {
                $flexible=$Seat -cin $current.Flexible
            }
        } catch {$invalid=$true;$flexible=$false}
    }
    if ($flexible) {
        $eventAccounts=[long[]]@($map.Values | Where-Object {$_ -gt 0})
        $signal=Get-StudioSteamSignal $Apps $expected $eventAccounts
    } else {$signal=Get-StudioSteamSignal $Apps $expected}
    $player=$flexible -and $signal -ceq 'Player account'
    if ($player) {$signal='Account active'}
    $status='REVIEW'
    if ($invalid) {$detail='Check the Steam seat list. No account comparison available.'}
    elseif (!$expected) {$status='PASS';$detail='No event account assigned. Steam sign-in is managed locally.'}
    elseif ($player) {$status='PASS';$detail='Personal account active. Confirm access in Steam and sign out at handover.'}
    elseif ($flexible -and $signal -eq 'Account mismatch') {$status='FAIL';$detail='This event account belongs to another seat. Switch accounts in Steam.'}
    elseif ($signal -eq 'Account mismatch') {$status='FAIL';$detail='Different Steam account active. Switch to the assigned account in Steam.'}
    elseif ($signal -eq 'Account active') {$status='PASS';$detail='Assigned event account active. Confirm online access in Steam.'}
    elseif ($signal -eq 'Running') {$detail='Steam is running. The active account could not be confirmed.'}
    elseif ($signal -eq 'Closed') {$detail='Steam is closed. Open it to check the assignment. A saved session may still exist.'}
    elseif ($flexible) {$detail='Sign in to the assigned event account or a personal account in Steam.'}
    else {$detail='Sign in to the assigned event account in Steam at the player PC.'}
    $assignment=if($invalid){'Invalid map'}elseif(!$expected){'Unassigned'}elseif($player){'Player account'}elseif($signal -eq 'Account active'){'Matched'}
        elseif($signal -eq 'Account mismatch'){'Wrong account'}elseif($signal -eq 'Running'){'Unknown'}
        elseif($signal -eq 'Closed'){'Steam closed'}elseif($signal -eq 'Sign-in required'){'Signed out'}else{'Unknown'}
    [pscustomobject]@{Signal=$signal;Assignment=$assignment;Version=$version;Hash=$digest;Flexible=$flexible;Check=(New-StudioSensorCheck 'Steam seat' $status $detail)}
}

function Test-StudioGameFiles([string]$Title) {
    $epic='Epic Games\Launcher\Portal\Binaries'
    $steam='C:\Program Files (x86)\Steam'
    $content=$null
    $executables=switch ($Title) {
        'Steam' {"$steam\steam.exe";'C:\Program Files\Steam\steam.exe'}
        'Riot' {'C:\Riot Games\Riot Client\RiotClientServices.exe'}
        'Epic' {
            'C:\Users\User\AppData\Local\Epic Games\Launcher\EpicGamesLauncher.exe'
            foreach ($base in 'C:\Program Files (x86)','C:\Program Files') {
                foreach ($arch in 'Win64','Win32') {"$base\$epic\$arch\EpicGamesLauncher.exe"}
            }
        }
        'CS2' {
            $base="$steam\steamapps\common\Counter-Strike Global Offensive\game"
            $content="$base\csgo"
            "$base\bin\win64\cs2.exe"
        }
        'VALORANT' {
            $base='C:\Riot Games\VALORANT\live\ShooterGame'
            $content="$base\Content\Paks"
            "$base\Binaries\Win64\VALORANT-Win64-Shipping.exe"
        }
        'Fortnite' {
            $base='C:\Users\User\Epic Games\Fortnite\FortniteGame'
            if (!(Test-StudioSensorPath "$base\Binaries\Win64\FortniteClient-Win64-Shipping.exe")) {
                $base='C:\Program Files\Epic Games\Fortnite\FortniteGame'
            }
            $content="$base\Content\Paks"
            "$base\Binaries\Win64\FortniteClient-Win64-Shipping.exe"
        }
        default {throw 'Unknown game.'}
    }
    foreach ($file in $executables) {
        if (!(Test-StudioSensorPath $file)) {continue}
        if (!$content) {return $true}
        if (!(Test-StudioSensorPath $content -Folder)) {return $false}
        foreach ($asset in [IO.Directory]::EnumerateFiles($content)) {
            if ([IO.Path]::GetExtension($asset) -in '.vpk','.pak','.ucas' -and (Test-StudioSensorPath $asset)) {return $true}
        }
    }
    return $false
}

# Identify the running package separately from the deployed image. This is
# a display value only. Approval still requires the independent release pin.
function Get-StationDeskBuild4([ValidateSet('Client','Server')][string]$Role) {
    try {
        $base=[IO.Directory]::GetParent($PSScriptRoot).FullName
        $list="$base\SHA256SUMS.txt"
        if ((Test-StudioSensorPath "$base\StationDesk.$Role.exe" -BuildInput) -and
            (Test-StudioSensorPath $list -BuildInput) -and [IO.FileInfo]::new($list).Length -le 1048576){
            return (Get-FileHash -LiteralPath $list -Algorithm SHA256 -ErrorAction Stop).Hash
        }
    } catch {}
    return ''
}
function Format-StationDeskBuild4([string]$Digest){
    if ($Digest -cmatch '^[0-9A-F]{64}\z'){return '4.1  /  '+$Digest.Substring(0,12)}
    return 'Unavailable'
}

function Get-StudioImageMarker {
    $path='C:\Program Files\StationDesk\ImageVersion.txt'
    if (!(Test-StudioSensorPath $path) -or [IO.FileInfo]::new($path).Length -gt 256) {return 'Unknown'}
    $text=[IO.File]::ReadAllText($path).Trim()
    if ($text -cmatch '^[A-Za-z0-9][A-Za-z0-9_ .+-]{0,62}\z') {return $text}
    return 'Unknown'
}

function Get-StudioVideo {
    $cards=@(Get-CimInstance -ClassName Win32_VideoController -Property Name,DriverVersion,CurrentRefreshRate,PNPDeviceID,
        CurrentHorizontalResolution,CurrentVerticalResolution,ConfigManagerErrorCode -OperationTimeoutSec 3 -ErrorAction Stop)
    if (!$cards.Count) {return}
    $active=@($cards | Where-Object {$_.CurrentHorizontalResolution -and $_.CurrentVerticalResolution} |
        Sort-Object -Property CurrentRefreshRate -Descending)
    $card=if ($active.Count) {$active[0]} else {$cards[0]}
    $refresh=if ($active.Count -and $card.CurrentRefreshRate -gt 1 -and $card.CurrentRefreshRate -lt 2000) {
        [int]$card.CurrentRefreshRate
    }
    $render=Select-StudioGpuCard $cards $card
    if (!$render) {$render=$card}
    $name=([string]$render.Name -replace '[\x00-\x1f]','').Trim()
    $version=[string]$render.DriverVersion
    if (!$name -or $name.Length -gt 120) {$name='Unknown'}
    if ($version -notmatch '^[0-9.]{1,32}$') {$version='Unknown'}
    $ok=($name -notmatch 'Basic (Display|Render)|Unknown' -and $version -ne 'Unknown' -and
        !$render.ConfigManagerErrorCode -and !$card.ConfigManagerErrorCode -and $refresh -gt 60 -and $active.Count -eq 1)
    $mode=if ($refresh) {"$($card.CurrentHorizontalResolution)x$($card.CurrentVerticalResolution) at $refresh Hz"}
        else {'No active refresh mode reported'}
    if ($active.Count -gt 1) {$mode+=". $($active.Count) active controllers. Confirm the game display."}
    if ($render -ne $card) {$mode+=". Display attached to $($card.Name)."}
    [pscustomobject]@{Name=$name;Driver=$version;Refresh=$refresh;Ok=$ok;Detail="$name. Driver $version. $mode"
        RenderCard=$render;Cards=$cards}
}

function Get-StudioTpmState {
    $t=Get-Tpm -ErrorAction Stop
    if (!$t) {return 'Unknown'}
    if (!$t.TpmPresent) {return 'Missing'}
    if (!$t.TpmReady) {return 'Not ready'}
    $v=Get-CimInstance -Namespace root\CIMV2\Security\MicrosoftTpm -ClassName Win32_Tpm -Property SpecVersion -OperationTimeoutSec 3 -ErrorAction Stop
    if ($v.SpecVersion -match '^2\.0(?:,|$)') {return '2.0 ready'}
    if ($v.SpecVersion -match '^1\.') {return 'Version 1.x'}
    return 'Unknown'
}

function Get-StudioVanguard([string]$ValorantState) {
    $driver=Get-CimInstance -ClassName Win32_SystemDriver -Filter "Name='vgk'" -Property State,StartMode,ExitCode -OperationTimeoutSec 3 -ErrorAction Stop
    $service=Get-CimInstance -ClassName Win32_Service -Filter "Name='vgc'" -Property State,StartMode,ExitCode -OperationTimeoutSec 3 -ErrorAction Stop
    if (!$driver -or !$service) {return 'Incomplete'}
    foreach ($part in $driver,$service) {
        if ($part.PSObject.Properties['StartMode'] -and $part.StartMode -eq 'Disabled') {return 'Disabled'}
        if ($part.PSObject.Properties['ExitCode'] -and $null -ne $part.ExitCode -and $part.ExitCode -ne 0) {return 'Service error'}
        if ($part.State -notin 'Running','Stopped') {return 'Unknown'}
    }
    if ($driver.State -ne 'Running') {return 'Stopped'}
    if ($service.State -eq 'Running') {return 'Running'}
    if ($ValorantState -eq 'Running') {return 'Stopped'}
    if ($ValorantState -notin 'Files present','Not detected' -or
        $service.StartMode -notin 'Manual','Auto' -or $null -eq $service.ExitCode) {return 'Unknown'}

    # The fast app map tolerates inaccessible processes. Confirm idle independently
    # before passing a stopped service, including the short VALORANT startup window.
    $filter="Name='VALORANT.exe' OR Name='VALORANT-Win64-Shipping.exe'"
    if (Get-CimInstance -ClassName Win32_Process -Filter $filter -Property Name -OperationTimeoutSec 3 -ErrorAction Stop) {return 'Stopped'}
    return 'Standby'
}

function New-VanguardCheck4([string]$State) {
    switch ($State) {
        'Running' {return New-StudioSensorCheck 'Vanguard' PASS 'Running. The vgk driver and vgc service are running.'}
        'Standby' {return New-StudioSensorCheck 'Vanguard' PASS 'Standby. The vgk driver is running. The vgc service is stopped while VALORANT is closed.'}
        'Incomplete' {$detail='Incomplete. The vgk driver or vgc service is missing.'}
        'Disabled' {$detail='Disabled. The vgk driver or vgc service is disabled.'}
        'Service error' {$detail='Service error. The vgk driver or vgc service reported an error.'}
        'Stopped' {$detail='Stopped. The vgk driver or vgc service is not running.'}
        default {return New-StudioSensorCheck 'Vanguard' REVIEW 'Unknown. Could not verify Vanguard status. Refresh and check locally.'}
    }
    New-StudioSensorCheck 'Vanguard' REVIEW "$detail Check Riot Client and test VALORANT after any required restart."
}

function Get-StudioSshStartup4 {
    try {
        $svc=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\sshd' -ErrorAction Stop
        if ($svc.Start -isnot [int] -or $svc.Start -ne 2) {return 'Not automatic'}
        # Windows can omit DelayedAutoStart for ordinary automatic services.
        if (!$svc.PSObject.Properties['DelayedAutoStart']) {return 'Automatic'}
        if ($svc.DelayedAutoStart -is [int]) {
            if ($svc.DelayedAutoStart -eq 0) {return 'Automatic'}
            if ($svc.DelayedAutoStart -eq 1) {return 'Delayed automatic'}
        }
    } catch {return 'Unknown'}
    return 'Unknown'
}

function Get-StudioSshStartupCheck4([string]$Mode) {
    switch ($Mode) {
        'Delayed automatic' {New-StudioSensorCheck 'SSH delayed start' PASS 'Delayed automatic startup configured.'}
        'Automatic' {New-StudioSensorCheck 'SSH startup' PASS 'Automatic startup configured. Verify after a cold start.'}
        default {New-StudioSensorCheck 'SSH startup' FAIL 'Check the automatic startup setting on the station.'}
    }
}

function New-StudioSensorCheck([string]$Name,[string]$Status,[string]$Detail) {
    [pscustomobject]@{Name=$Name;Status=$Status;Detail=$Detail}
}

function Get-StudioPlayerSid {
    $account=[Security.Principal.NTAccount]::new([Environment]::MachineName,'User')
    $account.Translate([Security.Principal.SecurityIdentifier]).Value
}

# Used by both the physical station and the authenticated readiness request.
# Never request elevation or write registry values while collecting diagnostics.
function Get-StudioPolicyChecks {
    $ErrorActionPreference='Stop'
    try {
        $p=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' `
            -Name EnableLUA,ConsentPromptBehaviorUser,PromptOnSecureDesktop
        if ($p.EnableLUA -isnot [int] -or $p.ConsentPromptBehaviorUser -isnot [int] -or
            $p.PromptOnSecureDesktop -isnot [int]) {throw 'Expected DWORD settings.'}
        if ($p.EnableLUA -eq 0) {
            New-StudioSensorCheck UAC FAIL 'User Account Control is disabled by policy.'
        } elseif ($p.ConsentPromptBehaviorUser -eq 0) {
            New-StudioSensorCheck UAC FAIL 'Windows denies elevation requests from standard users.'
        } elseif ($p.EnableLUA -ne 1 -or $p.ConsentPromptBehaviorUser -notin 1,3 -or $p.PromptOnSecureDesktop -ne 1) {
            New-StudioSensorCheck UAC REVIEW 'Review standard user credential prompts and the secure desktop policy.'
        } else {
            New-StudioSensorCheck UAC PASS 'Credential prompts and the secure desktop are configured. Test elevation locally.'
        }
    } catch {New-StudioSensorCheck UAC REVIEW 'Could not verify the Windows elevation policy.'}

    try {
        # The local client already loads Field. The SSH endpoint loads the same
        # plan and read-only registry handle checks only for a full diagnostic.
        if (!(Get-Command Get-FieldNotificationPlan -CommandType Function -ErrorAction SilentlyContinue)) {
            . "$PSScriptRoot\..\Field\Notifications.ps1"
        }
        $sid=Get-StudioPlayerSid
        if ($sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+\z') {throw 'Missing local player.'}
        $plan=@(Get-FieldNotificationPlan)
        if (!$plan.Count) {throw 'No notification settings.'}
        $matching=0
        foreach ($item in $plan) {
            if ((Read-FieldNoticeValue $sid $item) -ceq [string]$item.Value) {$matching++}
        }
        if ($matching -eq $plan.Count) {
            New-StudioSensorCheck 'User notifications' PASS 'All player notification settings match. Restart after policy changes.'
        } else {
            New-StudioSensorCheck 'User notifications' REVIEW "$matching of $($plan.Count) settings match. Check Windows notifications in client management."
        }
    } catch {New-StudioSensorCheck 'User notifications' REVIEW 'Could not verify notification settings. Check the signed-in User profile.'}
}

function Get-StudioLogCount([ValidateSet('System','OpenSSH/Admin')][string]$Log) {
    # Never render an event message or return its properties.
    $levels=if ($Log -eq 'System') {'Level=1'} else {'Level=1 or Level=2'}
    $path="*[System[($levels) and TimeCreated[timediff(@SystemTime) <= 86400000]]]"
    $query=[Diagnostics.Eventing.Reader.EventLogQuery]::new($Log,'LogName',$path)
    $query.ReverseDirection=$true
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $reader=[Diagnostics.Eventing.Reader.EventLogReader]::new($query)
    try {
        $count=0
        while ($count -lt 50) {
            $wait=650-$clock.ElapsedMilliseconds
            if ($wait -le 0) {throw 'Event log timeout.'}
            $record=$reader.ReadEvent([timespan]::FromMilliseconds($wait))
            if (!$record) {break}
            $record.Dispose()
            $count++
        }
        if ($clock.ElapsedMilliseconds -ge 650) {throw 'Event log timeout.'}
        $count
    } finally {$reader.Dispose()}
}

# Only diagnostics need this evidence. Treat unreadable records as unverified, never
# elevate the player or send log text, addresses or process IDs to the dashboard.
function Get-StudioSshListener4 {
    $svc=Get-CimInstance Win32_Service -Filter "Name='sshd'" -Property State,ProcessId -OperationTimeoutSec 2 -ErrorAction Stop
    $sockets=@(Get-CimInstance -Namespace root\StandardCimv2 -ClassName MSFT_NetTCPConnection -Filter 'LocalPort=22 AND State=2' `
        -Property LocalAddress,OwningProcess -OperationTimeoutSec 2 -ErrorAction Stop)
    if ($svc.State -ne 'Running' -or $svc.ProcessId -le 0 -or $sockets.Count -ne 1 -or
        $sockets[0].OwningProcess -ne $svc.ProcessId) {return}
    $ip=[string]$sockets[0].LocalAddress
    if ($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)[0-9.]+\z' -or
        $ip -match '\.(0|255)\z' -or ([ipaddress]$ip).ToString() -cne $ip) {return}

    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try {
        $admin=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } finally {$identity.Dispose()}
    if ($admin) {
        $file='C:\Program Files\Station Maintenance\ManagementState.json'
        if (!(Test-StudioSensorPath $file) -or [IO.FileInfo]::new($file).Length -gt 16384) {return}
        $state=[IO.File]::ReadAllText($file) | ConvertFrom-Json -ErrorAction Stop
        if ($state.Host -cne [Environment]::MachineName -or $state.Address -cne $ip) {return}
    } else {
        # The local User cannot read private enrollment files. Require a single
        # active physical Ethernet address matching both sshd and its history.
        $links=@(Get-StudioLocalNic)
        if ($links.Count -ne 1 -or $links[0].Address -cne $ip) {return}
    }
    return $ip
}

function Get-StudioSshEventKind4($Record,[string]$Address) {
    $data=$Record.Properties
    if ($Record.ProviderName -cne 'OpenSSH' -or $Record.ProcessId -le 0 -or
        $data.Count -lt 2 -or $data[0].Value -cne 'sshd') {throw 'Unclassified SSH event.'}
    $text=$data[1].Value
    if ($Record.Id -eq 2 -and $Record.Level -eq 2 -and $text -ceq "error: Bind to port 22 on $Address failed: Unknown error.") {return 'Bind'}
    if ($Record.Id -eq 1 -and $Record.Level -eq 1 -and $text -ceq 'fatal: Cannot bind any address.') {return 'Fatal'}
    if ($Record.Id -eq 4 -and $text -ceq "Server listening on $Address port 22.") {return 'Listen'}
    throw 'Unclassified SSH event.'
}

function Read-StudioSshEvents4([string]$Log,[string]$Address) {
    $listening="Server listening on $Address port 22."
    $recent='TimeCreated[timediff(@SystemTime) <= 86400000]'
    $path=switch ($Log) {
        System {"*[System[Provider[@Name='Microsoft-Windows-Kernel-General'] and EventID=12 and $recent]]"}
        'OpenSSH/Operational' {"*[System[Provider[@Name='OpenSSH'] and EventID=4 and $recent] and EventData[Data='$listening']]"}
        'OpenSSH/Admin' {"*[System[(Level=1 or Level=2) and $recent]]"}
        default {throw 'Unexpected SSH evidence source.'}
    }
    $query=[Diagnostics.Eventing.Reader.EventLogQuery]::new($Log,'LogName',$path)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $reader=[Diagnostics.Eventing.Reader.EventLogReader]::new($query)
    try {
        for ($i=0;$i -lt 50;$i++) {
            $wait=650-$clock.ElapsedMilliseconds
            if ($wait -le 0) {throw 'Event log timeout.'}
            $record=$reader.ReadEvent([timespan]::FromMilliseconds($wait))
            try {
                if ($clock.ElapsedMilliseconds -ge 650) {throw 'Event log timeout.'}
                if (!$record) {return}
                $kind=if ($Log -eq 'System') {'Boot'} else {Get-StudioSshEventKind4 $record $Address}
                [pscustomobject]@{Kind=$kind;At=$record.TimeCreated.ToUniversalTime();Source=$record.ProcessId}
            } finally {if ($record) {$record.Dispose()}}
        }
        throw 'Too many events to prove SSH recovery.'
    } finally {$reader.Dispose()}
}

function Test-StudioSshRecovery4([int]$Count) {
    if ($Count -lt 2 -or $Count -ge 50 -or $Count % 2) {return $false}
    try {
        $address=Get-StudioSshListener4
        if (!$address) {return $false}
        $errors=@(Read-StudioSshEvents4 'OpenSSH/Admin' $address)
        if ($errors.Count -ne $Count) {return $false}
        $boots=@(Read-StudioSshEvents4 System $address)
        $listeners=@(Read-StudioSshEvents4 'OpenSSH/Operational' $address)
        $previous=$null
        for ($i=0;$i -lt $Count;$i+=2) {
            $bind=$errors[$i];$fatal=$errors[$i+1]
            if ($bind.Kind -cne 'Bind' -or $fatal.Kind -cne 'Fatal' -or $bind.Source -ne $fatal.Source -or
                $fatal.At -lt $bind.At -or $fatal.At -gt $bind.At.AddSeconds(2)) {return $false}
            # One failed attempt per boot. A later reboot cannot prove that
            # this attempt recovered inside the station's two-minute retry window.
            $boot=$boots | Where-Object At -le $bind.At | Select-Object -Last 1
            if (!$boot -or $boot.At -eq $previous) {return $false}
            $previous=$boot.At
            $end=$boot.At.AddSeconds(120)
            $next=$boots | Where-Object At -gt $boot.At | Select-Object -First 1
            if ($next -and $next.At -lt $end) {$end=$next.At}
            $starts=@($listeners | Where-Object {$_.At -ge $boot.At -and $_.At -lt $end})
            if ($starts.Count -ne 1 -or $starts[0].At -le $fatal.At -or $starts[0].At -gt [datetime]::UtcNow) {return $false}
        }
        return $true
    } catch {return $false}
}

function Read-StudioRecoveryInfo {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Requires elevation.'
    }
    $p=[Diagnostics.Process]::new()
    try {
        $p.StartInfo.FileName=[IO.Path]::Combine([Environment]::SystemDirectory,'reagentc.exe')
        $p.StartInfo.Arguments='/info'
        $p.StartInfo.UseShellExecute=$false
        $p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true
        $p.StartInfo.RedirectStandardError=$true
        $null=$p.Start()
        $text=$p.StandardOutput.ReadToEndAsync()
        $null=$p.StandardError.ReadToEndAsync()
        if (!$p.WaitForExit(2000)) {$p.Kill();throw 'Recovery query timeout.'}
        if ($p.ExitCode -ne 0 -or !$text.Wait(100)) {throw 'Recovery query failed.'}
        # Match the configured recovery location independently of UI language.
        $text.Result -match '(?im)\\harddisk\d+\\partition\d+\\Recovery\\WindowsRE\s*$'
    } finally {$p.Dispose()}
}

function Get-StudioChromeVersion {
    foreach ($base in 'C:\Program Files','C:\Program Files (x86)') {
        $exe="$base\Google\Chrome\Application\chrome.exe"
        if (!(Test-StudioSensorPath $exe)) {continue}
        $version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion
        if ($version -match '^\d{1,6}(\.\d{1,6}){3}\z') {return $version}
    }
}

function Get-StudioOperationsChecks {
    $ErrorActionPreference='Stop'
    try {
        $links=@(Get-CimInstance -Namespace 'root\StandardCimv2' -ClassName MSFT_NetAdapter -OperationTimeoutSec 2 `
            -Filter 'HardwareInterface = TRUE AND InterfaceType = 6 AND InterfaceOperationalStatus = 1' -Property ReceiveLinkSpeed,TransmitLinkSpeed)
        if (!$links.Count) {New-StudioSensorCheck 'Ethernet link' FAIL 'No active physical Ethernet adapter detected.'}
        else {
            $rates=@(foreach ($link in $links) {
                $rate=[math]::Min([double]$link.ReceiveLinkSpeed,[double]$link.TransmitLinkSpeed)
                if ($rate -le 0 -or $rate -gt 1e13) {throw 'Unknown link speed.'}
                [math]::Round($rate/1e6,1)
            })
            $status=if ($rates.Count -eq 1 -and $rates[0] -ge 1000) {'PASS'} else {'REVIEW'}
            New-StudioSensorCheck 'Ethernet link' $status "Active wired links in Mbps (lower of RX and TX) $($rates -join ', ')."
        }
    } catch {New-StudioSensorCheck 'Ethernet link' REVIEW 'Inspect Ethernet link speed locally.'}
    try {
        $required='sshd','Schedule','MpsSvc','TermService'
        $services=@(Get-CimInstance -ClassName Win32_Service -Property Name,State -OperationTimeoutSec 2 `
            -Filter "Name='sshd' OR Name='Schedule' OR Name='MpsSvc' OR Name='TermService'")
        $running=@($services | Where-Object State -eq Running | ForEach-Object Name)
        $issues=@($required | Where-Object {$_ -notin $running})
        if (!$issues.Count) {New-StudioSensorCheck 'Station services' PASS 'SSH, Task Scheduler, Firewall and Remote Desktop are running.'}
        else {New-StudioSensorCheck 'Station services' REVIEW "Stopped or missing services include $($issues -join ', ')."}
    } catch {New-StudioSensorCheck 'Station services' REVIEW 'Service status unavailable.'}
    try {
        $wu=Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
        $cbs=Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        if ($wu -or $cbs) {New-StudioSensorCheck 'Restart pending' REVIEW 'Windows Update or component servicing requests a restart. Schedule when idle.'}
        else {New-StudioSensorCheck 'Restart pending' PASS 'No Windows Update or servicing restart marker.'}
    } catch {New-StudioSensorCheck 'Restart pending' REVIEW 'Could not inspect Windows restart markers.'}
    foreach ($log in 'System','OpenSSH/Admin') {
        $label=if ($log -eq 'System') {'Windows critical events'} else {'SSH errors and critical events'}
        try {
            $n=Get-StudioLogCount $log
            if ($n -isnot [int]) {throw 'No event count.'}
            $status=if ($n) {'REVIEW'} else {'PASS'}
            $summary=if ($n -ge 50) {'50+'} else {[string]$n}
            if ($log -eq 'OpenSSH/Admin' -and (Test-StudioSshRecovery4 $n)) {
                New-StudioSensorCheck $label PASS "$summary in $log over the last 24 hours. SSH recovered after each startup bind failure. Listener verified."
                continue
            }
            New-StudioSensorCheck $label $status "$summary in $log over the last 24 hours. Details stay on the PC."
        } catch {New-StudioSensorCheck $label REVIEW "Check $log locally in Event Viewer."}
    }
    try {
        if (Read-StudioRecoveryInfo) {New-StudioSensorCheck 'Windows RE' PASS 'Windows reports a recovery location.'}
        else {New-StudioSensorCheck 'Windows RE' REVIEW 'Standard Windows RE recovery location absent. Check locally.'}
    } catch {New-StudioSensorCheck 'Windows RE' REVIEW 'Verify Windows RE from administrator tools.'}
    try {
        $version=Get-StudioChromeVersion
        if (!$version) {throw 'Chrome unavailable.'}
        New-StudioSensorCheck 'Google Chrome' PASS "Machine installation $version. Verify Home and startup as User in client management."
    } catch {New-StudioSensorCheck 'Google Chrome' REVIEW 'Check the machine-wide Chrome installation.'}
}

function Get-StudioHardwareChecks {
    # The Field check also verifies setup at the physical console. This subset
    # can be queried over SSH without pretending to have inspected the desktop.
    try {
        $cpu=Get-CimInstance -ClassName Win32_Processor -Property Name -OperationTimeoutSec 3
        $sys=Get-CimInstance -ClassName Win32_ComputerSystem -Property TotalPhysicalMemory -OperationTimeoutSec 3
        if (!$cpu.Name -or !$sys.TotalPhysicalMemory) {throw 'Missing hardware.'}
        $name=([string]($cpu.Name -join ', ') -replace '[\x00-\x1f]','').Trim()
        if ($name.Length -gt 160) {throw 'Missing hardware.'}
        New-StudioSensorCheck 'Processor and RAM' PASS "$name. $([math]::Round($sys.TotalPhysicalMemory/1GB,1)) GiB RAM."
    } catch {New-StudioSensorCheck 'Processor and RAM' REVIEW 'Hardware inventory unavailable.'}
    try {
        $bad=@(Get-CimInstance -ClassName Win32_PnPEntity -Filter 'Present = TRUE AND ConfigManagerErrorCode <> 0' -Property Name,ConfigManagerErrorCode -OperationTimeoutSec 4)
        if (!$bad.Count) {New-StudioSensorCheck 'Device faults' PASS 'No present device reported a problem.'}
        else {
            $detail=@($bad | Select-Object -First 3 | ForEach-Object {
                $name=([string]$_.Name -replace '[\x00-\x1f]','').Trim()
                if (!$name -or $name.Length -gt 52) {$name='Device'}
                "$name (code $([int]$_.ConfigManagerErrorCode))"
            })
            New-StudioSensorCheck 'Device faults' REVIEW "$($bad.Count) device errors. $($detail -join ', ')"
        }
    } catch {New-StudioSensorCheck 'Device faults' REVIEW 'Review Device Manager on the station.'}
    try {
        $v=Get-Volume -DriveLetter C -ErrorAction Stop
        if (!$v.Size -or $null -eq $v.SizeRemaining) {throw 'Missing volume.'}
        $state=if ($v.HealthStatus -ne 'Healthy') {'FAIL'} elseif ($v.SizeRemaining -lt $v.Size/10) {'REVIEW'} else {'PASS'}
        New-StudioSensorCheck 'Windows volume' $state "C drive $($v.HealthStatus). $([math]::Round($v.SizeRemaining/1GB,1)) of $([math]::Round($v.Size/1GB,1)) GiB free."
    } catch {New-StudioSensorCheck 'Windows volume' REVIEW 'Drive health unavailable.'}
    try {
        $os=Get-CimInstance -ClassName Win32_OperatingSystem -Property BuildNumber,Version -OperationTimeoutSec 3
        if (!$os.BuildNumber) {throw 'No Windows version.'}
        $state=if ([int]$os.BuildNumber -ge 22000) {'PASS'} else {'REVIEW'}
        New-StudioSensorCheck 'Windows build' $state "Windows $($os.Version), build $($os.BuildNumber)."
    } catch {New-StudioSensorCheck 'Windows build' REVIEW 'Windows build unavailable.'}
}

function Get-StudioSensors {
    param([switch]$Diagnostics)
    $ErrorActionPreference='Stop'
    $WarningPreference='SilentlyContinue'
    $ProgressPreference='SilentlyContinue'
    $r=[ordered]@{
        CpuTempC=$null;CpuTempSource=$null;Fps=$null;FrameMs=$null;FrameP99Ms=$null;FrameGame=$null;FrameSamples=0
        Gpu=$null;TempC=$null;GpuSource=$null;TempSource=$null
        GpuName='Unknown';Driver='Unknown';RefreshHz=$null;SteamState='Unknown';RiotState='Unknown';EpicState='Unknown'
        Cs2State='Unknown';FortniteState='Unknown';ValorantState='Unknown';VanguardState='Unknown'
        ImageVersion='Unknown';Tpm='Unknown';SecureBoot='Unknown';ClientBuild=Get-StationDeskBuild4 Client
    }
    $apps=@{}
    $steamSeat=$null
    try {$r.FrameCapture=Get-FrameState4}catch{$r.FrameCapture='Check provider'}
    $r.BootId='';$r.RestartState='Unknown'
    try {
        $started=(Get-CimInstance Win32_OperatingSystem -Property LastBootUpTime -OperationTimeoutSec 3 -ErrorAction Stop).LastBootUpTime
        $r.BootId=[string]([DateTimeOffset]$started).ToUnixTimeSeconds()
        if ($r.FrameCapture -like 'Capturing*' -or $r.FrameCapture -in 'Starting','Automatic / active','Automatic / starting'){
            $journal=Get-StationData4 Sensors
            if ($r.FrameCapture -like 'Automatic*'){$journal+='\Automatic'}
            $row=Get-FrameRecord4 $journal
            if ($row -and [long]$row.At -lt [long]$r.BootId){$r.FrameCapture='Interrupted'}
        }
    } catch {}
    try {
        $r.RestartState=if ((Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' -ErrorAction Stop) -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending' -ErrorAction Stop)){'Pending'}else{'No marker'}
    } catch {}
    $r.Assignment='Unknown';$r.MapVersion='';$r.MapHash='';$r.Flexible=$false
    try {
        $apps=Get-StudioAppMap;$steamSeat=Get-StudioSteamSeat $apps;$r.SteamState=$steamSeat.Signal
        $r.Assignment=$steamSeat.Assignment;$r.MapVersion=$steamSeat.Version;$r.MapHash=$steamSeat.Hash
        if ($steamSeat.PSObject.Properties['Flexible']) {$r.Flexible=$steamSeat.Flexible -is [bool] -and $steamSeat.Flexible}
    } catch {}
    $processes=[ordered]@{Steam='steam';Riot='RiotClientServices';Epic='EpicGamesLauncher'
        CS2='cs2';Fortnite='FortniteClient-Win64-Shipping';VALORANT='VALORANT-Win64-Shipping'}
    $instances=@{}
    $files=@{}
    foreach ($title in $processes.Keys) {
        $process=$processes[$title]
        $running=$apps.ContainsKey($process)
        $stateKey=switch ($title) {'CS2' {'Cs2State'} 'VALORANT' {'ValorantState'} default {$title+'State'}}
        if ($running -and $title -in 'CS2','Fortnite','VALORANT') {
            foreach ($number in $apps[$process]) {
                if ($number -gt 0) {$instances[[string]$number]=@{Name=$title;Process=$process}}
            }
        }
        if ($running -and $title -ne 'Steam') {$r[$stateKey]='Running'}
        if (!$Diagnostics -and ($running -or $title -eq 'Steam')) {continue}
        try {
            $files[$title]=Test-StudioGameFiles $title
            if (!$running -and $title -ne 'Steam') {
                $r[$stateKey]=if ($files[$title]) {'Files present'} else {'Not detected'}
            }
        } catch {}
    }
    if ($instances.Count) {
        try {
            $framePath='C:\ProgramData\StationDesk\Sensors\PresentMon.csv'
            if ($r.FrameCapture -eq 'Automatic / active') {$framePath="$(Get-StationData4 Sensors)\Automatic\Current.csv"}
            elseif ($r.FrameCapture -like 'Capturing*'){$framePath="$(Get-StationData4 Sensors)\PresentMon.csv"}
            $csv=Read-StudioSensorCsv $framePath
            $frames=Get-StudioFrames $csv $instances ([Diagnostics.Stopwatch]::GetTimestamp()) ([Diagnostics.Stopwatch]::Frequency)
            if (!$frames -and $r.FrameCapture -eq 'Automatic / active'){
                $previous=Read-StudioSensorCsv "$(Get-StationData4 Sensors)\Automatic\Previous.csv"
                $frames=Get-StudioFrames $previous $instances ([Diagnostics.Stopwatch]::GetTimestamp()) ([Diagnostics.Stopwatch]::Frequency)
            }
            if ($frames) {foreach ($key in 'FrameGame','FrameSamples','Fps','FrameMs','FrameP99Ms') {$r[$key]=$frames.$key}}
        } catch {}
    }
    $gpu=$null
    try {
        $gpu=Get-StudioVideo
        if ($gpu) {$r.GpuName=$gpu.Name;$r.Driver=$gpu.Driver;$r.RefreshHz=$gpu.Refresh}
    } catch {}
    if ($gpu) {
        try {
            $sample=Get-StudioGpuTelemetry $gpu.RenderCard $gpu.Cards
            if ($sample) {
                foreach($key in 'Gpu','TempC','GpuSource','TempSource') {$r[$key]=$sample.$key}
            }
        } catch {}
    }
    try {Read-StudioThermals $r $apps ($null -ne $gpu -and $gpu.Cards.Count -eq 1)} catch {}
    try {$r.ImageVersion=Get-StudioImageMarker} catch {}
    try {$r.VanguardState=Get-StudioVanguard $r.ValorantState} catch {}
    try {$r.Tpm=Get-StudioTpmState} catch {}
    try {
        $enabled=Confirm-SecureBootUEFI -ErrorAction Stop
        if ($enabled -is [bool]) {$r.SecureBoot=if ($enabled) {'Enabled'} else {'Disabled'}}
    } catch {}
    if ($Diagnostics) {
        $r.Diagnostics=@(
            Get-StudioHardwareChecks
            Get-StudioPolicyChecks
            Get-StudioOperationsChecks
            if ($steamSeat) {$steamSeat.Check}
            else {New-StudioSensorCheck 'Steam seat' REVIEW 'Could not check the active Steam account.'}
            if (!$gpu) {New-StudioSensorCheck 'Graphics and refresh' REVIEW 'Display data unavailable. Check locally.'}
            else {
                $state=if ($gpu.Ok) {'PASS'} else {'REVIEW'}
                New-StudioSensorCheck 'Graphics and refresh' $state $gpu.Detail
            }
            foreach ($key in 'Tpm','SecureBoot','VanguardState','ImageVersion') {
                if ($key -eq 'VanguardState') {New-VanguardCheck4 $r.VanguardState;continue}
                $name=@{Tpm='TPM';SecureBoot='Secure Boot';ImageVersion='Image version'}[$key]
                $state=if ($r[$key] -eq 'Unknown') {'REVIEW'}
                    elseif ($key -eq 'ImageVersion' -or $r[$key] -in 'Enabled','2.0 ready') {'PASS'} else {'FAIL'}
                $detail=[string]$r[$key]
                if ($key -eq 'ImageVersion' -and $state -eq 'REVIEW') {$detail+='. No readable image marker.'}
                New-StudioSensorCheck $name $state $detail
            }
            foreach ($name in $processes.Keys) {
                if (!$files.ContainsKey($name)) {New-StudioSensorCheck "$name files" REVIEW 'Could not verify the default installation.'}
                elseif (!$files[$name]) {New-StudioSensorCheck "$name files" REVIEW 'Missing or incomplete in the default folder.'}
                else {New-StudioSensorCheck "$name files" PASS 'Installation markers found. Verify in the launcher.'}
            }
        )
    }
    [pscustomobject]$r
}
