#Requires -Version 5.1
# Synthetic data only. No WUA, network, registry, device or station operations.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Games.ps1"
function Get-CachedDrivers4 {}
. "$PSScriptRoot\Maintenance.ps1"
function Assert-M4($Condition,$Label){if(!$Condition){throw "FAIL $Label"}}
function Reject-M4([scriptblock]$Block,$Pattern) {
    try {& $Block | Out-Null}
    catch {if($_.Exception.Message -notmatch $Pattern){throw};return}
    throw "FAIL expected $Pattern"
}
function Get-CimInstance {throw 'Unexpected hardware query'}
function Get-Process {throw 'Unexpected process query'}
function Start-Process {throw 'Unexpected launch'}
function New-Object([string]$ComObject) {
    if($ComObject -ne 'Microsoft.Update.UpdateColl'){throw 'Unexpected COM object'}
    return ,([Collections.Generic.List[object]]::new())
}
function New-TestUpdate4 {
    [pscustomobject]@{
        Identity=[pscustomobject]@{UpdateID='A0000000-0000-0000-0000-000000000001';RevisionNumber=5}
        Title='Test security bulletin'
        Type=1;Categories=@([pscustomobject]@{Type='UpdateClassification';CategoryID='0fa1201d-4330-4fa8-8ae9-b877473b6441';Name='Security Updates'})
        KBArticleIDs=@('12345');IsHidden=$false;IsInstalled=$false;IsDownloaded=$false;CanRequireSource=$false
        InstallationBehavior=[pscustomobject]@{CanRequestUserInput=$false};EulaAccepted=$true
        BrowseOnly=$false;Deadline=$null;DriverClass='Display';DriverProvider='Demo';DriverHardwareID='PCI\VEN_10DE&DEV_2345'
    }
}
$token='a0000000-0000-0000-0000-000000000001.5'
Assert-M4 (Test-MaintenanceToken4 $token) 'canonical token'
foreach ($bad in '','..','$(bad)',"$token ",($token+[char]10),$token.ToUpperInvariant(),$token.Replace('.5','.0')){
    Assert-M4 (!(Test-MaintenanceToken4 $bad)) 'invalid token accepted'
}
$installed=@([pscustomobject]@{DeviceID='dev1';DriverProviderName='Demo';DriverVersion='1.2.3.4';IsSigned=$true})
$present=@(
    [pscustomobject]@{DeviceID='dev1';Name='GPU';HardwareID=@('PCI\VEN_10DE&DEV_2345&REV_01','PCI\VEN_10DE&DEV_2345');PNPClass='Display';ConfigManagerErrorCode=0}
    [pscustomobject]@{DeviceID='dev2';Name=$null;HardwareID=@('PCI\VEN_8086&DEV_9999');PNPClass=$null;ConfigManagerErrorCode=28}
)
$devices=@(Get-MaintenanceDevices4 $present $installed)
Assert-M4 ($devices.Count -eq 2 -and $devices[0].Version -eq '1.2.3.4' -and $devices[1].Fault) 'driver join or missing hardware'
$vendors=@(Get-MaintenanceVendors4 $devices)
Assert-M4 ($vendors.Count -eq 2 -and 'NVIDIA App' -in $vendors -and 'Intel Driver & Support Assistant' -in $vendors) 'detected vendor tools'
Assert-M4 (!(Get-MaintenanceLink4 'https://other.invalid')) 'untrusted vendor link'
& {
    function Get-CimInstance($ClassName,$Property,$OperationTimeoutSec,$ErrorAction){
        switch($ClassName){
            Win32_BaseBoard {[pscustomobject]@{Manufacturer='Example';Product='Demo Board';Version='2'}}
            Win32_OperatingSystem {[pscustomobject]@{Caption='Windows';Version='11';OSArchitecture='64-bit'}}
            Win32_VideoController {[pscustomobject]@{Name='Demo';DriverVersion='1.2.3.4';CurrentHorizontalResolution=1920;CurrentVerticalResolution=1080;CurrentRefreshRate=144}}
            default {throw 'Unexpected inventory source'}
        }
    }
    function Get-NetAdapter { [pscustomobject]@{InterfaceType=6;Status='Up';LinkSpeed='1 Gbps';InterfaceDescription='Demo'} }
    function Test-Path {return $true}
    function Get-ItemProperty($LiteralPath,$ErrorAction){
        if($LiteralPath -like '*PolicyManager*'){return [pscustomobject]@{ExcludeWUDriversInQualityUpdate=1}}
        return [pscustomobject]@{ExcludeWUDriversInQualityUpdate=0;UseWUServer=1}
    }
    $inventory=@(Get-MaintenanceInventory4 $devices)
    Assert-M4 ('Conflict' -in $inventory.Status -and 'Up' -in $inventory.Status -and ($inventory.Detail -match '144 Hz')) 'policy conflict and active hardware'
}
$u=New-TestUpdate4
$offer=Get-MaintenanceOffer4 $u $devices
Assert-M4 ($offer.Eligible -and $offer.Token -ceq $token -and $offer.Row.Status -eq $token -and $offer.Row.Name -eq 'Security') 'approved security classification'
foreach($property in 'BrowseOnly','CanRequireSource','IsHidden','IsInstalled','EulaAccepted'){
    $u=New-TestUpdate4
    $u.$property=!$u.$property
    Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) "ineligible $property"
}
$u=New-TestUpdate4
$u.InstallationBehavior.CanRequestUserInput=$true
Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'interactive update'
$u=New-TestUpdate4
$u.Categories[0].CategoryID='unknown'
Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'unknown classification'
$u=New-TestUpdate4
$u.Title='System Firmware'
Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'firmware update'
$u=New-TestUpdate4
$u.Type=2;$u.Title='Demo Driver 2.0.0.1'
$driver=Get-MaintenanceOffer4 $u $devices
Assert-M4 ($driver.Eligible -and $driver.Row.Detail -like '*Installed Demo 1.2.3.4*') 'newer exact driver match'
Assert-M4 (!(Get-MaintenanceOffer4 $u @()).Eligible) 'no device match'
$u.BrowseOnly=$true
Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'optional driver'
$u.BrowseOnly=$false
foreach($word in 'Preview','Insider','Beta','Wersja zapoznawcza'){
    $u.Title="Demo $word Driver 2.0.0.1"
    Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'test build driver'
}
$u.Title='Demo Driver 2.0.0.1'
Assert-M4 (!(Get-MaintenanceOffer4 $u ($devices+$devices)).Eligible) 'ambiguous device'
$u.Title='Demo Driver 1.0.0.0'
Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'version downgrade'
$u.Title='Demo Driver 2.0.0.1';$u.DriverClass='Net'
Assert-M4 (!(Get-MaintenanceOffer4 $u $devices).Eligible) 'network driver'
$u.DriverClass='Firmware'
Assert-M4 ((Get-MaintenanceOffer4 $u $devices).Row.Name -eq 'Firmware / BIOS') 'firmware class'
$rows=@(1..90 | ForEach-Object {New-MaintenanceRow4 'Test' Review (([string][char]0x017a)*650)})
$limited=@(Limit-MaintenanceRows4 $rows)
Assert-M4 ($limited.Count -lt 20 -and $limited[-1].Name -eq 'More results') 'UTF-8 escape budget'
$sample=@(1..120 | ForEach-Object {New-MaintenanceRow4 'System' Installed 'test'})
Assert-M4 (@(Limit-MaintenanceRows4 $sample).Count -eq 64) 'bounded row count'
Assert-M4 (@(Limit-MaintenanceRows4 $sample -Inventory).Count -eq $sample.Count) 'full inventory path'
'PASS hardware, vendor links, software and driver classification, firmware refusal, SSH limits'

