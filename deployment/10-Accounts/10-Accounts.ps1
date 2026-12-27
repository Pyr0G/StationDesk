#Requires -Version 5.1
<#
.SYNOPSIS
Stage the two local accounts for a freshly applied, generalized Windows 11 Pro PL image.
.DESCRIPTION
No password argument. Run from 64-bit Windows PowerShell in WinPE before first boot.
The target must already contain the standard User and built-in Administrator profiles.
-Finish configures local sign-in when elevated as Administrator from the User desktop.
-Check is read-only and can also run on the deployed computer.
.EXAMPLE
.\10-Accounts.ps1 -WindowsDrive W: -ComputerName PC-06
.EXAMPLE
.\10-Accounts.ps1 -Check
#>
[CmdletBinding(DefaultParameterSetName='Inspect')]
param(
    [Parameter(Mandatory,ParameterSetName='Install')]
    [ValidatePattern('^[A-Za-z]:$')][string]$WindowsDrive,
    [Parameter(ParameterSetName='Install')]
    [Parameter(ParameterSetName='Inspect')]
    [ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$ComputerName,
    [Parameter(Mandatory,ParameterSetName='Finish')][switch]$Finish,
    [Parameter(Mandatory,ParameterSetName='Check')][switch]$Check,
    [Parameter(ParameterSetName='Inspect')][switch]$Preview
)
$ErrorActionPreference='Stop'

function Test-AccountState {
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $accounts=@(Get-LocalUser)
    $admin=@($accounts | Where-Object { $_.SID.Value.EndsWith('-500') })
    $player=@($accounts | Where-Object Name -eq 'User')
    if ($admin.Count -ne 1 -or $player.Count -ne 1) {throw 'Expected User and the built-in Administrator.'}
    $admin=$admin[0]
    $player=$player[0]
    $win=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name AutoAdminLogon,DefaultUserName
    $local=Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' LimitBlankPasswordUse
    $state=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState
    $other=@($accounts | Where-Object { $_.Enabled -and $_.SID.Value -notin @($admin.SID.Value,$player.SID.Value) })
    $elevated=([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $tests=[ordered]@{
        'Windows setup complete'=($state -eq 'IMAGE_STATE_COMPLETE')
        'Only intended accounts enabled'=($admin.Enabled -and $player.Enabled -and $other.Count -eq 0)
        'Built-in Administrator enabled'=($admin.Name -eq 'Administrator' -and $admin.Enabled)
        'Administrator password timestamp present'=($null -ne $admin.PasswordLastSet)
        'User is the automatic sign-in target'=($win.AutoAdminLogon -eq '1' -and $win.DefaultUserName -eq 'User')
        'Blank passwords restricted to local console'=($local -eq 1)
    }
    if (!$elevated) {
        Write-Output 'Partial check only. Run -Check again in elevated Windows PowerShell for group membership and the cached answer.'
    }
    if ($id.User -eq $player.SID) {
        $tests['Session has no active Administrators group']=($id.Groups.Value -notcontains 'S-1-5-32-544')
    }
    if ($elevated) {
        $members=@((Get-LocalGroupMember -SID 'S-1-5-32-544').SID.Value)
        $tests['Administrator is a member of Administrators']=($admin.SID.Value -in $members)
        $tests['User is outside Administrators']=($player.SID.Value -notin $members)
        $tests['Temporary deployment password file removed']=!(Test-Path -LiteralPath (Join-Path $env:SystemRoot 'Setup\StationProvision.xml'))
        $file=Join-Path $env:SystemRoot 'Panther\unattend.xml'
        if (Test-Path -LiteralPath $file) {
            try {
                $cached=[xml]::new()
                $cached.XmlResolver=$null
                $cached.Load($file)
                $nodes=@($cached.SelectNodes("//*[local-name()='AdministratorPassword']/*[local-name()='Value']"))
                $tests['No populated Administrator password in cached answer']=(@($nodes|Where-Object { $_.InnerText -notin @('','*SENSITIVE*DATA*DELETED*') }).Count -eq 0)
            } catch {throw 'Unable to verify cached file safely. Inspect as Administrator in private.'}
        }
    }
    Write-Output ("Session: {0}. Elevated: {1}" -f $id.Name,$elevated)
    foreach($test in $tests.GetEnumerator()){
        $result=if($test.Value){'PASS'}else{'REVIEW'}
        Write-Output ("[{0}] {1}" -f $result,$test.Key)
    }
    if ($tests.Values -contains $false) {throw 'Account verification needs attention. Keep this PC out of service.'}
    Write-Output 'Also verify passwordless cold boot and approve a UAC prompt with the event password.'
}

function New-ProtectedInput([string]$PasswordText) {
    if ([string]::IsNullOrWhiteSpace($PasswordText) -or $PasswordText.Length -gt 127 -or
        $PasswordText -match '[\x00-\x1F]' -or $PasswordText -cne $PasswordText.Trim()) {
        throw 'Use a nonblank password without leading or trailing spaces or control characters (maximum 127 characters).'
    }
    $document=[xml]::new()
    $document.XmlResolver=$null
    $document.LoadXml('<Provision><Value /></Provision>')
    $document.DocumentElement.FirstChild.InnerText=$PasswordText
    return $document
}

function New-EventAnswer {
    param([Parameter(Mandatory)][ValidatePattern('^PC-(0[1-9]|1[0-5])\z')][string]$SeatName)
    $SeatName=$SeatName.ToUpperInvariant()
    # The existing local User has a blank password. Omit the Password element.
    # An explicit empty Value caused the first local logon to fail in the pilot.
    $source=@'
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>SEAT</ComputerName>
      <TimeZone>Central European Standard Time</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Description>Check the built-in Administrator identity</Description>
          <Path>powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop';if(!(Get-LocalUser Administrator).SID.Value.EndsWith('-500')){throw 'Wrong identity'}"</Path>
        </RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add">
          <Order>2</Order>
          <Description>Set the private event password</Description>
          <Path>powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop';$p=$env:windir+'\Setup\StationProvision.xml';Set-LocalUser Administrator -Password (ConvertTo-SecureString ([xml][IO.File]::ReadAllText($p)).Provision.Value -AsPlainText -Force)"</Path>
        </RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add">
          <Order>3</Order>
          <Description>Remove the temporary password file and enable Administrator</Description>
          <Path>powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop';Remove-Item -LiteralPath ($env:windir+'\Setup\StationProvision.xml') -Force;Enable-LocalUser Administrator"</Path>
        </RunSynchronousCommand>
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>0415:00000415</InputLocale>
      <SystemLocale>pl-PL</SystemLocale>
      <UILanguage>pl-PL</UILanguage>
      <UserLocale>pl-PL</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <AutoLogon>
        <Domain>SEAT</Domain>
        <Enabled>true</Enabled>
        <LogonCount>9999</LogonCount>
        <Username>User</Username>
      </AutoLogon>
      <OOBE>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
    </component>
  </settings>
</unattend>
'@
    $doc=[xml]::new()
    $doc.XmlResolver=$null
    $doc.LoadXml($source)
    $doc.unattend.settings[0].component[0].ComputerName=$SeatName
    $logon=$doc.unattend.settings[1].component[1].AutoLogon
    $logon.Domain=$SeatName
    if ($logon.Username -cne 'User' -or $logon.Domain -cne $SeatName -or
        $doc.unattend.settings[0].component[0].ComputerName -cne $SeatName -or
        $logon.SelectSingleNode("*[local-name()='Password']")) {throw 'Invalid template.'}
    $steps=@($doc.unattend.settings[0].component[1].RunSynchronous.RunSynchronousCommand)
    if($steps.Count -ne 3){throw 'Missing setup commands.'}
    foreach($step in $steps){
        if($step.Path.Length -gt 259 -or $step.Path -notmatch '-Command "(.+)"$'){throw 'Invalid setup command length or format.'}
        $null=[scriptblock]::Create($Matches[1])
    }
    return $doc
}

function Save-PrivateAnswer([xml]$Document,[string]$Path) {
    # Install the file with the final ACL from the first byte. Never overwrite an existing answer.
    $acl=[System.Security.AccessControl.FileSecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    foreach($sid in 'S-1-5-18','S-1-5-32-544'){
        $account=[Security.Principal.SecurityIdentifier]::new($sid)
        $rule=[System.Security.AccessControl.FileSystemAccessRule]::new($account,'FullControl','Allow')
        $acl.AddAccessRule($rule)
    }
    $out=$null
    try {
        $out=[IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,
            [IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough,$acl)
        $Document.Save($out)
        $out.Flush()
    } finally {if($out){$out.Dispose()}}
    $copy=[xml]::new()
    $copy.XmlResolver=$null
    $copy.Load($Path)
    if($copy.DocumentElement.OuterXml -cne $Document.DocumentElement.OuterXml){throw 'Answer verification failed.'}
    $permissions=[IO.File]::GetAccessControl($Path)
    $rules=$permissions.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    if(!$permissions.AreAccessRulesProtected -or $rules.Count -ne 2 -or
        @($rules|Where-Object {$_.IdentityReference.Value -notin 'S-1-5-18','S-1-5-32-544'}).Count -ne 0){
        throw 'File permissions did not verify.'
    }
}

function Complete-StationSignIn {
    # Intended only for the operator's final step, launched with UAC from the local User desktop.
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $pc=Get-CimInstance Win32_ComputerSystem
    $player=Get-LocalUser -Name User
    $admin=Get-LocalUser -Name Administrator
    $identity=([Security.Principal.WindowsPrincipal]::new($id))
    if(!$id.User.Value.EndsWith('-500') -or !$identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
       $id.User.Value -ne $admin.SID.Value -or !$admin.Enabled -or !$admin.PasswordLastSet){
        throw 'Elevate from User with the built-in Administrator and its event password.'
    }
    if ($pc.PartOfDomain -or $pc.UserName -ne ($env:COMPUTERNAME+'\User') -or !$player.Enabled -or
        @((Get-LocalGroupMember -SID 'S-1-5-32-544').SID.Value) -contains $player.SID.Value -or
        @(Get-LocalUser | Where-Object Enabled).Count -ne 2 -or
        (Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' LimitBlankPasswordUse) -ne 1 -or
        (Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState) -ne 'IMAGE_STATE_COMPLETE' -or
        (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'Setup\StationProvision.xml'))){
        throw 'Expected a completed, standalone two-account deployment with User at the console.'
    }
    $key='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $win=Get-Item -LiteralPath $key
    if($win.GetValue('DefaultUserName') -ne 'User' -or $win.GetValue('DefaultPassword','') -ne ''){
        throw 'Existing sign-in configuration differs. Stopped without overwriting credentials.'
    }
    Set-ItemProperty -LiteralPath $key -Name AutoAdminLogon -Type String -Value '0'
    Set-ItemProperty -LiteralPath $key -Name DefaultDomainName -Type String -Value $env:COMPUTERNAME
    Set-ItemProperty -LiteralPath $key -Name DefaultUserName -Type String -Value 'User'
    Set-ItemProperty -LiteralPath $key -Name DefaultPassword -Type String -Value ''
    Set-ItemProperty -LiteralPath $key -Name AutoAdminLogon -Type String -Value '1'
    Write-Output 'Local console automatic sign-in set for User. Check a full shutdown and power-on.'
}

if ($Finish) {Complete-StationSignIn;Test-AccountState;return}
if ($Check) {Test-AccountState;return}
if ($PSCmdlet.ParameterSetName -eq 'Inspect') {
    $sample=if($ComputerName){$ComputerName}else{'PC-01'}
    $doc=New-EventAnswer -SeatName $sample
    Write-Output ('Preview only. No files written. Example local sign-in '+$doc.unattend.settings[1].component[1].AutoLogon.Domain+'\User')
    Write-Output 'Administrator receives a password during setup. Use -WindowsDrive W: in WinPE, or -Check after startup.'
    return
}
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
    !(Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -or
    ![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) {
    throw 'Use 64-bit Windows PowerShell 5.1 in WinPE running as SYSTEM. No changes were made.'
}
$drive=$WindowsDrive.ToUpperInvariant()
if ($drive -eq $env:SystemDrive -or $drive -eq 'X:'){throw 'The target must be an offline Windows volume.'}
$disk=[IO.DriveInfo]::new($drive+'\')
if ($disk.DriveType -ne 'Fixed' -or $disk.DriveFormat -ne 'NTFS'){throw 'Select a local fixed NTFS target.'}
foreach($item in 'Windows','Windows\Panther','Windows\Setup','Windows\Setup\State','Windows\Setup\State\State.ini','Windows\System32\Config\SYSTEM','Users','Users\User','Users\Administrator','Users\User\NTUSER.DAT','Users\Administrator\NTUSER.DAT'){
    $entry=Get-Item -LiteralPath ($drive+'\'+$item) -Force
    if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in the target.'}
}
$stateFile=$drive+'\Windows\Setup\State\State.ini'
$stateLines=@([IO.File]::ReadAllLines($stateFile) | Where-Object { $_ -match '^\s*ImageState\s*=' })
if ($stateLines.Count -ne 1 -or $stateLines[0] -notmatch '^\s*ImageState\s*=\s*("IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE"|IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE)\s*$'){
    throw 'Only a newly generalized and sealed OOBE image is supported. No password was requested.'
}
$panther=$drive+'\Windows\Panther'
foreach($folder in $panther,($panther+'\Unattend'),($drive+'\Windows\System32\Sysprep'),($drive+'\')){
    foreach($name in 'Unattend.xml','Autounattend.xml'){
        if(Test-Path -LiteralPath (Join-Path $folder $name)){throw 'An answer file exists on the target. Review the image before staging. Nothing was overwritten.'}
    }
}
$path=Join-Path $panther 'unattend.xml'
$inputPath=$drive+'\Windows\Setup\StationProvision.xml'
if(Test-Path -LiteralPath $inputPath){throw 'A previous provisioning file is present. Stop and review the offline target.'}
if (!$ComputerName) { $ComputerName=(Read-Host 'Final seat name from PC-01 through PC-15').Trim() }
$answer=New-EventAnswer -SeatName $ComputerName
$seat=$answer.unattend.settings[0].component[0].ComputerName
Write-Output ("Offline target {0} ({1}). Local sign-in {2}\User." -f $drive,$disk.VolumeLabel,$seat)
if ((Read-Host "Confirm this unused physical label by typing $seat").Trim() -cne $seat) {throw 'Seat confirmation failed. Nothing written.'}
$first=$second=$plain=$repeat=$privateData=$null
try {
    $first=Read-Host 'Event Administrator password' -AsSecureString
    $second=Read-Host 'Confirm event Administrator password' -AsSecureString
    $plain=[Net.NetworkCredential]::new('Administrator',$first).Password
    $repeat=[Net.NetworkCredential]::new('Administrator',$second).Password
    if (![string]::Equals($plain,$repeat,[StringComparison]::Ordinal)) {throw 'Passwords differ. Nothing written.'}
    $privateData=New-ProtectedInput $plain
    try {
        Save-PrivateAnswer $answer $path
        Save-PrivateAnswer $privateData $inputPath
    } catch {throw 'Staging failed. Do not boot. Check Windows\Setup\StationProvision.xml for sensitive data. Reapply the clean image if needed.'}
    Write-Output 'Staged and verified. Keep the disk under administrator control until setup and the account checks finish.'
} finally {
    if ($first){$first.Dispose()}
    if ($second){$second.Dispose()}
    $plain=$repeat=$privateData=$null
}
