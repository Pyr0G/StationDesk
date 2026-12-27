$ErrorActionPreference='Stop'
foreach($part in 'Games','Sensors','Maintenance','ServiceDesk','Inventory','Drivers','UpdateWorker','ChromePolicy','Operations','Publishing'){
    . "$PSScriptRoot\$part.ps1"
}
function Require-Service4($value,$note){if (!$value){throw "FAILED $note"}}
function Reject-Service4([scriptblock]$body){$blocked=$false;try{$null=&$body}catch{$blocked=$true};if(!$blocked){throw "Expected refusal $body"}}
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('servicing-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($fixture)
function DataDir {$fixture}
function Get-StationData4([string]$Child,[switch]$Create){return $fixture}
function Get-CimInstance {throw 'No live WMI in fixtures'}
function Get-Process {throw 'No live process requests in fixtures'}
function Start-Process {throw 'No live process launch in fixtures'}
function Get-Seat4($Name){return $ui.Seats|Where-Object Host -ceq $Name|Select-Object -First 1}
function Notice {}
function Log-Action {}
try{
    $guid=[guid]::NewGuid().ToString('N')
    $rev='a0000000-0000-0000-0000-000000000001.5'
    $expires=[string]([DateTimeOffset]::UtcNow.AddMinutes(10)).ToUnixTimeSeconds()
    $args4=New-UpdateArguments4 InstallWindows $guid PC-01 $rev $guid $expires
    Require-Service4 ($args4.Contains($rev)) 'missing revision'
    Reject-Service4 {New-UpdateArguments4 InstallWindows $guid PC-01 ($rev+';') $guid $expires}
    Reject-Service4 {New-UpdateArguments4 ScanWindows $guid PC-01 $rev $guid $expires}
    Reject-Service4 {Start-StationJob4 InstallWindows $rev $guid '1650000000'}
    $StationJob4=Start-StationJob4 InstallWindows $rev $guid $expires
    foreach ($phase in 'Scanning','Downloading','Installing'){Set-StationJob4 $phase 'Test'}
    $events=Get-StationHistory4
    Require-Service4 ($events.Maintenance[0].Status -ceq 'Installing') 'recover station job'
    Reject-Service4 {Start-StationJob4 InstallWindows $rev $guid $expires}
    Reject-Service4 {Start-StationJob4 InstallDriver ('1'*64) ([guid]::NewGuid().ToString('N')) $expires}
    Set-StationJob4 Complete 'Test'
    Reject-Service4 {Start-StationJob4 InstallWindows $rev $guid $expires}
    $next=Start-StationJob4 InstallWindows $rev ([guid]::NewGuid().ToString('N')) $expires
    Require-Service4 ($next.Id -ne $guid) 'new job'
    'PASS local worker validation, resumption, duplicate, interruption and expiry guards'
    $StationJob4=$next
    Set-StationJob4 Downloading 'Preparing revision'
    Reject-Service4 {Resolve-StationJob4 -CloseFailed $guid}
    $interrupted=Resolve-StationJob4
    Require-Service4 ($interrupted.Maintenance[0].Status -ceq 'Cancelled' -and (Get-StationServiceState4) -ceq 'Idle') 'aborted download'
    $history=@{Operation=1;ResultCode=2;ClientApplicationID='StationDesk';Date=[datetime]::UtcNow
        UpdateIdentity=@{UpdateID=$rev.Split('.')[0];RevisionNumber=5}}
    Require-Service4 (Test-StationUpdateHistory4 $history $next) 'UTC history'
    $startUtc=[DateTimeOffset]::Parse($next.Started,[Globalization.CultureInfo]::InvariantCulture).UtcDateTime
    $history.Date=$startUtc.ToLocalTime()
    Require-Service4 (Test-StationUpdateHistory4 $history $next) 'explicit local history'
    # Windows Update COM exposes UTC clock values with Kind=Unspecified in Windows PowerShell.
    $wuaStart=[datetime]::SpecifyKind($startUtc,[DateTimeKind]::Unspecified)
    $history.Date=$wuaStart.AddSeconds(-5)
    Require-Service4 (Test-StationUpdateHistory4 $history $next) 'WUA history within five seconds of job start'
    $history.Date=$wuaStart.AddSeconds(-6)
    Require-Service4 (!(Test-StationUpdateHistory4 $history $next)) 'WUA history predating the job'
    $history.Date=[datetime]::SpecifyKind([datetime]::UtcNow.AddMinutes(3),[DateTimeKind]::Unspecified)
    Require-Service4 (!(Test-StationUpdateHistory4 $history $next)) 'future WUA history'
    $history.Date=$wuaStart
    Require-Service4 (Test-StationUpdateHistory4 $history $next) 'WUA history at UTC job start'
    $history.UpdateIdentity.RevisionNumber=6
    Require-Service4 (!(Test-StationUpdateHistory4 $history $next)) 'different update revision'
    $history.UpdateIdentity.RevisionNumber=5
    $history.ResultCode=3
    Require-Service4 (!(Test-StationUpdateHistory4 $history $next)) 'partial update'
    $history.ResultCode=2
    $history.ClientApplicationID='Unknown'
    Require-Service4 (!(Test-StationUpdateHistory4 $history $next)) 'another update client'
    'PASS interrupted preparation cancelled without replay and unrelated update history refused'
    $a=[pscustomobject]@{Host='PC-01';Address='192.0.2.1';Fingerprint='Test1';EventFingerprint='Event';Mac='Test';Group='A'}
    $b=[pscustomobject]@{Host='PC-02';Address='192.0.2.2';Fingerprint='Test2';EventFingerprint='Event';Mac='Test2';Group='A'}
    $ui=@{Server=$true;Event=@{Fingerprint='Event';KeyLoaded=$true};Ledger=@();Servicing=@{};Approvals=@{};Seats=@($a,$b);Idle=@{};Selected=@($b.Host)}
    $now=Get-Date
    $row=New-MaintenanceRow4 Security $rev 'Security update'
    foreach($s in $ui.Seats){
        $hw=@{At=$now;Ok=$true;Rows=@(
            (New-MaintenanceRow4 'Baseboard' Inventory 'Demo')
            (New-MaintenanceRow4 'Display' Installed 'Card   /   PCI\VEN_10DE&DEV_2345')
            (New-MaintenanceRow4 'Hardware signature' Inventory 'demo')
        )}
        $ui.Servicing[(Get-MaintenanceKey4 $s)]=@{Hardware=$hw;ScanWindows=@{At=$now;Ok=$true;Rows=@($row)}}
    }
    $data=@{Seat=$a;Action='InstallWindows';Message=$rev}
    Register-ServiceRecord4 $data $row $now
    Require-Service4 ($data.ExpiresUnix -match '^\d{10}$' -and $ui.Ledger[0].State -eq 'Approved') 'record before dispatch'
    $saved=@(Get-ServiceLedger4)
    Require-Service4 ($saved.Count -eq 1 -and $saved[0].Id -ceq $data.JobId) 'persistent ledger'
    Complete-ServiceRecord4 $data @{Ok=$false;Text='Lost contact'}
    Require-Service4 ($ui.Ledger[0].State -eq 'Review') 'ambiguous result'
    $entry=$ui.Ledger[0]
    Sync-ServiceRecord4 $a @((New-MaintenanceRow4 InstallWindows Reconciled "UTC   /   $($data.JobId)   /   $rev   /   Verified"))
    Require-Service4 ($entry.State -eq 'Reconciled' -and $entry.Hardware) 'reconciliation'
    Sync-ServiceRecord4 $a @((New-MaintenanceRow4 InstallWindows Downloading "UTC   /   $($data.JobId)   /   $rev   /   Late progress"))
    Require-Service4 ($entry.State -eq 'Reconciled' -and $entry.Detail -eq 'Verified') 'late progress reversed a final result'
    'PASS late progress cannot reopen a resolved job'
    Require-Service4 (!(Test-QualifiedPilot4 $row $entry.Hardware)) 'automatic pilot qualification'
    $entry.Qualified=$true
    Require-Service4 (Test-QualifiedPilot4 $row $entry.Hardware) 'pilot eligibility'
    Require-Service4 (!(Test-QualifiedPilot4 $row 'different')) 'mismatched hardware'
    $a.Fingerprint='Other'
    Require-Service4 (!(Test-QualifiedPilot4 $row $entry.Hardware)) 'retired pilot'
    'PASS dashboard records, reconciliation and hardware-bound physical pilot approval'
    & {
        . "$PSScriptRoot\Model.ps1"
        function Busy4 {return $false}
        function Render-Page {}
        function CheckPrompt {return $script:confirm}
        function Notice {}
        function Log-Action {}
        function Run-Job4($kind,$opt){$script:dispatch+=@($opt)}
        $a.Fingerprint='Test1'
        $ui.Status=@{};$ui.Times=@{};$ui.Reports=@{};$ui.Jobs=@()
        $ui.Status['PC-02']=[pscustomobject]@{Host='PC-02';ClientBuild='AE'*32;BootId='1798070123';Ok=$true;Games='';ServiceState='Idle';Session='User';Protocol='4.1'}
        $ui.Times['PC-02']=Get-Date;$ui.Idle['PC-02']=$true
        $ready=$ui.Status['PC-02']
        $script:dispatch=@();$script:confirm=$false
        $req=@{Action='Rollout';Token=$rev}
        Start-ServiceBatch4 $req
        Require-Service4 (!$script:dispatch.Count -and !$ui.Rollout) 'cancelled before rollout'
        $script:confirm=$true
        Start-ServiceBatch4 $req
        Require-Service4 ($dispatch.Count -eq 1 -and $dispatch[0].Action -eq 'Status' -and $dispatch[0].BeforeInstall) 'rollout requires a fresh read'
        $ready.Games='CS2'
        Complete-RolloutCheck4 $dispatch[-1] $ready
        Step-ServiceBatch4
        Require-Service4 (!$ui.Rollout -and $dispatch.Count -eq 1) 'game started while waiting'
        $ready.Games=''
        Start-ServiceBatch4 $req
        Complete-RolloutCheck4 $dispatch[-1] $ready
        Invoke-ServicingDesk4 @{Action='Pause'}
        Step-ServiceBatch4
        Require-Service4 (!$ui.Rollout -and $dispatch.Count -eq 2) 'paused after probe'
        Start-ServiceBatch4 $req
        Complete-RolloutCheck4 $dispatch[-1] @{Ok=$false;Host='PC-02'}
        Step-ServiceBatch4
        Require-Service4 (!$ui.Rollout -and $dispatch.Count -eq 3) 'no reply before dispatch'
        Start-ServiceBatch4 $req
        Complete-RolloutCheck4 $dispatch[-1] $ready
        $ready.BootId='1798070200'
        Step-ServiceBatch4
        Require-Service4 (!$ui.Rollout -and $dispatch.Count -eq 4) 'station reboot'
        $ui.Idle['PC-02']=$true
        Start-ServiceBatch4 $req
        Complete-RolloutCheck4 $dispatch[-1] $ready
        Step-ServiceBatch4
        Require-Service4 ($dispatch.Count -eq 6 -and $dispatch[-1].Action -eq 'InstallWindows' -and $dispatch[-1].ExpectedBoot -ceq $ready.BootId -and $dispatch[-1].ExpectedClient -ceq $ready.ClientBuild) 'one verified Windows job'
        Complete-ServiceRecord4 $dispatch[-1] @{Ok=$false;Text='Ambiguous transport'}
        Require-Service4 (!$ui.Rollout -and !$ui.Approvals.Count) 'pause on lost response'
        $hash='A'*64
        $record=$ui.Servicing[(Get-MaintenanceKey4 $b)]
        $cache=New-MaintenanceRow4 'Cached driver' Available ($hash+'   /   Fixture driver')
        $record.Hardware.Rows+=@($cache);$ui.Idle['PC-02']=$true
        $req=@{Action='Rollout';Type='InstallDriver';Token=$hash}
        Reject-Service4 {Start-ServiceBatch4 $req}
        $entry.Token=$hash;$entry.Action='InstallDriver'
        Start-ServiceBatch4 $req
        Complete-RolloutCheck4 $dispatch[-1] $ready
        $cache.Status='Recovery / review'
        Step-ServiceBatch4
        Require-Service4 (!$ui.Rollout -and $dispatch.Count -eq 7) 'driver cache changed'
        $cache.Status='Available';$ui.Idle['PC-02']=$true
        Start-ServiceBatch4 $req
        Complete-RolloutCheck4 $dispatch[-1] $ready
        Step-ServiceBatch4
        Require-Service4 ($dispatch.Count -eq 9 -and $dispatch[-1].Action -eq 'InstallDriver' -and $dispatch[-1].Message -ceq $hash) 'one hardware-bound offline driver'
        'PASS Windows and driver rollouts, new game, pause, offline, reboot, lost response and changed cache'
    }
    & {
        Add-Type -AssemblyName PresentationFramework
        . "$PSScriptRoot\Widgets.ps1"
        $w=@{Resources=@{Sun=$accent}}
        $ui=@{Admin=$true;Demo=$true;Fields=@{};Seats=@($b);Focus=$b.Host;DriverHash='D'*64;Ledger=@()}
        $copied=[Collections.Generic.List[string]]::new()
        function Copy-DriverDigest4([string]$Digest){$copied.Add($Digest)}
        $rows=@(
            New-MaintenanceRow4 'Cached driver' 'Recovery / review' (('A'*64)+'   /   PCI\VEN_8086&DEV_7A23   /   Intel 1.0.0.0   /   https://example.test/driver.zip')
            New-MaintenanceRow4 'Cached driver' 'Recovery / review' (('C'*65)+'   /   Malformed')
            New-MaintenanceRow4 'Cached driver' Available (('B'*64)+'   /   ACPI\INTC1085   /   Intel 2.0.0.0   /   Windows Driver Store')
        )
        foreach ($server in $false,$true){
            $ui.Server=$server;$copied.Clear()
            $parent=Panel $null
            Draw-DriverDesk4 $parent @{Hardware=@{Ok=$true;Rows=$rows;At=$now}}
            $items=$parent.Children[0].Child.Children
            $boxes=@($items|Where-Object {$_ -is [Windows.Controls.TextBox] -and $_.IsReadOnly})
            Require-Service4 ($boxes.Count -eq $rows.Count) 'cached details missing'
            for ($i=0;$i -lt $boxes.Count;$i++){
                $box=$boxes[$i];$box.SelectAll()
                Require-Service4 ($box.Focusable -and $box.TextWrapping -eq 'Wrap' -and $box.SelectedText -ceq $rows[$i].Detail) 'select full driver details'
                Require-Service4 ([Windows.Input.ApplicationCommands]::Copy.CanExecute($null,$box)) 'copy command disabled on selected driver details'
            }
            $buttons=@($items|Where-Object {$_ -is [Windows.Controls.WrapPanel]}|ForEach-Object {$_.Children})
            $copy=@($buttons|Where-Object Content -eq 'Copy SHA-256')
            $check=@($buttons|Where-Object Content -eq 'Check cached recovery ZIP')
            Require-Service4 ($copy.Count -eq 2 -and $check.Count -eq [int](!$server) -and ($server -or $check[0].Tag.Data -ceq ('A'*64))) 'cached ZIP actions'
            foreach ($i in 1,0,1){
                Require-Service4 ([Windows.Automation.AutomationProperties]::GetName($copy[$i]) -ceq 'Copy SHA-256') 'digest copy accessible label'
                $copy[$i].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
            }
            Require-Service4 (($copied -join ',') -ceq (('B'*64)+','+('A'*64)+','+('B'*64)) -and (FieldText driverHash) -ceq ('D'*64)) 'row digest copy changed approval or used wrong row'
        }
        'PASS selectable cached driver details and per-row SHA-256 copy on Client and Server with a mock clipboard'
    }
    $meta=[pscustomobject]@{Build=26300;Architecture='amd64';Hardware='PCI\VEN_10DE&DEV_2345';Class='Display';Version='2.3.4.5';Provider='Test'}
    $dev=[pscustomobject]@{Class='Display';State='Installed';Fault=$false;IDs=@($meta.Hardware);Provider='Test';Version='1.0.0.0'}
    $null=Test-DriverMatch4 $meta @($dev) 26300 -Upgrade
    Reject-Service4 {Test-DriverMatch4 $meta @($dev) 26000}
    Reject-Service4 {Test-DriverMatch4 $meta @($dev,$dev) 26300}
    $dev.Version='3.2.3.4';Reject-Service4 {Test-DriverMatch4 $meta @($dev) 26300 -Upgrade}
    $meta.Class='Net';$dev.Class='Net';$dev.Version='1.2.3.4';Reject-Service4 {Test-DriverMatch4 $meta @($dev) 26300 -Upgrade}
    $missing=[pscustomobject]@{Class='Unknown';Fault=$true;IDs=@($meta.Hardware);State='Error 28';Provider=''}
    $null=Get-DriverRecoveryMatch4 $meta @($missing) 26300
    Reject-Service4 {Test-DriverMatch4 $meta @($missing) 26300 -Upgrade}
    Reject-Service4 {Get-DriverRecoveryMatch4 $meta @($dev,$missing) 26300}
    Reject-Service4 {Get-DriverRecoveryMatch4 $meta @($missing) 26100}
    $missing.State='Error 10'
    Reject-Service4 {Get-DriverRecoveryMatch4 $meta @($missing) 26300}
    'PASS local recovery permits a single missing matching device without enabling a remote install'
    & {
        $full='PCI\VEN_8086&DEV_467F&SUBSYS_88821043&REV_00'
        $compatible='PCI\VEN_8086&DEV_467F'
        $raw=[pscustomobject]@{DeviceID='slot1';HardwareID=@($full);PNPClass=$null;Name='Controller';CompatibleID=@($compatible,'PCI\CC_0104');ConfigManagerErrorCode=28}
        $alias=[pscustomobject]@{DeviceID='slot2';HardwareID=@('ACPI\VEN_INTC&DEV_1085','ACPI\INTC1085');PNPClass=$null;Name='GPIO';ConfigManagerErrorCode=28}
        $devices=@(Get-MaintenanceDevices4 @($raw,$alias) @())
        $package=[pscustomobject]@{Hardware=$compatible;Class='SCSIAdapter';Build=26300;Architecture='amd64';Provider='Test';Version='2.3.4.5'}
        $chosen=Get-DriverRecoveryMatch4 $package $devices 26300
        Require-Service4 ($chosen.State -ceq 'Error 28' -and $chosen.IDs.Count -eq 1 -and $chosen.IDs[0] -ceq $full) 'compatible ID escaped into primary IDs'
        Reject-Service4 {Test-DriverMatch4 $package $devices 26300}
        Reject-Service4 {Test-DriverMatch4 $package $devices 26300 -Upgrade}
        Reject-Service4 {Get-DriverRecoveryMatch4 $package ($devices+@($chosen)) 26300}
        $entry=New-MaintenanceRow4 'Unknown' $chosen.State $chosen.Description
        $example=@{Hardware=@{Rows=@((New-MaintenanceRow4 'Operating system' Inventory 'Windows 11 Pro 10.0.26300'))}}
        $hint=Get-DriverHint4 $entry $example
        Require-Service4 ($hint.Hardware -ceq $full -and $hint.RecoveryID -ceq $compatible -and $hint.Build -eq '26300') 'incorrect inventory recovery ID'
        $raw.CompatibleID=@('PCI\CC_0104','PCI\VEN_10DE&DEV_467F')
        $absent=@(Get-MaintenanceDevices4 @($raw) @())
        Reject-Service4 {Get-DriverRecoveryMatch4 $package $absent 26300}
        $package.Hardware='PCI\CC_0104'
        Reject-Service4 {Get-DriverRecoveryMatch4 $package $absent 26300}
        $package.Hardware='ACPI\INTC1085';$package.Class='System'
        $gpio=Get-DriverRecoveryMatch4 $package $devices 26300
        Require-Service4 ($gpio.RecoveryID -ceq 'ACPI\INTC1085') 'ACPI alias not detected'
        $alias.HardwareID=@('ACPI\VEN_INTC&DEV_1085')
        Reject-Service4 {Get-DriverRecoveryMatch4 $package @(Get-MaintenanceDevices4 @($alias) @()) 26300}
        $package.Hardware=$compatible;$package.Class='System'
        $raw.CompatibleID=@($compatible);$raw.ConfigManagerErrorCode=0;$raw.PNPClass='System'
        $installed=@([pscustomobject]@{DeviceID='slot1';DriverProviderName='Test';DriverVersion='1.0.0.0';IsSigned=$true})
        $normal=@(Get-MaintenanceDevices4 @($raw) $installed)
        Reject-Service4 {Test-DriverMatch4 $package $normal 26300 -Upgrade}
        Reject-Service4 {Get-DriverRecoveryMatch4 $package $normal 26300}
        'PASS Windows compatible ID and ACPI recovery, exact hardware preserved, unreported and ambiguous matches refused'
    }
    foreach($file in '../file','D:/tmp.exe','tool.ps1','..','invalid\path','dir/NUL.txt','a/.tmp'){Reject-Service4 {Assert-PackageLeaf4 $file}}
    Test-VendorIdentity4 'NVIDIA App' 'NVIDIA Corporation' 'NVIDIA App Installer' '11.0.5.0'
    Test-VendorIdentity4 'Intel Driver & Support Assistant' 'Intel Corporation' 'Intel(R) Driver & Support Assistant' '25.1.1.1'
    Test-VendorIdentity4 'AMD Software Adrenalin' 'Advanced Micro Devices, Inc.' 'AMD Software Adrenalin Edition' '25.1.1.1'
    Test-VendorIdentity4 'AMD chipset' 'Advanced Micro Devices, Inc.' 'AMD Chipset Software' '7.1.1'
    # The 26.12.1 web installer uses the shorter AMD signer. Only whole approved names are valid.
    Test-VendorIdentity4 'AMD Software Adrenalin' 'Advanced Micro Devices' 'AMD Software Adrenalin Edition AMD Software Adrenalin Edition ' '26.12.1.0'
    Test-VendorIdentity4 'AMD chipset' 'Advanced Micro Devices' 'AMD Chipset Software' '7.1.1'
    foreach($publisher in 'Advanced Micro Devices Ltd','Advanced Micro Devices Inc','Advanced Micro Devices ','advanced micro devices','AMD','Other'){
        Reject-Service4 {Test-VendorIdentity4 'AMD Software Adrenalin' $publisher 'AMD Software Adrenalin Edition' '26.12.1.0'}
    }
    Reject-Service4 {Test-VendorIdentity4 'AMD Software Adrenalin' 'Advanced Micro Devices' 'AMD Software AMD Chipset Software' '26.12.1.0'}
    Reject-Service4 {Test-VendorIdentity4 'AMD chipset' 'Advanced Micro Devices' 'AMD Chipset Software AMD Radeon' '26.12.1.0'}
    Reject-Service4 {Test-VendorIdentity4 'AMD chipset' 'Advanced Micro Devices' 'AMD Software Adrenalin Edition' '26.12.1.0'}
    Reject-Service4 {Test-VendorIdentity4 'AMD Software Adrenalin' 'Advanced Micro Devices' 'AMD Software Adrenalin Edition Firmware' '26.12.1.0'}
    Reject-Service4 {Test-VendorIdentity4 'AMD Software Adrenalin' 'Advanced Micro Devices' 'AMD Software Adrenalin Edition' 'unversioned'}
    'PASS AMD installer signers are exact and graphics, chipset and firmware are distinct'
    Reject-Service4 {Test-VendorIdentity4 'NVIDIA App' 'Other' 'NVIDIA App' '11.1'}
    Reject-Service4 {Test-VendorIdentity4 'AMD chipset' 'Advanced Micro Devices, Inc.' 'AMD Chipset BIOS' '1.2'}
    Reject-Service4 {Test-VendorIdentity4 'Intel Driver & Support Assistant' 'Intel Corporation' 'Other program' '1.0'}
    Reject-Service4 {Get-InstallerSpec4 'Arbitrary app'}
    [IO.File]::WriteAllText("$fixture\fake.exe",'synthetic')
    Reject-Service4 {Confirm-VendorInstaller4 'NVIDIA App' "$fixture\fake.exe" (Get-FileHash "$fixture\fake.exe").Hash}
    'PASS installer identity, version, firmware exclusions and invalid certificate refusal'
    $direct="$fixture\source";$null=[IO.Directory]::CreateDirectory($direct)
    [IO.File]::WriteAllText("$direct\test.inf","[Version]`r`nClass=Display`r`nProvider=Test`r`nDriverVer=10/10/2025,2.3.4.5`r`nCatalogFile=test.cat`r`n[Models]`r`nTest=Driver,PCI\VEN_10DE&DEV_2345`r`n")
    [IO.File]::WriteAllText("$direct\test.cat",'fake')
    Reject-Service4 {Read-DriverInf4 "$direct\test.inf" $meta.Hardware}
    function Assert-DriverSignature4 {return 'Fixture signer'}
    function Assert-DriverMembers4 {}
    $zip=New-DriverArchive4 "$direct\test.inf" $meta.Hardware 'Test' 26300 'https://example.test/driver' "$fixture\test.zip"
    $loaded=Expand-DriverArchive4 $zip.Path "$fixture\out" $zip.SHA256
    Require-Service4 ($loaded.Version -ceq '2.3.4.5' -and $loaded.Class -eq 'Display') 'versioned package'
    Reject-Service4 {Expand-DriverArchive4 $zip.Path "$fixture\changed" ('A'*64)}
    'PASS driver package paths, untrusted signature, exact build, hardware match, downgrade, recovery and hash refusal'
    $state=@{External=$true;Present=$false;Value=$null;Path='Fixture';Name='Policy'}
    function Get-DriverPolicyState4 {return $state}
    function Test-Path([string]$LiteralPath,[string]$Path,[string]$PathType='Any'){
        if ($LiteralPath -eq 'Fixture'){return $true}
        if ($LiteralPath){return Microsoft.PowerShell.Management\Test-Path -LiteralPath $LiteralPath -PathType $PathType}
        return Microsoft.PowerShell.Management\Test-Path -Path $Path -PathType $PathType
    }
    function New-ItemProperty {$state.Present=$true;$state.Value=1}
    function Remove-ItemProperty {$state.Present=$false;$state.Value=$null}
    Reject-Service4 {Set-DriverPolicy4 $true}
    $state.External=$false
    $null=Set-DriverPolicy4 $true
    Require-Service4 ($state.Present -and $state.Value -eq 1) 'driver exclusion'
    $state.External=$true;Reject-Service4 {Set-DriverPolicy4 $false}
    $state.External=$false;$null=Set-DriverPolicy4 $false
    Require-Service4 (!$state.Present) 'previously absent driver policy not restored'
    'PASS policy ownership, external conflict, reversible driver exclusion'
} finally {
    if([IO.Path]::GetDirectoryName($fixture) -ne [IO.Path]::GetTempPath().TrimEnd('\') -or [IO.Path]::GetFileName($fixture) -notmatch '^servicing-[a-f0-9]{32}$'){throw 'Invalid fixture folder'}
    Remove-Item -LiteralPath $fixture -Recurse -Force
}