$script:scan=[pscustomobject]@{ResultCode=2;Warnings=@();Updates=@()}
$searcher=[pscustomobject]@{Online=$false}
$searcher | Add-Member ScriptMethod Search {param($Criteria) $script:scan}
$script:outcome=[pscustomobject]@{ResultCode=2;RebootRequired=$false}
$script:outcome | Add-Member ScriptMethod GetUpdateResult {param($Index) [pscustomobject]@{ResultCode=2;HResult=0}}
$script:install=[pscustomobject]@{IsBusy=$false;RebootRequiredBeforeInstallation=$false;AllowSourcePrompts=$true;ForceQuiet=$false;Updates=$null}
$script:install | Add-Member ScriptMethod Install {$script:ran++;$script:outcome}
$script:download=[pscustomobject]@{Updates=$null}
$script:download | Add-Member ScriptMethod Download {$this.Updates[0].IsDownloaded=$true;$script:outcome}
$session=[pscustomobject]@{Finder=$searcher}
$session | Add-Member ScriptMethod CreateUpdateSearcher {$this.Finder}
$session | Add-Member ScriptMethod CreateUpdateInstaller {$script:install}
$session | Add-Member ScriptMethod CreateUpdateDownloader {$script:download}
$script:ran=0
$script:idleChecks=0
$script:blockAt=2
function Assert-MaintenanceIdle4 {
    $script:idleChecks++
    if ($script:idleChecks -eq $script:blockAt){throw 'Player now active'}
}
function Test-MaintenanceRestart4 {return $false}
Assert-M4 (@(Read-MaintenanceSearch4 $session @()).Count -eq 0) 'empty successful scan'
$script:scan.ResultCode=3
Reject-M4 {Read-MaintenanceSearch4 $session @()} 'scan failed'
$script:scan.ResultCode=2
Reject-M4 {Install-MaintenanceOffer4 $session @() $token} 'unavailable'
Reject-M4 {Install-MaintenanceOffer4 $session @($offer,$offer) $token} 'unavailable'
Reject-M4 {Install-MaintenanceOffer4 $session @($offer) $token.Replace('.5','.6')} 'unavailable'
Reject-M4 {Install-MaintenanceOffer4 $session @($offer) $token} 'Player now active'
Assert-M4 ($script:ran -eq 0 -and $offer.Update.IsDownloaded) 'player recheck after download'
$script:install.IsBusy=$true
Reject-M4 {Install-MaintenanceOffer4 $session @($offer) $token} 'already servicing'
$script:install.IsBusy=$false
$script:outcome.ResultCode=4
Reject-M4 {Install-MaintenanceOffer4 $session @($offer) $token} 'Install failed'
$script:outcome.ResultCode=2
$script:outcome.RebootRequired=$true
Assert-M4 ((Install-MaintenanceOffer4 $session @($offer) $token) -match 'Restart required') 'pending restart'
$script:outcome.RebootRequired=$false
$script:scan.Updates=@($offer.Update)
Reject-M4 {Install-MaintenanceOffer4 $session @($offer) $token} 'still offered'
$script:scan.Updates=@()
Assert-M4 ((Install-MaintenanceOffer4 $session @($offer) $token) -match '^Installed') 'rescan after install'
Assert-M4 ($script:install.Updates.Count -eq 1 -and $script:install.ForceQuiet -and !$script:install.AllowSourcePrompts) 'single update'
'PASS WUA simulation, changed revision, player guard, download, failed install, reboot, rescan'
$now=Get-Date
$record=@{ScanWindows=@{At=$now;Ok=$true;Rows=@($offer.Row)}}
$null=Assert-MaintenanceReview4 $record $token $now
Reject-M4 {Assert-MaintenanceReview4 $record $token $now.AddMinutes(-2)} 'again'
$record.ScanWindows.At=$now.AddMinutes(-20)
Reject-M4 {Assert-MaintenanceReview4 $record $token $record.ScanWindows.At} 'again'
$record.ScanWindows.At=$now
$seat=[pscustomobject]@{Host='PC-01';Address='192.0.2.1';Fingerprint='Preview';EventFingerprint='Event'}
$ui=@{Admin=$true;Server=$true;Demo=$true;Focus=$seat.Host;Jobs=@();Servicing=@{};Seats=@($seat);Idle=@{};Reports=@{}}
$ui.Event=@{KeyLoaded=$true}
function Get-Seat4($Name) {return $ui.Seats[0]}
function Notice {}
function Log-Action {}
function Run-Job4 {throw 'Unexpected action'}
function CheckPrompt {throw 'Unexpected confirmation'}
Invoke-MaintenanceUI4 @{Action='InstallWindows';Token=$token}
$job=@{O=@{Seat=$seat;Action='ScanWindows'}}
$reply=@{Success=$true;Data=@([pscustomobject]@{Host='PC-01';Ok=$true;Detail='Simulation';Maintenance=@($offer.Row)})}
Complete-Maintenance4 $job $reply
$key=Get-MaintenanceKey4 $seat
Assert-M4 ($ui.Servicing[$key].ScanWindows.Ok) 'successful GUI report'
$reply.Data[0].Host='PC-02'
Complete-Maintenance4 $job $reply
Assert-M4 (!$ui.Servicing[$key].ScanWindows.Ok) 'wrong station'
$reply.Data[0].Host='PC-01'
Complete-Maintenance4 $job $reply
$ui.Servicing[$key].Hardware=@{At=$now;Text='Demo';Rows=@(
    (New-MaintenanceRow4 'Baseboard' Inventory 'Demo')
    (New-MaintenanceRow4 'Display' Installed $devices[0].Description)
    (New-MaintenanceRow4 'NVIDIA App' Vendor 'Vendor')
)}
Assert-M4 (Get-MaintenanceGroup4 $ui.Servicing[$key]) 'hardware group'
& {
    function Busy4 {return $false}
    function Assert-Eligible {if(!$ui.Idle['PC-01']){throw 'Protected station'}}
    function CheckPrompt {return $script:allow}
    function Render-Page {}
    function Run-Job4($Kind,$Options) {$script:received=$Options}
    $script:received=$null
    $ui.Demo=$false
    $request=@{Action='InstallWindows';Key=$key;Token=$token;At=$ui.Servicing[$key].ScanWindows.At}
    Reject-M4 {Invoke-MaintenanceUI4 $request} 'Protected station'
    $ui.Idle['PC-01']=$true
    $script:allow=$false
    Invoke-MaintenanceUI4 $request
    Assert-M4 (!$script:received) 'cancelled installation'
    $script:allow=$true
    Invoke-MaintenanceUI4 $request
    Assert-M4 ($script:received.Seat.Host -ceq 'PC-01' -and $script:received.Message -ceq $token -and !$ui.Idle['PC-01']) 'single seat and identity'
    $ui.Demo=$true
    Complete-Maintenance4 $job $reply
}
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase
. "$PSScriptRoot\Widgets.ps1"
. "$PSScriptRoot\Model.ps1"
$w=[Windows.Markup.XamlReader]::Parse([io.file]::ReadAllText("$PSScriptRoot\Shell.xaml"))
foreach ($isServer in $true,$false){
    $ui.Server=$isServer
    $parent=Panel $null
    Draw-Maintenance4 $parent
    $parent.Measure([Windows.Size]::new(700,3000))
    Assert-M4 ($parent.Children.Count -eq 2) 'station UI'
}
$ui.Admin=$false
$parent=Panel $null
Draw-Maintenance4 $parent
Assert-M4 ($parent.Children.Count -eq 0) 'player UI'
'PASS review expiration, preview isolation, host binding, WPF server and administrator components, player guard'
