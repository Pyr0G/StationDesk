#Requires -Version 5.1
# Read-only local checks. Never start a launcher or inspect an account profile.
function Test-FieldDiagnosticFiles([string]$Root,[string]$Exe,[string]$Paks) {
    # Use only the default local directories and do not follow junctions.
    foreach ($path in @("$Root\$Exe",$(if ($Paks) {"$Root\$Paks"}))) {
        if (!$path) {continue}
        $part='C:\'
        foreach ($name in $path.Substring(3).Split('\')) {
            $part=[IO.Path]::Combine($part,$name)
            if (![IO.File]::Exists($part) -and ![IO.Directory]::Exists($part)) {return $false}
            if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) {return $false}
        }
    }
    if ([IO.FileInfo]::new("$Root\$Exe").Length -le 0) {return $false}
    if (!$Paks) {return $true}
    foreach ($file in [IO.Directory]::EnumerateFiles("$Root\$Paks")) {
        if ([IO.Path]::GetExtension($file) -notin '.vpk','.pak','.ucas') {continue}
        $info=[IO.FileInfo]::new($file)
        if (!($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $info.Length -gt 0) {return $true}
    }
    return $false
}

function Get-FieldDiagnostics {
    param([Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$Seat)
    $ErrorActionPreference='Stop'
    Assert-FieldConsole -Seat $Seat
    if ($env:SESSIONNAME -like 'RDP-*') {throw 'Use the physical station console to check its display.'}
    $steam='C:\Program Files (x86)\Steam'
    $epic='Epic Games\Launcher\Portal\Binaries'
    $checks=[ordered]@{
        'Processor and RAM'={
            $cpu=Get-CimInstance Win32_Processor -Property Name
            $ram=(Get-CimInstance Win32_ComputerSystem -Property TotalPhysicalMemory).TotalPhysicalMemory
            if (!$cpu.Name -or !$ram) {throw 'Hardware inventory unavailable.'}
            'PASS'; "$($cpu.Name -join ', '), $([math]::Round($ram/1GB,1)) GiB RAM"
        }
        'Graphics and refresh'={
            $cards=@(Get-CimInstance Win32_VideoController | Where-Object {$_.CurrentHorizontalResolution -and $_.CurrentVerticalResolution})
            if (!$cards.Count) {return 'REVIEW','No active GPU reported. Check Advanced display.'}
            $result='PASS'
            $detail=foreach ($card in $cards) {
                $hz=$card.CurrentRefreshRate
                if (!$card.DriverVersion -or $card.Name -match 'Basic Display|Basic Render' -or $card.ConfigManagerErrorCode) {$result='REVIEW'}
                if (!$hz -or $hz -le 1) {$rate='unknown refresh';$result='REVIEW'}
                else {$rate="$hz Hz";if ($hz -le 60) {$result='REVIEW'}}
                "$($card.Name), driver $($card.DriverVersion), $($card.CurrentHorizontalResolution)x$($card.CurrentVerticalResolution) at $rate"
            }
            if ($result -eq 'REVIEW') {$detail=@($detail)+'Check drivers and the intended event refresh rate in Advanced display.'}
            $result; $detail -join '. '
        }
        'Device faults'={
            $bad=@(Get-CimInstance Win32_PnPEntity -Filter 'Present = TRUE AND ConfigManagerErrorCode <> 0' -Property Name,ConfigManagerErrorCode)
            if (!$bad.Count) {return 'PASS','No present device reported a problem code.'}
            $sample=$bad | Select-Object -First 4 | ForEach-Object {"$($_.Name) (code $($_.ConfigManagerErrorCode))"}
            'REVIEW'; "$($bad.Count) in Device Manager. $($sample -join ', ')"
        }
        'Ethernet'={
            $nics=@(Get-FieldAdapters)
            if (!$nics.Count) {return 'FAIL','No eligible wired IPv4 address. Check the cable, driver and DHCP.'}
            if ($nics.Count -gt 1) {return 'REVIEW',"Multiple wired links. Check the reserved address among $($nics.Address -join ', ')."}
            $nic=$nics[0]
            $link=Get-NetAdapter -Physical | Where-Object {$_.Name -eq $nic.Alias -and $_.MacAddress -eq $nic.Mac -and $_.Status -eq 'Up'}
            if (!$link) {return 'REVIEW','Ethernet changed. Repeat the check.'}
            'PASS'; "$($nic.Label)   $($link.LinkSpeed)"
        }
        'Windows volume'={
            $v=Get-Volume -DriveLetter C
            if (!$v.Size -or $null -eq $v.SizeRemaining) {throw 'Volume unavailable.'}
            $space="$([math]::Round($v.SizeRemaining/1GB,1)) GiB free of $([math]::Round($v.Size/1GB,1)) GiB"
            if ($v.HealthStatus -ne 'Healthy') {return 'FAIL',"C drive health $($v.HealthStatus). $space"}
            if ($v.SizeRemaining -lt $v.Size/10) {return 'REVIEW',"$space. Less than 10% remains for updates."}
            'PASS'; $space
        }
        'Secure Boot'={
            $enabled=Confirm-SecureBootUEFI
            if ($enabled -isnot [bool]) {throw 'Firmware status unavailable.'}
            if (!$enabled) {return 'FAIL','Secure Boot is disabled. Check UEFI settings.'}
            'PASS'; 'UEFI Secure Boot enabled.'
        }
        'TPM'={
            $tpm=Get-Tpm
            if ($null -eq $tpm) {throw 'TPM unavailable.'}
            if (!$tpm.TpmPresent -or !$tpm.TpmReady) {return 'FAIL','TPM missing or unready. Review Windows Security.'}
            $spec=(Get-CimInstance -Namespace root\CIMV2\Security\MicrosoftTpm -ClassName Win32_Tpm -Property SpecVersion).SpecVersion
            if (!$spec) {throw 'No TPM version.'}
            if ($spec -notmatch '^2\.0(?:,|$)') {return 'FAIL',"Expected TPM 2.0. Reported version $spec"}
            'PASS'; 'TPM 2.0 ready.'
        }
        'Steam'={Test-FieldDiagnosticFiles $steam 'steam.exe'}
        'Riot Client'={Test-FieldDiagnosticFiles 'C:\Riot Games\Riot Client' 'RiotClientServices.exe'}
        'Epic Games Launcher'={
            if (Test-FieldDiagnosticFiles 'C:\Users\User\AppData\Local\Epic Games\Launcher' 'EpicGamesLauncher.exe') {return $true}
            foreach ($base in 'C:\Program Files (x86)','C:\Program Files') {
                foreach ($arch in 'Win64','Win32') {
                    if (Test-FieldDiagnosticFiles "$base\$epic\$arch" 'EpicGamesLauncher.exe') {return $true}
                }
            }
            $false
        }
        'CS2 files'={Test-FieldDiagnosticFiles "$steam\steamapps\common\Counter-Strike Global Offensive\game" 'bin\win64\cs2.exe' 'csgo'}
        'VALORANT files'={Test-FieldDiagnosticFiles 'C:\Riot Games\VALORANT\live\ShooterGame' 'Binaries\Win64\VALORANT-Win64-Shipping.exe' 'Content\Paks'}
        'Fortnite files'={Test-FieldDiagnosticFiles 'C:\Program Files\Epic Games\Fortnite\FortniteGame' 'Binaries\Win64\FortniteClient-Win64-Shipping.exe' 'Content\Paks'}
        'Vanguard'={
            $driver=Get-CimInstance Win32_SystemDriver -Filter "Name='vgk'" -Property State
            $service=Get-CimInstance Win32_Service -Filter "Name='vgc'" -Property State
            if (!$driver -or !$service) {return 'REVIEW','Vanguard installation incomplete. Check Riot Client and restart as requested.'}
            $info="vgk $($driver.State), vgc $($service.State)"
            if ($driver.State -ne 'Running' -or $service.State -ne 'Running') {return 'REVIEW',"$info. Test VALORANT after restarting."}
            'PASS'; $info
        }
    }
    foreach ($name in $checks.Keys) {
        try {
            $value=@(& $checks[$name])
            if ($value.Count -eq 1 -and $value[0] -is [bool]) {
                if (!$value[0]) {$value='REVIEW','Missing or incomplete in the default folder. Check the installation.'}
                elseif ($name -like '* files') {$value='PASS','Executable and content detected. Verify in the launcher and test play.'}
                else {$value='PASS','Launcher executable detected.'}
            }
            if ($value.Count -ne 2 -or $value[0] -notin 'PASS','REVIEW','FAIL' -or !$value[1]) {throw 'Unexpected diagnostic result.'}
        } catch {
            # Avoid leaking arbitrary provider errors or stopping subsequent independent checks.
            $value='REVIEW',"Could not read $name. Check locally."
        }
        [pscustomobject]@{Check=$name;Status=$value[0];Detail=$value[1]}
    }
}
