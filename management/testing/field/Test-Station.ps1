#Requires -Version 5.1
# Only local fixtures and mocks. No calls to the installed station, OS setup or SSH service.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\..\Field\Station.ps1"
function Confirm-Fixture([bool]$Condition,[string]$Label) {
    if (!$Condition) {throw "FAIL $Label"}
    "PASS $Label"
}
function Confirm-Rejected([scriptblock]$Action,[string]$Reason) {
    try {$null=& $Action} catch {
        if ($_.Exception.Message -notlike "*$Reason*") {throw}
        "PASS rejected $Reason"
        return
    }
    throw "Accepted unexpected $Reason"
}
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$mock=[IO.Path]::Combine($temp,('field-seat-'+[guid]::NewGuid().ToString('N')))
$null=New-Item -ItemType Directory -Path $mock
try {
    $script:install=Join-Path $mock 'Installed'
    $folder=Join-Path $mock 'Station-Enrollment-20260101-120000'
    $null=New-Item -ItemType Directory -Path $script:install,$folder
    $menu="$PSScriptRoot\..\..\Station\12-Station.ps1"
    Assert-FieldFile $menu '5A4A8CA225F1AA07BFB579A1A0D1BFED9F3CBB13EE8873CD76654C1FEC9350C5'
    Confirm-Rejected {Assert-FieldFile $menu ('0'*64)} 'Unexpected station release'
    Confirm-Fixture ((Get-FieldDelayTool) -like '*Set-StationSshStartup.ps1') 'startup helper version'
    Confirm-Fixture ((Get-FieldCore) -like '*Station\12-Management.ps1') 'Field core version'
    Copy-Item -LiteralPath $menu -Destination $script:install
    $xml=@'
<unattend xmlns="urn:schemas-microsoft-com:unattend"><settings pass="specialize">
 <component name="Microsoft-Windows-Shell-Setup"><ComputerName>PC-01</ComputerName></component>
 <component name="Microsoft-Windows-Deployment"><RunSynchronous>
  <RunSynchronousCommand><Path>First</Path></RunSynchronousCommand>
  <RunSynchronousCommand><Path>\Setup\StationProvision.xml Set-LocalUser Administrator</Path></RunSynchronousCommand>
  <RunSynchronousCommand><Path>Remove-Item \Setup\StationProvision.xml</Path></RunSynchronousCommand>
 </RunSynchronous></component>
</settings></unattend>
'@
    $testAnswer=Join-Path $mock 'answer.xml'
    [IO.File]::WriteAllText($testAnswer,$xml)
    Assert-FieldAnswer $testAnswer PC-01
    Confirm-Rejected {Assert-FieldAnswer $testAnswer PC-02} 'Unexpected cached answer'
    [IO.File]::WriteAllText($testAnswer,$xml.Replace('</unattend>','<AdministratorPassword/></unattend>'))
    Confirm-Rejected {Assert-FieldAnswer $testAnswer PC-01} 'Unexpected cached answer'
    [IO.File]::WriteAllText($testAnswer,'<!DOCTYPE unattend>'+$xml)
    Confirm-Rejected {Assert-FieldAnswer $testAnswer PC-01} 'Could not safely read'

    $script:context=[pscustomobject]@{Seat='PC-01';Enrolled=$false;CachedAnswer=$false}
    $script:finished=$false
    function Get-FieldStation {return $script:context}
    function Get-FieldInstall {return $script:install}
    function Get-FieldCore {return "$script:install\12-Management.ps1"}
    function Get-NetTCPConnection {if ($script:busy) {[pscustomobject]@{State='Established';LocalPort=22}}}
    function Invoke-FieldNotifications($Seat,$Mode) {
        if ($Mode -eq 'Check') {$fake.Calls+='V';return}
        if ($Seat -cne 'PC-01' -or $Mode -cne 'Apply') {throw 'Unexpected notification request.'}
        $fake.Calls+='N'
    }
    function Test-FieldRemoteDesktopManaged {return $true}
    function Invoke-FieldRemoteDesktop($Seat,$Mode) {
        if($Seat -cne 'PC-01') {throw 'Unexpected RDP seat.'}
        if ($Mode -eq 'Check') {return}
        if ($Mode -eq 'Enable') {
            $fake.Calls+='R'
            if ($script:failOnce) {$script:failOnce=$false;throw 'RDP enable failed'}
        }
        elseif ($Mode -eq 'Disable') {$fake.Calls+='D'}
        else {throw 'Unexpected RDP action.'}
        if($script:failRdp){throw 'RDP failure'}
    }
    function Get-FieldDelayTool {return "$script:install\Delay.ps1"}
    function Test-FieldSignIn {return $script:finished}
    function Get-NetAdapter([switch]$Physical) {
        [pscustomobject]@{Status='Up';Name='Ethernet';InterfaceType=6;MacAddress='02-00-00-00-00-01';InterfaceIndex=1}
        [pscustomobject]@{Status='Up';Name='WiFi';InterfaceType=71;MacAddress='02-00-00-00-00-02';InterfaceIndex=2}
    }
    function Get-NetIPAddress {return [pscustomobject]@{IPAddress='10.1.1.11';SkipAsSource=$false}}
    function Read-Host {throw 'Unexpected console prompt'}
    function Remove-Item {throw 'No removal expected in these tests'}
    # Scripts run in child scopes. Keep all fixture state on a shared object.
    $fake=[pscustomobject]@{Calls='';Delay=$false;FailDelay=$false;Retry=$false;FailTask=$false}
    function Get-ScheduledTask {throw 'No real task inspection expected'}
    function Register-ScheduledTask {throw 'No real task registration expected'}
    function Unregister-ScheduledTask {throw 'No real task removal expected'}
    function Get-FieldSshRetry($Seat,$Fingerprint) {return $fake.Retry}
    function Set-FieldSshRetry($Seat,$Fingerprint) {
        if ($fake.FailTask) {throw 'Injected registration failure.'}
        if ($Seat -cne 'PC-01' -or $Fingerprint -cne 'fake-station') {throw 'Wrong task identity'}
        $fake.Retry=$true
    }
    function Remove-FieldSshRetry($Seat,$Fingerprint) {$fake.Retry=$false}
    foreach ($name in '12-Player.ps1','12-Actions.ps1') {
        [IO.File]::WriteAllText((Join-Path $script:install $name),"throw 'Unexpected player operation'")
    }
    [IO.File]::WriteAllText("$script:install\Test-StationBoot.ps1",'param($Seat) $fake.Calls+="B"')
    [IO.File]::WriteAllText("$script:install\10-Accounts.ps1",'param([switch]$Finish,[switch]$Check) if($Finish){$fake.Calls+="F"}elseif($Check){$fake.Calls+="C"}')
    [IO.File]::WriteAllText("$script:install\Delay.ps1",@'
param($Seat,$Mode,[switch]$Field)
if (!$Field) {throw 'Expected Field verifier'}
if ($Mode -eq 'Apply') {$fake.Calls+='A'; if (!$fake.FailDelay) {$fake.Delay=$true}}
elseif ($Mode -eq 'Restore') {$fake.Calls+='O';$fake.Delay=$false}
elseif ($Mode -ne 'Inspect') {throw 'Unexpected mode'}
if ($fake.FailDelay) {throw 'Delay not enabled'}
if (!$fake.Delay) {"PASS $Seat uses ordinary automatic SSH startup.";return}
"PASS $Seat has delayed automatic SSH startup."
'@)
    [IO.File]::WriteAllText("$script:install\12-Management.ps1",@'
param($Mode,$ExpectedFingerprint,$InterfaceAlias,$PublicKeyPath,$OperatorIP,$ServerEndpoint,$OperatorWifiIP)
if ($Mode -eq 'Preview') {return}
if ($Mode -eq 'Withdraw') {$fake.Calls+='W';'PASS Withdraw. Completed.';return}
[IO.File]::WriteAllText("$PSScriptRoot\ManagementState.json",(@{OperatorWifiIP=$OperatorWifiIP} | ConvertTo-Json))
if ($Mode -eq 'UpdateOperator') {$fake.Calls+='U';return}
if ($Mode -ne 'Enroll' -or $InterfaceAlias -ne 'Ethernet' -or !$ExpectedFingerprint -or !$PublicKeyPath) {throw 'Unexpected station action'}
$fake.Calls+='E'
$record=[ordered]@{
    Host='PC-01';Address='10.1.1.11';Mac='02-00-00-00-00-01';Admin='administrator';HostKey='fixture-only'
    Fingerprint='fake-station';OperatorIP=$OperatorIP;Other='omit this field'
}
[IO.File]::WriteAllText("$PSScriptRoot\StationIdentity.json",($record | ConvertTo-Json))
'@)
    $null=Initialize-FieldStation PC-01
    $script:finished=$true
    $null=Initialize-FieldStation PC-01
    Confirm-Fixture ($fake.Calls -ceq 'FCBNCBN') 'finish once and apply player settings on repeat'
    $script:context.CachedAnswer=$true
    Confirm-Rejected {Initialize-FieldStation PC-01} 'Confirm cleanup'
    $script:context.CachedAnswer=$false
    $fake.Calls=''
    $blob=[Convert]::FromBase64String('AAAAC3NzaC1lZDI1NTE5AAAAIA==')+[byte[]](1..32)
    [IO.File]::WriteAllText("$folder\operator_ed25519.pub",'ssh-ed25519 '+[Convert]::ToBase64String($blob))
    $ini="OperatorIP=10.1.1.10" + [Environment]::NewLine + 'ServerEndpoint='
    [IO.File]::WriteAllText("$folder\Event.ini",$ini)
    $data=Get-FieldMaterial $folder
    Confirm-Fixture ($data.OperatorWifiIP -ceq '') 'legacy event uses only primary'
    foreach ($bad in 'OperatorWifiIP=10.1.1.10','OperatorWifiIP=10.1.1.0','OperatorWifiIP=8.8.8.8',
        'OperatorWifiIP=10.1.1.20/24','OperatorWifiIP=','OperatorIP=10.1.1.20',
        ('OperatorWifiIP=10.1.1.20'+[Environment]::NewLine+'OperatorWifiIP=10.1.1.21')) {
        [IO.File]::WriteAllText("$folder\Event.ini",$ini+[Environment]::NewLine+$bad)
        $blocked=$false
        try {$null=Get-FieldMaterial $folder} catch {$blocked=$true}
        Confirm-Fixture $blocked 'invalid second address blocked'
    }
    [IO.File]::WriteAllText("$folder\Event.ini",$ini)
    $wired=@(Get-FieldAdapters)
    Confirm-Fixture ($wired.Count -eq 1 -and $wired[0].Alias -ceq 'Ethernet') 'only wired adapter'
    $params=@{
        Seat='PC-01';Folder=$folder;Alias='Ethernet';Mac=$wired[0].Mac;Address=$wired[0].Address
        OperatorIP=$data.OperatorIP;ServerEndpoint='';ExpectedFingerprint=$data.Fingerprint
    }
    $params.Seat='PC-02'
    Confirm-Rejected {Register-FieldStation @params} 'physical seat'
    $params.Seat='PC-01'
    $params.Mac='02-00-00-00-00-10'
    Confirm-Rejected {Register-FieldStation @params} 'Wired adapter changed'
    $params.Mac=$wired[0].Mac
    [IO.File]::WriteAllText("$folder\Event.ini",$ini.Replace('10.1.1.10','10.1.1.12'))
    Confirm-Rejected {Register-FieldStation @params} 'Event details changed'
    [IO.File]::WriteAllText("$folder\Event.ini",$ini)
    $params.ExpectedFingerprint='wrong'
    Confirm-Rejected {Register-FieldStation @params} 'Event details changed'
    Confirm-Fixture ($fake.Calls -notmatch 'E|A') 'no changes before successful checks'
    $params.ExpectedFingerprint=$data.Fingerprint
    [IO.File]::WriteAllText("$folder\Event.ini",$ini+[Environment]::NewLine+'OperatorWifiIP=10.1.1.20')
    Confirm-Rejected {Register-FieldStation @params} 'Event details changed'
    $params.OperatorWifiIP='10.1.1.20'
    Confirm-Fixture ((Get-FieldMaterial $folder).OperatorWifiIP -ceq '10.1.1.20') 'extended event file'
    $fake.Calls=''
    $fake.FailDelay=$true
    Confirm-Rejected {Register-FieldStation @params} 'Enrollment completed'
    $script:context.Enrolled=$true
    Confirm-Rejected {Register-FieldStation @params} 'Already enrolled'
    Confirm-Rejected {Test-FieldStation PC-01} 'Delay not enabled'
    $fake.FailDelay=$false
    Confirm-Rejected {Export-FieldIdentity $folder ([pscustomobject]@{Host='..\other'})} 'Invalid public seat label'
    $verified=Test-FieldStation PC-01 -RepairDelay -OutputFolder $folder
    Confirm-Fixture ($fake.Delay -and $verified.Fingerprint -ceq 'fake-station' -and !$verified.ExportError) 'repair delay and export'
    $outFile=Join-Path $folder 'PC-01.json'
    $raw=[IO.File]::ReadAllText($outFile)
    Confirm-Fixture ($raw -notmatch 'omit this field' -and $verified.ExportPath -eq $outFile) 'export public fields only'
    $retry=Test-FieldStation PC-01 -OutputFolder $folder
    Confirm-Fixture (!$retry.ExportError -and $retry.ExportPath -eq $outFile) 'identical export accepted'
    Confirm-Rejected {Test-FieldStation PC-01 -AutomaticSsh -RepairDelay} 'Choose one'
    $fake.FailTask=$true
    Confirm-Rejected {Test-FieldStation PC-01 -AutomaticSsh} 'Delayed startup is active'
    Confirm-Fixture ($fake.Delay -and !$fake.Retry) 'fall back if retry registration fails'
    $fake.FailTask=$false
    $normal=Test-FieldStation PC-01 -AutomaticSsh
    Confirm-Fixture (!$fake.Delay -and $fake.Retry -and $normal.SshStartup -ceq 'Automatic') 'enable automatic and boot retry'
    $before=$fake.Calls
    $normal=Test-FieldStation PC-01 -OutputFolder $folder
    Confirm-Fixture ($fake.Calls -ceq ($before+'B') -and $normal.ExportPath -eq $outFile -and $normal.SshStartup -ceq 'Automatic') 'read-only automatic verification and export'
    $fake.Retry=$false
    Confirm-Rejected {Test-FieldStation PC-01} 'Missing SSH boot retry'
    $null=Test-FieldStation PC-01 -AutomaticSsh
    $delayed=Test-FieldStation PC-01 -RepairDelay
    Confirm-Fixture ($fake.Delay -and !$fake.Retry -and $delayed.SshStartup -ceq 'Delayed automatic') 'opt back into delayed and remove retry'
    [IO.File]::WriteAllText($outFile,'existing')
    $retry=Test-FieldStation PC-01 -OutputFolder $folder
    Confirm-Fixture ($retry.ExportError -and !$retry.ExportPath -and [IO.File]::ReadAllText($outFile) -ceq 'existing') 'no overwrite on conflict'
    $different=[pscustomobject]@{Address='10.1.1.12';Mac=$wired[0].Mac}
    Confirm-Rejected {Complete-FieldEnrollment PC-01 $mock -ExpectedAdapter $different} 'Wired adapter changed during enrollment'
    Confirm-Fixture (!(Test-Path -LiteralPath (Join-Path $mock 'PC-01.json'))) 'adapter change blocks export'
    Confirm-Rejected {Unregister-FieldStation PC-02} 'Expected this enrolled seat'
    $update=@{Seat='PC-01';OperatorIP='10.1.1.10';Previous='10.1.1.20';Address='';Fingerprint='fake-station'}
    $script:busy=$true
    Confirm-Rejected {Set-FieldStationWifi @update} 'Close RDP'
    $script:busy=$false
    $script:failOnce=$true
    Confirm-Rejected {Set-FieldStationWifi @update} 'Restored the prior'
    $result=Set-FieldStationWifi @update
    Confirm-Fixture (!$result.OperatorWifiIP -and $result.Fingerprint -ceq 'fake-station') 'remove extra source without rotating identity'
    Confirm-Rejected {Set-FieldStationWifi @update} 'Enrollment changed'
    $update.Previous=''
    $update.Address='10.1.1.11'
    Confirm-Rejected {Set-FieldStationWifi @update} 'separate reserved'
    $update.Address='10.1.1.20'
    Confirm-Fixture ((Set-FieldStationWifi @update).OperatorWifiIP -ceq '10.1.1.20') 'add Wi-Fi to an existing enrollment'
    $script:failRdp=$true
    Confirm-Rejected {Unregister-FieldStation PC-01} 'RDP failure'
    Confirm-Fixture ($fake.Calls.EndsWith('D')) 'RDP cleanup failure retains enrollment for repair'
    $script:failRdp=$false
    $null=Unregister-FieldStation PC-01
    Confirm-Fixture ($fake.Calls.EndsWith('DW')) 'RDP closes before SSH withdrawal'
    $script:context.Enrolled=$false
    $fake.Calls=''
    $new=Register-FieldStation @params -OutputFolder $mock
    Confirm-Fixture ($fake.Calls -ceq 'BEAR' -and !$new.ExportError -and $new.Seat -ceq 'PC-01') 'enroll, delayed startup, export and RDP'
    $fake.Calls=''
    $auto=Register-FieldStation @params -OutputFolder $mock -AutomaticSsh
    Confirm-Fixture ($fake.Calls -ceq 'BEOR' -and $fake.Retry -and !$fake.Delay -and $auto.SshStartup -ceq 'Automatic' -and !$auto.ExportError) 'Studio enrolls with automatic startup and boot retry'
    function Get-FieldDiagnostics { $fake.Calls+='G';[pscustomobject]@{Check='Fixtures';Status='REVIEW';Detail='Sample'} }
    function Register-FieldStation {
        $fake.Calls+='E';$script:context.Enrolled=$true
        [pscustomobject]@{Fingerprint='fake-station';ExportPath='PC-01.json'}
    }
    $script:context.Enrolled=$false
    $fake.Calls=''
    $params.ExpectedFingerprint='wrong'
    Confirm-Rejected {Invoke-FieldCommission -Enrollment $params} 'Public event settings changed'
    Confirm-Fixture (!$fake.Calls) 'combined setup rejects changed material before initialization'
    $params.ExpectedFingerprint=$data.Fingerprint
    $combined=Invoke-FieldCommission -Enrollment $params
    Confirm-Fixture ($fake.Calls -ceq 'CBNVEBG' -and $combined.Diagnostics[0].Status -ceq 'REVIEW') 'commission combines verification and diagnostics'
} finally {
    $dir=Get-Item -LiteralPath $mock -Force
    if ($dir.FullName -cne $mock -or $dir.Name -notmatch '^field-seat-[a-f0-9]{32}$' -or
        ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected test folder. Cleanup skipped.'}
    Microsoft.PowerShell.Management\Remove-Item -LiteralPath $dir.FullName -Recurse -Force
}
