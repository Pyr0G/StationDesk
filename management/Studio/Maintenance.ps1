#Requires -Version 5.1
# Dot sourcing defines functions only. WUA runs on the PC in the authorized
# station worker or authenticated endpoint, never on the management server.
. "$PSScriptRoot\ServiceState.ps1"
function Test-MaintenanceToken4([string]$Token) {
    return $Token -cmatch '^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\.[1-9][0-9]{0,8}\z'
}
function Format-MaintenanceText4([string]$Text,[int]$Limit) {
    $s=($Text -replace '[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069\ud800-\udfff]',' ').Trim()
    if ($s.Length -gt $Limit) {return $s.Substring(0,$Limit-3)+'...'}
    return $s
}
function New-MaintenanceRow4([string]$Name,[string]$Status,[string]$Detail) {
    [pscustomobject]@{Name=Format-MaintenanceText4 $Name 100;Status=$Status;Detail=Format-MaintenanceText4 $Detail 650}
}
function Limit-MaintenanceRows4($Rows,[switch]$Inventory) {
    # Allow large inventories without raising the limit for ordinary responses.
    $maxRows=if ($Inventory){511}else{63}
    $maxSize=if ($Inventory){950000}else{54000}
    $size=0
    for ($i=0;$i -lt $Rows.Count;$i++) {
        $json=ConvertTo-Json -InputObject $Rows[$i] -Compress
        $size+=$json.Length+1+5*[regex]::Matches($json,'[^\x20-\x7e]').Count
        if ($i -ge $maxRows -or $size -gt $maxSize) {
            New-MaintenanceRow4 'More results' REVIEW "$($Rows.Count-$i) additional rows. Review the full list locally in Windows Update or Device Manager."
            break
        }
        $Rows[$i]
    }
}
function Get-MaintenanceDevices4($Present,$Signed) {
    $byId=@{}
    foreach ($d in $Signed) {if ($d.DeviceID) {$byId[$d.DeviceID]=$d}}
    foreach ($d in $Present) {
        $fault=([int]$d.ConfigManagerErrorCode -ne 0)
        if (!$fault -and $d.PNPClass -notin 'Display','System','Net','Media','AudioEndpoint','HDC','SCSIAdapter','DiskDrive','Extension','Firmware') {continue}
        $driver=$byId[$d.DeviceID]
        $ids=@($d.HardwareID | Where-Object {$_})
        $name=if($d.Name){$d.Name}else{'Unknown device'}
        $deviceClass=if($d.PNPClass){$d.PNPClass}else{'Unknown'}
        $ver=if($driver.DriverVersion){$driver.DriverVersion}else{'unknown'}
        $rank=switch($deviceClass){Display{1} Net{2} SCSIAdapter{3} HDC{3} DiskDrive{4} Media{5} System{6} default{7}}
        $sign=if(!$driver){'no driver record'}elseif($driver.IsSigned){'signed'}else{'signature unconfirmed'}
        $state=if($fault){"Error $($d.ConfigManagerErrorCode)"}elseif(!$driver -or !$driver.IsSigned){'Review'}else{'Installed'}
        $id=if($ids.Count){$ids[0]}else{'hardware ID unavailable'}
        # A manufacturer INF can list a Windows PCI compatible ID without the board suffix.
        # Keep that separate from the hardware IDs used by Windows Update and automatic installs.
        $recovery=''
        if ($id -match '^(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4})&' -and $d.PSObject.Properties['CompatibleID']){
            $candidate=$Matches[1].ToUpperInvariant()
            if ($d.CompatibleID -contains $candidate){$recovery=$candidate}
        } elseif ($id -match '^ACPI\\VEN_([A-Z0-9]{3,4})&DEV_([A-F0-9]{4})\z'){
            $candidate=('ACPI\'+$Matches[1]+$Matches[2]).ToUpperInvariant()
            if ($ids -contains $candidate){$recovery=$candidate}
        }
        $alternate=if ($recovery -and $state -ceq 'Error 28' -and !$driver.DriverProviderName){"   /   Recovery ID $recovery"}else{''}
        [pscustomobject]@{
            Class=$deviceClass;Name=$name;IDs=$ids;RecoveryID=$recovery;Version=$ver;Provider=$driver.DriverProviderName;InfName=$driver.InfName
            Fault=$fault;Rank=$(if($fault){0}else{$rank});State=$state
            Description="$name   /   $($driver.DriverProviderName) $ver   /   $sign   /   $id$alternate"
        }
    }
}
function Read-MaintenanceDevices4 {
    $present=Get-CimInstance -ClassName Win32_PnPEntity -Filter 'Present=True' -Property DeviceID,HardwareID,CompatibleID,Name,PNPClass,ConfigManagerErrorCode -OperationTimeoutSec 15 -ErrorAction Stop
    if (!$present){throw 'Device inventory unavailable. Inspect Device Manager on the station.'}
    $drivers=Get-CimInstance -ClassName Win32_PnPSignedDriver -Property DeviceID,DriverProviderName,DriverVersion,IsSigned,InfName -OperationTimeoutSec 15 -ErrorAction Stop
    Get-MaintenanceDevices4 $present $drivers
}
function Get-MaintenanceVendors4($Devices) {
    $ids=@($Devices | ForEach-Object {$_.IDs})
    $display=@($Devices | Where-Object Class -eq Display | ForEach-Object {$_.IDs})
    if ($display -match '^PCI\\VEN_10DE&') {'NVIDIA App'}
    if ($display -match '^PCI\\VEN_1002&') {'AMD Software Adrenalin'}
    if ($ids -match '^PCI\\VEN_1022&') {'AMD chipset'}
    if ($ids -match '^PCI\\VEN_8086&') {'Intel Driver & Support Assistant'}
}
function Get-MaintenancePolicy4 {
    $root='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $mode='HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update'
    $items=@{}
    foreach($path in $root,"$root\AU",$mode){
        if(Test-Path -LiteralPath $path){$items[$path]=Get-ItemProperty -LiteralPath $path -ErrorAction Stop}
    }
    $gpo=$items[$root].ExcludeWUDriversInQualityUpdate
    $mdm=$items[$mode].ExcludeWUDriversInQualityUpdate
    $state=if($null -ne $gpo -and $null -ne $mdm -and $gpo -ne $mdm){'Conflict'}else{'Observed'}
    $g=if($null -eq $gpo){'unset'}else{[string]$gpo}
    $m=if($null -eq $mdm){'unset'}else{[string]$mdm}
    $source=if($items["$root\AU"].UseWUServer -eq 1){'Managed server policy present'}else{'Windows configured source'}
    New-MaintenanceRow4 'Driver delivery' $state "ExcludeWUDriversInQualityUpdate   GPO $g   /   device policy $m. 1 requests exclusion. $source. Confirm effective policy and restart deadlines with Windows Update."
}
function Get-MaintenanceInventory4($Devices) {
    $board=Get-CimInstance -ClassName Win32_BaseBoard -Property Manufacturer,Product,Version -OperationTimeoutSec 5 | Select-Object -First 1
    $os=Get-CimInstance -ClassName Win32_OperatingSystem -Property Caption,Version,OSArchitecture -OperationTimeoutSec 5
    New-MaintenanceRow4 'Baseboard' Inventory "$($board.Manufacturer) $($board.Product)   /   revision $($board.Version)"
    New-MaintenanceRow4 'Operating system' Inventory "$($os.Caption) $($os.Version)   /   $($os.OSArchitecture)"
    $parts=@($Devices | Where-Object Class -in 'Display','Net','System','Media','SCSIAdapter','HDC','DiskDrive' | ForEach-Object {if ($_.IDs.Count){"$($_.Class)|$($_.IDs[0])"}else{"$($_.Class)|Unknown|$($_.Name)"}} | Sort-Object)
    $spec="$($board.Product)|$($board.Version)|$($os.Version)|$($os.OSArchitecture)|$($parts -join '|')"
    New-MaintenanceRow4 'Hardware signature' Inventory (Get-StudioGameHash ([Text.Encoding]::UTF8.GetBytes($spec)))
    Get-MaintenancePolicy4
    try {
        $wired=@(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { [int]$_.InterfaceType -eq 6 })
        if(!$wired.Count){throw 'Missing Ethernet'}
        foreach($nic in $wired) {
            New-MaintenanceRow4 'Ethernet' $(if($nic.Status -eq 'Up'){'Up'}else{'REVIEW'}) "$($nic.InterfaceDescription)   /   $($nic.Status)   /   $($nic.LinkSpeed)"
        }
    } catch {New-MaintenanceRow4 'Ethernet' REVIEW 'Check the wired adapter, link and driver locally.'}
    try {
        $video=@(Get-CimInstance Win32_VideoController -Property Name,CurrentVerticalResolution,CurrentHorizontalResolution,CurrentRefreshRate,DriverVersion -OperationTimeoutSec 5 -ErrorAction Stop)
        if(!$video.Count){throw 'Missing display'}
        foreach($gpu in $video) {
            $mode=if($gpu.CurrentHorizontalResolution -and $gpu.CurrentVerticalResolution -and $gpu.CurrentRefreshRate -gt 1){
                "$($gpu.CurrentHorizontalResolution) x $($gpu.CurrentVerticalResolution) at $($gpu.CurrentRefreshRate) Hz"
            } else {'Check display mode locally'}
            New-MaintenanceRow4 'Graphics output' Inventory "$($gpu.Name)   /   $($gpu.DriverVersion)   /   $mode"
        }
    } catch {New-MaintenanceRow4 'Graphics output' REVIEW 'Check active graphics drivers and display mode locally.'}
    $faults=@($Devices | Where-Object Fault).Count
    New-MaintenanceRow4 'Device faults' $(if($faults){'REVIEW'}else{'PASS'}) "$faults present devices with an error. Graphics, networking, audio, storage and system devices follow."
    foreach($vendor in Get-MaintenanceVendors4 $Devices) {New-MaintenanceRow4 $vendor Vendor 'Check support for this device and Windows version on the vendor site.'}
    Get-CachedDrivers4 $Devices
    foreach($d in @($Devices | Sort-Object Rank,Name)) {New-MaintenanceRow4 $d.Class $d.State $d.Description}
}
function Get-MaintenanceOffer4($Update,$Devices) {
    $id=([string]$Update.Identity.UpdateID).ToLowerInvariant()+'.'+[string]$Update.Identity.RevisionNumber
    if (!(Test-MaintenanceToken4 $id)) {throw 'Update identity unavailable. Review Windows Update locally.'}
    $title=[string]$Update.Title
    $categories=@($Update.Categories | Where-Object Type -eq UpdateClassification)
    $labels=@($categories | ForEach-Object Name) -join ', '
    $kb=@($Update.KBArticleIDs | ForEach-Object {"KB$_"}) -join ', '
    $firmware=$title -match 'firmware|\b(UEFI|BIOS|microcode|system firmware)\b|uk.adowe' -or
        ($Update.Type -eq 2 -and ($Update.DriverClass -eq 'Firmware' -or $Update.DriverHardwareID -match '^UEFI\\'))
    $reason=''
    $extra=''
    $group='Local review'
    $allowed=$false
    if ($firmware) {$group='Firmware / BIOS';$reason='Board-specific review required.'}
    elseif ($Update.Type -eq 2) {
        $group='Driver'
        $matched=@($Devices | Where-Object {$_.IDs -contains $Update.DriverHardwareID -and $_.Class -eq $Update.DriverClass})
        $extra="$($Update.DriverProvider) $($Update.DriverClass) $($Update.DriverHardwareID)"
        if ($matched.Count -eq 1) {
            $extra+="   /   Installed $($matched[0].Provider) $($matched[0].Version)"
            # WUA exposes the provider, device match and driver date, but no
            # universal version property. Avoid approving an unknown downgrade.
            $version=[regex]::Match($title,'\b\d{1,5}(?:\.\d{1,5}){3}\b')
            if ($Update.DriverClass -in 'Display','Media' -and !$matched[0].Fault -and $matched[0].State -eq 'Installed' -and
                $version.Success -and $matched[0].Version -match '^\d{1,5}(?:\.\d{1,5}){3}$' -and
                [version]$version.Value -gt [version]$matched[0].Version -and
                $Update.DriverProvider -and $Update.DriverProvider -eq $matched[0].Provider) {
                $allowed=$true
            } else {$reason='Review device type, provider and version locally.'}
        } else {
            $compatible=@($Devices | Where-Object {$_.RecoveryID -and $_.RecoveryID -eq $Update.DriverHardwareID})
            if (!$matched.Count -and $compatible.Count -eq 1){
                $extra+="   /   $($compatible[0].Name) $($compatible[0].State)"
                $reason='Windows compatible ID only. Review in Device Manager.'
            }else{$reason='Match missing or ambiguous. Use Device Manager.'}
        }
        if ($Update.BrowseOnly -ne $false -or $title -match 'preview|\bbeta\b|\binsider\b|wersja zapoznawcza'){
            $allowed=$false;$reason='Optional or preview driver. Review locally.'
        }
    } elseif ($Update.Type -eq 1) {
        # Use language-independent WUA category IDs. Unknown or mixed
        # classifications, upgrades and explicitly optional software stay local.
        $classes=@{
            '0fa1201d-4330-4fa8-8ae9-b877473b6441'='Security'
            'e6cf1350-c01b-414d-a61f-263d14d133b4'='Critical'
            'e0789628-ce08-4437-be74-2495b842f43b'='Definitions'
            '28bc880e-0592-4cbf-8f95-c79b17911d5f'='Quality rollup'
        }
        if ($Update.BrowseOnly -ne $false -or $title -match 'preview|\bbeta\b|\binsider\b|feature update|funkcji|wersja zapoznawcza' -or
            '3689bdc8-b205-4af4-8d4a-a63924c5e9d5' -in $categories.CategoryID) {$group='Optional / feature'}
        elseif ($categories.Count -eq 1 -and $classes[[string]$categories[0].CategoryID]) {
            $group=$classes[[string]$categories[0].CategoryID]
            $allowed=$true
        }
    }
    if ($allowed -and ($Update.EulaAccepted -ne $true -or $Update.InstallationBehavior.CanRequestUserInput -ne $false -or
        $Update.CanRequireSource -ne $false -or $Update.IsHidden -ne $false -or $Update.IsInstalled -ne $false -or !$title)) {
        $allowed=$false;$reason='Review license, source or interaction locally.'
    }
    $deadline=if($Update.Deadline){"   /   Deadline $($Update.Deadline)"}else{''}
    $text="$title   /   $kb $labels   /   rev $($Update.Identity.RevisionNumber)   $extra$deadline   $reason"
    $row=New-MaintenanceRow4 $group $(if($allowed){$id}else{'Local review'}) $text
    if($text.Trim().Length -gt 650){$allowed=$false;$row.Status='Local review'}
    [pscustomobject]@{Token=$id;Eligible=$allowed;Row=$row;Update=$Update}
}
function Get-MaintenanceSource4 {
    try {
        $manager=New-Object -ComObject Microsoft.Update.ServiceManager
        $registered=@($manager.Services | Where-Object IsDefaultAUService | ForEach-Object Name)
        if ($registered.Count -eq 1){return "Default service $($registered[0])"}
    } catch { }
    return 'Configured service. Default service name unavailable.'
}
function Read-MaintenanceSearch4($Session,$Devices) {
    $searcher=$Session.CreateUpdateSearcher()
    $searcher.Online=$true
    $scan=$searcher.Search('IsInstalled=0 and IsHidden=0')
    if ($scan.ResultCode -ne 2 -or $scan.Warnings.Count -or $null -eq $scan.Updates) {
        throw 'Windows Update scan failed or was incomplete. Check connectivity and the configured update service.'
    }
    foreach($item in $scan.Updates){Get-MaintenanceOffer4 $item $Devices}
}
function Test-MaintenanceRestart4 {
    $sys=New-Object -ComObject Microsoft.Update.SystemInfo
    if ($null -eq $sys.RebootRequired) {throw 'Could not check restart state.'}
    return ($sys.RebootRequired -or (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
        (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
}
function Assert-MaintenanceIdle4 {
    $console=(Get-CimInstance Win32_ComputerSystem -Property UserName -OperationTimeoutSec 5 -ErrorAction Stop).UserName
    if ($console -ine "$([Environment]::MachineName)\User"){throw 'The local User console must be active.'}
    $busy=@(Get-Process -ErrorAction Stop | Where-Object {$_.ProcessName -match '^(cs2|Fortnite.*|VALORANT.*|steam|EpicGamesLauncher|RiotClientServices|msiexec|setuphost|NVIDIA app|NVIDIA Installer|RadeonSoftware|AMDSoftware|DSAInstaller|DSAServiceInstaller|setup|AMDInstallManager)$'})
    if($busy.Count){throw 'Close the games and launchers and wait for any active installer before updating.'}
    if(Test-MaintenanceRestart4){throw 'A restart is already pending. Recheck after a separately approved restart.'}
}
function Assert-MaintenanceResult4($Result,[string]$Phase) {
    $one=$Result.GetUpdateResult(0)
    if ($Result.ResultCode -ne 2 -or $one.ResultCode -ne 2 -or $one.HResult -ne 0) {
        throw ("$Phase failed or was incomplete. WUA result $($Result.ResultCode), item $($one.ResultCode), HRESULT 0x{0:X8}. Review Windows Update history." -f [int]$one.HResult)
    }
}
function Install-MaintenanceOffer4($Session,$Offers,[string]$Token) {
    if(!(Test-MaintenanceToken4 $Token)){throw 'Invalid update identity.'}
    $candidates=@($Offers | Where-Object Token -CEQ $Token)
    if($candidates.Count -ne 1 -or !$candidates[0].Eligible){throw 'The approved update is unavailable or requires local review. Scan again.'}
    $offer=$candidates[0]
    $job=Get-Variable -Name StationJob4 -ValueOnly -ErrorAction SilentlyContinue
    if ($job -and $offer.Row.Name -eq 'Driver'){
        $job.Hardware=$offer.Update.DriverHardwareID;$job.Provider=$offer.Update.DriverProvider
        $job.Version=[regex]::Match($offer.Update.Title,'\b\d{1,5}(?:\.\d{1,5}){3}\b').Value
    }
    $installer=$Session.CreateUpdateInstaller()
    if($installer.IsBusy -ne $false -or $installer.RebootRequiredBeforeInstallation -ne $false){throw 'Windows is already servicing this computer. Recheck locally.'}
    $list=New-Object -ComObject Microsoft.Update.UpdateColl
    [void]$list.Add($offer.Update)
    $installer.AllowSourcePrompts=$false
    $installer.ForceQuiet=$true
    $installer.Updates=$list
    Assert-JobTime4
    Assert-MaintenanceIdle4
    if(!$offer.Update.IsDownloaded){
        Set-StationJob4 Downloading 'Downloading the approved Windows update.'
        $downloader=$Session.CreateUpdateDownloader()
        $downloader.Updates=$list
        Assert-MaintenanceResult4 ($downloader.Download()) Download
        if(!$offer.Update.IsDownloaded){throw 'Windows did not finish downloading the selected update.'}
    }
    Assert-MaintenanceIdle4
    if($installer.IsBusy -ne $false -or $installer.RebootRequiredBeforeInstallation -ne $false){throw 'An installer or restart is pending.'}
    Assert-JobTime4
    Set-StationJob4 Installing 'Windows Update is installing the exact reviewed revision.'
    $done=$installer.Install()
    Assert-MaintenanceResult4 $done Install
    if ($done.RebootRequired -ne $false -or (Test-MaintenanceRestart4)) {
        return 'Installation reported success. Restart required. Approve a restart separately, then rescan and verify on the station.'
    }
    Set-StationJob4 Verifying 'Rescanning for the approved revision and checking active hardware.'
    $after=@(Read-MaintenanceSearch4 $Session @())
    $same=@($after | Where-Object {$_.Update.Identity.UpdateID -eq $offer.Update.Identity.UpdateID})
    if ($same.Count){throw 'The update is still offered after installation. Review Windows Update history before retrying.'}
    if ($job -and $job.Hardware -and !(Test-ActiveDriver4 @(Read-MaintenanceDevices4) $job)){throw 'The expected driver is not active. Reconcile this job.'}
    return 'Installed. A new scan no longer offers the update. Verify hardware, display, connectivity and game launch locally.'
}
function Get-MaintenanceHistory4($Session) {
    try {
        $searcher=$Session.CreateUpdateSearcher()
        $count=[Math]::Min(5,[int]$searcher.GetTotalHistoryCount())
        if($count -gt 0){
            foreach($item in $searcher.QueryHistory(0,$count)){
                $state=switch ([int]$item.ResultCode) {2{'Succeeded'} 3{'Partial'} 4{'Failed'} 5{'Aborted'} default{'Pending'}}
                $operation=if($item.Operation -eq 2){'Uninstall'}else{'Install'}
                New-MaintenanceRow4 'Recent history' $state "$($item.Date)   /   $operation   /   $($item.Title)   /   $($item.ClientApplicationID)"
            }
        }
    } catch {New-MaintenanceRow4 'Recent history' REVIEW 'Review update history in Windows Settings.'}
}
function Invoke-Maintenance4([string]$Action,[string]$Token='',[string]$JobId='',[string]$Expires='') {
    $ErrorActionPreference='Stop'
    $pc=[Environment]::MachineName
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    if($pc -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or $PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio' -or
        !([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Use an installed station with administrator authorization.'
    }
    if ($Action -ceq 'ServiceHistory'){return Get-StationHistory4}
    if ($Action -ceq 'Reconcile'){return Resolve-StationJob4}
    if ($Action -cnotin 'Hardware','ScanWindows','InstallWindows','InstallDriver' -or
        ($Action -ceq 'InstallWindows' -and !(Test-MaintenanceToken4 $Token)) -or
        ($Action -ceq 'InstallDriver' -and $Token -cnotmatch '^[A-F0-9]{64}\z') -or
        ($Action -cnotin 'InstallWindows','InstallDriver' -and $Token)) {throw 'Invalid maintenance request.'}
    $StationJob4=$null
    $phase='Hardware inventory'
    $gate=$null
    $held=$false
    try {
        if($Action -in 'InstallWindows','InstallDriver'){
            $phase='Station availability check'
            $gate=[Threading.Mutex]::new($false,'Global\StationDesk-WindowsUpdate-Pilot')
            try {$held=$gate.WaitOne(0)}
            catch [Threading.AbandonedMutexException] {
                $held=$true
                throw 'Previous installation ended unexpectedly. Check the station before approving again.'
            }
            if(!$held){throw 'Another StationDesk update is in progress.'}
            Assert-MaintenanceIdle4
            $StationJob4=Start-StationJob4 $Action $Token $JobId $Expires
            Set-StationJob4 Scanning 'Rechecking hardware, source and approval.'
        }
        $phase='Hardware inventory'
        $devices=@(Read-MaintenanceDevices4)
        if($Action -eq 'Hardware'){
            $rows=@(Get-MaintenanceInventory4 $devices)
            $detail='Hardware inventory read. Inspect device faults before approving updates.'
        } elseif ($Action -eq 'InstallDriver') {
            $phase='Offline driver installation'
            $detail=Install-CachedDriver4 $Token $devices
            $rows=@(New-MaintenanceRow4 'Selected revision' Reviewed $Token)
        } else {
            $phase='Windows Update scan'
            $session=New-Object -ComObject Microsoft.Update.Session
            $session.ClientApplicationID='StationDesk'
            $offers=@(Read-MaintenanceSearch4 $session $devices)
            $pending=Test-MaintenanceRestart4
            if ($Action -eq 'ScanWindows'){
                $detail="Windows Update scan completed. $($offers.Count) applicable visible offers."
                $rows=@(
                    New-MaintenanceRow4 'Source' Scanned "Windows Update Agent   /   $(Get-MaintenanceSource4)   /   $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
                    Get-MaintenancePolicy4
                    New-MaintenanceRow4 'Restart' $(if($pending){'Required'}else{'Clear'}) 'Windows may enforce its own maintenance and restart deadlines.'
                    Get-MaintenanceHistory4 $session
                    foreach($offer in $offers){
                        if($pending){$offer.Row.Status='Local review'}
                        $offer.Row
                    }
                )
            } else {
                $phase='Approved update'
                $detail=Install-MaintenanceOffer4 $session $offers $Token
                $rows=@(New-MaintenanceRow4 'Selected revision' Reviewed $Token;Get-MaintenanceHistory4 $session)
            }
        }
        if ($StationJob4){
            $state=if ($detail -match 'Restart required'){'Restart required'}else{'Complete'}
            Set-StationJob4 $state $detail
            $rows+=New-MaintenanceRow4 'Job' $state $StationJob4.Id
        }
        [pscustomobject]@{Host=$pc;Ok=$true;Detail=$detail;Maintenance=@(Limit-MaintenanceRows4 $rows -Inventory:($Action -eq 'Hardware'))}
    } catch {
        $reason=Format-MaintenanceText4 $_.Exception.Message 370
        if ($StationJob4){
            $state=if ($StationJob4.State -in 'Installing','Verifying'){'Review'}else{'Failed'}
            Set-StationJob4 $state $reason
        }
        $next=if($Action -eq 'Hardware'){'Inspect Device Manager on the station.'}elseif($Action -eq 'ScanWindows'){'Check the configured service and network. No complete scan was returned.'}else{'Check Windows Update history and rescan before retrying.'}
        [pscustomobject]@{Host=$pc;Ok=$false;Detail="$phase failed. $reason $next";Maintenance=@()}
    } finally {
        if($held){$gate.ReleaseMutex()}
        if($gate){$gate.Dispose()}
    }
}

# Native WPF controls. Each snapshot belongs to a single station identity.
# A roster change cannot reuse a previous station's approval.
function Get-MaintenanceKey4($Seat) {
    return "$($Seat.Host)|$($Seat.Address)|$($Seat.Fingerprint)|$($Seat.EventFingerprint)"
}
function Get-MaintenanceLink4([string]$Vendor) {
    switch ($Vendor) {
        'NVIDIA App' {'https://www.nvidia.com/en-us/software/nvidia-app/'}
        'Intel Driver & Support Assistant' {'https://www.intel.com/content/www/us/en/support/detect.html'}
        {$_ -in 'AMD Software Adrenalin','AMD chipset'} {'https://www.amd.com/en/support/download/drivers.html'}
    }
}
function Get-MaintenanceGroup4($Record) {
    if(!$Record.Hardware.Rows -or $Record.Hardware.Ok -eq $false){return ''}
    $board=($Record.Hardware.Rows | Where-Object Name -eq Baseboard | Select-Object -First 1).Detail
    $graphics=@($Record.Hardware.Rows | Where-Object Name -eq Display | ForEach-Object {($_.Detail -split '   /   ')[-1]} | Sort-Object)
    if (!$board -or !$graphics.Count -or $graphics -notmatch '^PCI\\VEN_'){return ''}
    return "$board|$($graphics -join '|')"
}
function Complete-Maintenance4($Job,$Result) {
    $opt=$Job.O
    $target=$opt.Seat.Host
    $action=$opt.Action
    if(!$ui.Servicing){$ui.Servicing=@{}}
    $key=Get-MaintenanceKey4 $opt.Seat
    if ($opt.DiscardSnapshot -and $action -cin 'Hardware','ScanWindows','ServiceHistory'){
        $reason="$target changed or lost contact during the check. Refresh status and request $action again."
        Notice $reason $bad;Log-Action "$target $action" $reason;$ui.Dirty=$true
        return
    }
    if ($ui.ExpiredService){$ui.ExpiredService.Remove($key)}
    if(!$ui.Servicing[$key]){$ui.Servicing[$key]=@{}}
    $entry=$ui.Servicing[$key]
    $answer=@($Result.Data)[-1]
    $success=$Result.Success -and $answer -and $answer.Host -ceq $target -and $answer.Ok -is [bool] -and $answer.Ok -and $answer.Maintenance.Count -gt 0
    $message=if(!$Result.Success){"No verified response. $($Result.Problem) Check Windows Update history before retrying."}
        elseif(!$answer -or $answer.Host -cne $target){'No verified response. Inspect this station locally.'}
        elseif($answer.Ok -and !$answer.Maintenance.Count){'Incomplete maintenance report. Check the installed station client.'}
        else {[string]$answer.Detail}
    $snapshot=@{At=Get-Date;Text=$message;Ok=$success;Rows=@()}
    if($success){$snapshot.Rows=@($answer.Maintenance)}
    if ($action -in 'ServiceHistory','Reconcile','CloseFailed'){
        if ($action -in 'Reconcile','CloseFailed'){$ui.RefreshAfterAction=$true}
        $entry.Journal=$snapshot
        if ($success){Sync-ServiceRecord4 $opt.Seat $snapshot.Rows}
    }
    elseif($action -eq 'Hardware'){$entry.Hardware=$snapshot}
    else {
        if ($action -eq 'ScanWindows'){$entry.ScanWindows=$snapshot}
        if($action -in 'InstallWindows','InstallDriver'){
            $entry.Remove('ScanWindows')
            $ui.RefreshAfterAction=$true
            $entry.Result=$snapshot
            $entry.Remove('Hardware')
            $ui.Reports.Remove($target)
            $ui.Idle.Remove($target)
        }
    }
    if(!$success){
        $ui.Idle.Remove($target)
        if ($ui.Rollout){$ui.Rollout=$null;Log-Action 'Rollout interrupted' "$target lost the service channel. Reconcile this job."}
    }
    $ui.Dirty=$true
    if ($opt.JobId){Complete-ServiceRecord4 $opt $snapshot}
    if (!$opt.ProgressPoll){Log-Action "$target $action $($opt.Message)" $message}
    Notice "$target   $message" $(if($success){$good}else{$bad})
}
function Assert-MaintenanceReview4($Record,[string]$Token,[datetime]$Time) {
    $snapshot=$Record.ScanWindows
    if(!$snapshot -or $snapshot.At -isnot [datetime]){throw 'Scan Windows Update again before approving this update.'}
    $age=((Get-Date)-$snapshot.At).TotalMinutes
    if(!(Test-MaintenanceToken4 $Token) -or !$snapshot.Ok -or $snapshot.At -ne $Time -or
        $age -lt 0 -or $age -gt 15){throw 'Scan Windows Update again before approving this update.'}
    $rows=@($snapshot.Rows | Where-Object Status -CEQ $Token)
    if ($rows.Count -ne 1 -or $rows[0].Name -cnotin 'Security','Critical','Definitions','Quality rollup','Driver' -or
        !$rows[0].Detail){throw 'Review this update locally in Windows Settings.'}
    return $rows[0]
}
function Invoke-MaintenanceUI4($Request) {
    if($Request.Action -eq 'Guide'){Show-Guide 'Maintenance.md';return}
    if($ui.Demo){Notice 'Preview only. No changes were made.' $accent;return}
    if (!$ui.Server -and !$ui.Admin){throw 'Use the administrator view to service this PC.'}
    $n=$ui.Focus
    $seat=Get-Seat4 $n
    if (!$seat -or $Request.Key -cne (Get-MaintenanceKey4 $seat)){throw 'Select the station again.'}
    if ($Request.Action -eq 'Vendor'){
        $link=Get-MaintenanceLink4 $Request.Vendor
        if (!$link){throw 'No approved vendor link.'}
        [Windows.Clipboard]::SetText($link)
        Notice 'Vendor address copied. Open it in your standard browser and confirm device support.' $good
        return
    }
    if(Busy4){throw 'Let the active station check finish first.'}
    $action=$Request.Action
    if($action -cnotin 'Hardware','ScanWindows','InstallWindows','ServiceHistory','Reconcile','InstallDriver'){throw 'Unsupported service request.'}
    if ($ui.Server -and !$ui.Event.KeyLoaded){throw 'Load the event key under Deployment first.'}
    $data=@{Action=$action;Seat=$seat;Message=''}
    if ($action -in 'InstallWindows','InstallDriver'){
        if($ui.Server){Assert-Eligible @($n) $action}
        $row=if ($action -eq 'InstallDriver'){Assert-DriverReview4 $ui.Servicing[$Request.Key] $Request}
            else {Assert-MaintenanceReview4 $ui.Servicing[$Request.Key] $Request.Token $Request.At}
        if ($ui.ContainsKey('Selected')){
            if ($ui.Server -and ($ui.Selected.Count -ne 1 -or $ui.Selected[0] -cne $n)){throw 'Select only the pilot station before a single install.'}
            $approvedHardware=Get-RolloutHardware4 $ui.Servicing[$Request.Key]
            if (!$approvedHardware){throw 'Read a complete hardware inventory before approving a pilot.'}
        }
        $question="Install this $($row.Name) update on $n only? Confirm the station is idle, all launchers are closed, work is saved and recovery media are available. Display or network access can be interrupted. Windows policy may impose restart deadlines. StationDesk will leave restarts to you."
        $break=[Environment]::NewLine
        $question+=$break+$break+$row.Detail+$break+$Request.Token
        if(!(CheckPrompt "Pilot update   /   $n" $question)){return}
        if(Busy4 -or $ui.Focus -cne $n -or (Get-MaintenanceKey4 (Get-Seat4 $n)) -cne $Request.Key){throw 'Station context changed. Review again.'}
        if($ui.Server){Assert-Eligible @($n) $action}
        if ($ui.ContainsKey('Selected') -and (($ui.Server -and ($ui.Selected.Count -ne 1 -or $ui.Selected[0] -cne $n)) -or
            (Get-RolloutHardware4 $ui.Servicing[$Request.Key]) -cne $approvedHardware)){throw 'Pilot selection or hardware changed. Review again.'}
        if ($action -eq 'InstallDriver'){$null=Assert-DriverReview4 $ui.Servicing[$Request.Key] $Request}
        else {$null=Assert-MaintenanceReview4 $ui.Servicing[$Request.Key] $Request.Token $Request.At}
        $data.Message=$Request.Token
        if ($ui.Server -and $ui.ContainsKey('Selected')){Start-ServiceBatch4 $Request -Pilot;return}
        if ($ui.ContainsKey('Selected')){Register-ServiceRecord4 $data $row $Request.At}
        $ui.Servicing[$Request.Key].Remove('ScanWindows')
        $ui.Idle.Remove($n)
        Log-Action "$n Approved $($Request.Token)" $row.Detail
    }
    $mode=if($ui.Server){'Query'}else{'Local'}
    Run-Job4 $mode $data
    Notice "$n   /   $action requested. Keep the station connected and the app open." $accent
    Render-Page
}
function Draw-Maintenance4($parent) {
    if(!$ui.Server -and !$ui.Admin){return}
    $name=$ui.Focus
    if(!$name){return}
    if(!$ui.Servicing){$ui.Servicing=@{}}
    $key=Get-MaintenanceKey4 (Get-Seat4 $name)
    $record=$ui.Servicing[$key]
    $p=Card $parent "$name   /   Update offers" 'Firmware, optional upgrades and uncertain matches require local review.'
    $controls=Panel $p wrap
    if (!$ui.Server){Btn $controls 'Device Manager' deviceManager}
    Btn $controls 'Recovery guide' service4 @{Action='Guide'} ghost
    foreach($pending in @($ui.Jobs | Where-Object {$_.O.Seat.Host -eq $name -and $_.O.Action -in 'Hardware','ScanWindows','InstallWindows','InstallDriver'})){
        $label=switch($pending.O.Action){
            Hardware {'Reading device and driver inventory'}
            ScanWindows {'Contacting the configured Windows Update source'}
            InstallWindows {'Rechecking, downloading and installing the approved revision'}
            InstallDriver {'Backing up and verifying the approved offline driver'}
        }
        Txt $p "$label. Keep this station connected." 13 $accent
        return
    }
    if (!$record){
        Txt $p 'No maintenance report yet. Scan to review current offers and recent update history.' 13 $muted 'Normal' '0,9,0,0'
        return
    }
    if($record.ScanWindows){
        $scan=$record.ScanWindows
        Rule $p
        Txt $p "$($scan.At.ToString('HH:mm'))    $($scan.Text)" 14 $(if($scan.Ok){$white}else{$bad}) SemiBold
        $reviewable=$scan.Ok -and $scan.At -le (Get-Date) -and ((Get-Date)-$scan.At).TotalMinutes -le 15
        $groups=[ordered]@{
            'Source & policy'=@('Source','Driver delivery','Restart','Selected revision','More results','Job')
            'Security & quality'=@('Security','Critical','Definitions','Quality rollup')
            'Drivers'=@('Driver')
            'Other updates'=@('Firmware / BIOS','Optional / feature','Local review')
            'Windows Update history'=@('Recent history')
        }
        foreach($label in $groups.Keys){
            $rows=@($scan.Rows | Where-Object {$_.Name -in $groups[$label]})
            if(!$rows.Count){continue}
            Txt $p $label 15 $white SemiBold '0,15,0,5'
            foreach($item in $rows){
                $hasToken=$item.Name -in 'Driver','Security','Critical','Definitions','Quality rollup' -and (Test-MaintenanceToken4 $item.Status)
                $status=if($hasToken){if($reviewable){'Available'}else{'Rescan'}}else{$item.Status}
                Pair $p $item.Name $status $(if($hasToken){$violet}else{Get-Tone $status})
                Txt $p $item.Detail 13 $muted Normal '0,0,0,6'
                if($hasToken -and $reviewable){
                    $tools=Panel $p wrap
                    Btn $tools 'Review pilot install' service4 @{Key=$key;Action='InstallWindows';Token=$item.Status;At=$scan.At} tiny
                    if ($ui.Server -and $ui.Ledger.Count -and (Test-QualifiedPilot4 $item (Get-RolloutHardware4 $record))){
                        Btn $tools 'Roll out to selection' jobs4 @{Action='Rollout';Token=$item.Status} primary
                    }
                }
            }
        }
        if($ui.Server -and @($scan.Rows | Where-Object {Test-MaintenanceToken4 $_.Status}).Count){
            Txt $p 'Set this station to idle under Management before approving an installation.' 13 $accent Normal '0,8,0,0'
        }
    }
    if($record.Hardware -and !$ui.ServiceView){
        $hw=$record.Hardware
        $panel=Card $parent "$name   /   Hardware inventory" "$($hw.At.ToString('HH:mm'))    $($hw.Text)"
        $group=Get-MaintenanceGroup4 $record
        if ($ui.Server -and $group){
            $similar=@(foreach($s in $ui.Seats){
                if((Get-MaintenanceGroup4 $ui.Servicing[(Get-MaintenanceKey4 $s)]) -eq $group){$s.Host}
            })
            Txt $panel "Matching board and graphics IDs   /   $($similar -join ', ')" 13 $violet SemiBold '0,0,0,8'
        }
        foreach($item in $hw.Rows){
            if($item.Status -eq 'Vendor'){
                if(Get-MaintenanceLink4 $item.Name){
                    Btn (Panel $panel wrap) "Copy $($item.Name) link" service4 @{Key=$key;Action='Vendor';Vendor=$item.Name} tiny
                }
                continue
            }
            Pair $panel $item.Name $item.Status $(if($item.Status -like 'Error*'){$bad}else{Get-Tone $item.Status})
            Txt $panel $item.Detail 13 $muted Normal '0,0,0,9'
        }
    }
}

