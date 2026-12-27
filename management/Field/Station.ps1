#Requires -Version 5.1
# Dot-source on the local console. No automatic changes on load.
# Stage 16 installed files are pinned separately from scripts on the operator kit.
. "$PSScriptRoot\Chrome.ps1"
. "$PSScriptRoot\Notifications.ps1"
. "$PSScriptRoot\RemoteDesktop.ps1"
. "$PSScriptRoot\Diagnostics.ps1"
function Assert-FieldFile([string]$Path,[string]$Hash) {
    $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256 -ErrorAction Stop).Hash -cne $Hash) {
        throw "Unexpected station release file. Check $($item.Name)."
    }
}

function Get-FieldInstall {
    $dir='C:\Program Files\Station Maintenance'
    foreach ($path in 'C:\Program Files',$dir) {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected maintenance path.'}
    }
    Assert-FieldFile "$dir\Test-StationBoot.ps1" 'E4772D5326F972FF56356CFDFC161A6AD55949491CB61A19E39FE2831B82E68E'
    return $dir
}

function Assert-FieldConsole([string]$Seat,[switch]$Player) {
    $ErrorActionPreference='Stop'
    if ($Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or [Environment]::MachineName -cne $Seat -or ![Environment]::UserInteractive -or
        $env:COMPUTERNAME -cne $Seat -or $env:SSH_CONNECTION -or $PSSenderInfo -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
        $env:SystemRoot -ine 'C:\Windows' -or (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
        throw 'Use local x64 Windows PowerShell 5.1 on the named Windows station.'
    }
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    $elevated=([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($Player) {
        if ($elevated -or $id.Name -ine "$Seat\User") {throw 'Run the player check as the standard User.'}
    } elseif (!$elevated -or !$id.User.Value.EndsWith('-500')) {
        throw 'Run as the built-in Administrator from the User desktop.'
    }
    $pc=Get-CimInstance Win32_ComputerSystem
    if ($pc.Name -ine $Seat -or $pc.PartOfDomain -or $pc.UserName -ine "$Seat\User") {
        throw 'Expected the named standalone computer with the local User desktop open.'
    }
}

function Get-FieldStation {
    $ErrorActionPreference='Stop'
    $seat=[Environment]::MachineName
    Assert-FieldConsole $seat
    $dir=Get-FieldInstall
    # Match the in-image Stage 13 hashes. The WinPE copy of 10-Accounts.ps1 is different.
    Assert-FieldFile "$dir\10-Accounts.ps1" '3F3AC341A06D5C742E57ECBE2421F3BD844E85C3050AA416DB117B8013DFAD55'
    Assert-FieldFile "$dir\11-Restrictions.ps1" 'C8B7326F9CA89D6920B8DAC21F5D017CBA96C26AC73BFB49D374A7DDD5EB1F4C'
    Assert-FieldFile "$dir\12-Management.ps1" 'CA16E2A8909401D7F4DD07C898EA4389B1A8FC4EFAC7CC3062A1E3B1470396F8'
    Assert-FieldFile "$dir\12-Actions.ps1" 'BB095B4930B37D25C757AC86544EA7F84B2345D5D28E62569B05A2D7C5297E8D'
    Assert-FieldFile "$dir\12-Player.ps1" '24E1B7AF0DE7DAA471D539FC5E9FCF4897423D7EF42F549B755B9EF0D9786B7D'
    Assert-FieldFile "$dir\12-Station.ps1" '5A4A8CA225F1AA07BFB579A1A0D1BFED9F3CBB13EE8873CD76654C1FEC9350C5'
    [pscustomobject]@{
        Seat=$seat
        Enrolled=(Test-Path -LiteralPath "$dir\ManagementState.json")
        CachedAnswer=(Test-Path -LiteralPath 'C:\Windows\Panther\unattend.xml')
    }
}

function Test-FieldPlayer([string]$Seat) {
    $ErrorActionPreference='Stop'
    Assert-FieldConsole $Seat -Player
    $dir=Get-FieldInstall
    $null=& "$dir\Test-StationBoot.ps1" -Seat $Seat
    "PASS $Seat player session, settings and power checks."
}

function Stop-FieldPlayer([string]$Seat) {
    $ErrorActionPreference='Stop'
    $null=Test-FieldPlayer $Seat
    & "$env:SystemRoot\System32\shutdown.exe" /s /t 0
    if ($LASTEXITCODE -ne 0) {throw 'Windows could not shut down. Check for open applications.'}
}

function Assert-FieldAnswer([string]$Path,[string]$Seat) {
    # Never include answer contents or XML parse errors in operator messages.
    try {
        $file=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($file.Length -gt 128KB -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            ($file.Directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected answer path.'}
        $settings=[Xml.XmlReaderSettings]::new()
        $settings.DtdProcessing='Prohibit'
        $settings.XmlResolver=$null
        $reader=[Xml.XmlReader]::Create($file.FullName,$settings)
        $doc=[Xml.XmlDocument]::new()
        $doc.XmlResolver=$null
        try {$doc.Load($reader)} finally {$reader.Dispose()}
    } catch {throw 'Could not safely read the cached answer. Review it locally.'}
    $ns=[Xml.XmlNamespaceManager]::new($doc.NameTable)
    $ns.AddNamespace('u','urn:schemas-microsoft-com:unattend')
    $special="/u:unattend/u:settings[@pass='specialize']/u:component"
    $names=$doc.SelectNodes("$special[@name='Microsoft-Windows-Shell-Setup']/u:ComputerName",$ns)
    $commands=$doc.SelectNodes("$special[@name='Microsoft-Windows-Deployment']/u:RunSynchronous/u:RunSynchronousCommand/u:Path",$ns)
    if ($names.Count -ne 1 -or $names[0].InnerText -cne $Seat -or $commands.Count -ne 3 -or
        $doc.SelectNodes("//*[local-name()='ComputerName']").Count -ne 1 -or
        !$commands[1].InnerText.Contains('\Setup\StationProvision.xml') -or !$commands[1].InnerText.Contains('Set-LocalUser Administrator') -or
        !$commands[2].InnerText.Contains('\Setup\StationProvision.xml') -or !$commands[2].InnerText.Contains('Remove-Item') -or
        $doc.SelectSingleNode("//*[local-name()='AdministratorPassword' or local-name()='Password' or local-name()='Credentials']")) {
        throw 'Unexpected cached answer. Keep it in place for local administrator review.'
    }
}

function Test-FieldSignIn([string]$Seat) {
    $win=Get-Item -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction Stop
    return ($win.GetValue('AutoAdminLogon') -eq '1' -and $win.GetValue('DefaultDomainName') -eq $Seat -and
        $win.GetValue('DefaultUserName') -eq 'User' -and $win.GetValueNames() -contains 'DefaultPassword' -and
        $win.GetValue('DefaultPassword') -ceq '')
}

function Initialize-FieldStation([string]$Seat,[switch]$Cleanup) {
    $ErrorActionPreference='Stop'
    $station=Get-FieldStation
    if ($station.Seat -cne $Seat) {throw 'Check the physical seat label.'}
    $dir=Get-FieldInstall
    $answer='C:\Windows\Panther\unattend.xml'
    if ($station.CachedAnswer) {
        if (!$Cleanup) {throw 'Confirm cleanup of this deployment answer or review it manually first.'}
        Assert-FieldAnswer $answer $Seat
    }
    if (!(Test-FieldSignIn $Seat)) {
        if ($station.Enrolled) {throw 'Sign-in changed on an enrolled station. Review locally.'}
        $null=& "$dir\10-Accounts.ps1" -Finish
    }
    $null=& "$dir\10-Accounts.ps1" -Check
    if ($station.CachedAnswer -and $Cleanup) {
        if ((Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState) -ne 'IMAGE_STATE_COMPLETE' -or
            (Test-Path -LiteralPath 'C:\Windows\Setup\StationProvision.xml')) {throw 'Deployment is incomplete. Keep the answer in place.'}
        Assert-FieldAnswer $answer $Seat
        Remove-Item -LiteralPath $answer -ErrorAction Stop
    }
    $null=& "$dir\Test-StationBoot.ps1" -Seat $Seat
    $null=Invoke-FieldNotifications -Seat $Seat -Mode Apply
    "PASS $Seat Windows checks and User notification settings. Verify two cold starts separately."
}

function Get-FieldAdapters {
    $ErrorActionPreference='Stop'
    foreach ($nic in Get-NetAdapter -Physical) {
        if ($nic.Status -ne 'Up' -or [int]$nic.InterfaceType -ne 6 -or
            $nic.MacAddress -notmatch '^[0-9A-F][02468ACE](-[0-9A-F]{2}){5}$' -or
            [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($nic.Name)) {continue}
        $ips=@(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $nic.InterfaceIndex -AddressState Preferred -ErrorAction SilentlyContinue |
            Where-Object {!$_.SkipAsSource})
        if ($ips.Count -ne 1 -or $ips[0].IPAddress -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
            $ips[0].IPAddress -match '\.(0|255)$') {continue}
        [pscustomobject]@{
            Alias=$nic.Name; Address=$ips[0].IPAddress; Mac=$nic.MacAddress
            Label="$($nic.Name)   $($ips[0].IPAddress)   $($nic.MacAddress)"
        }
    }
}

function Get-FieldMaterial([string]$Folder) {
    $ErrorActionPreference='Stop'
    $null=Get-FieldStation
    $dir=Get-FieldInstall
    # -Check imports the installed menu's validators with no console prompts.
    $null=. "$dir\12-Station.ps1" -Check
    if (!$Folder) {throw 'Choose the public enrollment folder.'}
    # Stage 16's menu only understands two lines. Read the extended public
    # format strictly, using its pinned path, key name and address validators.
    $folder=Get-LocalPath $Folder
    $key=Get-LocalPath (Join-Path $folder $publicName)
    $ini=Get-LocalPath (Join-Path $folder 'Event.ini')
    if ([IO.FileInfo]::new($ini).Length -gt 1024 -or [IO.FileInfo]::new($key).Length -gt 4096) {throw 'Unexpected setup file size.'}
    $line=[IO.File]::ReadAllText($key,$utf8).Trim()
    if ($line -cnotmatch '^ssh-ed25519[ \t]+([a-zA-Z0-9+/]{68})(?:[ \t]+[^\r\n]*)?\z') {throw 'Expected one Ed25519 public key.'}
    $blob=[Convert]::FromBase64String($Matches[1])
    if ([Convert]::ToBase64String($blob,0,19) -cne 'AAAAC3NzaC1lZDI1NTE5AAAAIA==') {throw 'Invalid Ed25519 key encoding.'}
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$fingerprint='SHA256:'+[Convert]::ToBase64String($sha.ComputeHash($blob)).TrimEnd('=')} finally {$sha.Dispose()}
    $lines=[IO.File]::ReadAllLines($ini,$utf8)
    if ($lines.Count -notin 2,3 -or $lines[0] -cnotmatch '^OperatorIP=[0-9.]+\z' -or
        $lines[1] -cnotmatch '^ServerEndpoint=[0-9.:]*\z' -or
        ($lines.Count -eq 3 -and $lines[2] -cnotmatch '^OperatorWifiIP=[0-9.]+\z')) {
        throw 'Unexpected event settings. Export a fresh setup folder on the laptop.'
    }
    $operator=$lines[0].Split('=')[1]
    $endpoint=$lines[1].Split('=')[1]
    $wifi=if ($lines.Count -eq 3) {$lines[2].Split('=')[1]} else {''}
    Assert-EventIP $operator
    if ($wifi) {
        Assert-EventIP $wifi
        if ($wifi -eq $operator) {throw 'Duplicate operator address.'}
    }
    if ($endpoint) {
        if ($endpoint -notmatch '^([0-9.]+):([1-9][0-9]{0,4})\z' -or [int]$Matches[2] -gt 65535) {throw 'Invalid CS2 endpoint.'}
        Assert-EventIP $Matches[1]
    }
    [pscustomobject]@{
        Folder=$folder; File=$key; OperatorIP=$operator; OperatorWifiIP=$wifi
        ServerEndpoint=$endpoint; Fingerprint=$fingerprint
    }
}

function Get-FieldCore {
    $file=[IO.Path]::GetFullPath("$PSScriptRoot\..\Station\12-Management.ps1")
    Assert-FieldFile $file '40F6D57A20AEBD6C42336EB422866A0DC9007D13A12FF35CE6D77D4EDD739849'
    return $file
}

function Get-FieldDelayTool {
    $file=[IO.Path]::GetFullPath("$PSScriptRoot\..\Station\Set-StationSshStartup.ps1")
    Assert-FieldFile $file '90EA39AC1D9227053B99F725DB2E9411B127FEFE711A934D1ED0A93E40394723'
    return $file
}

# The action is fixed to the installed, verified client. No USB paths, account
# secrets, operator addresses or writable data files are accepted as commands.
function Get-FieldRetryArguments([string]$Fingerprint) {
    if ($Fingerprint -cnotmatch '^SHA256:[A-Za-z0-9+/]{43}\z') {throw 'Invalid SSH retry fingerprint.'}
    return '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "C:\Program Files\StationDesk\Station\12-Management.ps1" -Mode BootRetry -ExpectedFingerprint '+$Fingerprint
}
function Get-FieldSshRetry([string]$Seat,[string]$Fingerprint='') {
    if ($Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {throw 'Invalid SSH retry seat.'}
    $name="StationDesk-SSH-Boot-$Seat"
    # An empty root folder can make an exact -TaskPath query report ObjectNotFound.
    $tasks=@(Get-ScheduledTask -ErrorAction Stop | Where-Object {$_.TaskPath -ceq '\' -and $_.TaskName -eq $name})
    if (!$tasks.Count) {return}
    $task=$tasks[0]
    $action=@($task.Actions)[0]
    $trigger=@($task.Triggers)[0]
    $pin=([string]$action.Arguments).Split(' ')[-1]
    if ($tasks.Count -ne 1 -or $task.TaskPath -cne '\' -or $task.Description -cne "StationDesk SSH boot retry for $Seat" -or
        $task.Principal.UserId -notin 'SYSTEM','NT AUTHORITY\SYSTEM','S-1-5-18' -or
        $task.Principal.LogonType -ne 'ServiceAccount' -or $task.Principal.RunLevel -ne 'Highest' -or @($task.Actions).Count -ne 1 -or
        $action.Execute -ine "$([Environment]::SystemDirectory)\WindowsPowerShell\v1.0\powershell.exe" -or
        $action.WorkingDirectory -or ($Fingerprint -and $pin -cne $Fingerprint) -or
        $action.Arguments -cne (Get-FieldRetryArguments $pin) -or @($task.Triggers).Count -ne 1 -or
        $trigger.CimClass.CimClassName -ne 'MSFT_TaskBootTrigger' -or !$trigger.Enabled -or $trigger.Repetition.Interval -or
        ($trigger.Delay -and [Xml.XmlConvert]::ToTimeSpan($trigger.Delay).TotalSeconds -ne 0) -or
        $trigger.StartBoundary -or $trigger.EndBoundary -or
        !$task.Settings.Enabled -or $task.Settings.StartWhenAvailable -or $task.Settings.AllowDemandStart -or
        $task.Settings.DisallowStartIfOnBatteries -or $task.Settings.StopIfGoingOnBatteries -or
        $task.Settings.RestartCount -or $task.Settings.MultipleInstances -ne 'IgnoreNew' -or
        [Xml.XmlConvert]::ToTimeSpan($task.Settings.ExecutionTimeLimit).TotalSeconds -ne 180) {
        throw "Unexpected task $name. Check Task Scheduler locally."
    }
    return $task
}
function Set-FieldSshRetry([string]$Seat,[string]$Fingerprint) {
    $arguments=Get-FieldRetryArguments $Fingerprint
    if ((Get-FieldCore) -ine 'C:\Program Files\StationDesk\Station\12-Management.ps1') {throw 'Use the installed StationDesk Client.'}
    if (Get-FieldSshRetry $Seat $Fingerprint) {return}
    $engine=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $action=New-ScheduledTaskAction -Execute $engine -Argument $arguments
    $trigger=New-ScheduledTaskTrigger -AtStartup
    $who=New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -DisallowDemandStart -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
    $null=Register-ScheduledTask -TaskName "StationDesk-SSH-Boot-$Seat" -TaskPath '\' -Description "StationDesk SSH boot retry for $Seat" -Action $action -Trigger $trigger -Settings $settings -Principal $who -ErrorAction Stop
    if (!(Get-FieldSshRetry $Seat $Fingerprint)) {throw 'The SSH boot retry task was not saved.'}
}
function Remove-FieldSshRetry([string]$Seat,[string]$Fingerprint='') {
    $task=Get-FieldSshRetry $Seat $Fingerprint
    if (!$task) {return}
    Unregister-ScheduledTask -InputObject $task -Confirm:$false -ErrorAction Stop
    if (Get-FieldSshRetry $Seat $Fingerprint) {throw 'Check the SSH boot retry task locally.'}
}

function Export-FieldIdentity([string]$OutputFolder,$Identity) {
    $ErrorActionPreference='Stop'
    $dir=Get-FieldInstall
    $null=. "$dir\12-Station.ps1" -Check
    if ($Identity.Host -isnot [string] -or $Identity.Host -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {throw 'Invalid public seat label.'}
    $destination=Get-LocalPath $OutputFolder
    if (![IO.Directory]::Exists($destination)) {throw 'Choose an existing folder on trusted media.'}
    $file=Join-Path $destination ($Identity.Host+'.json')
    $public=[ordered]@{}
    foreach ($name in 'Host','Address','Mac','Admin','HostKey','Fingerprint','OperatorIP') {
        if ($Identity.$name -isnot [string] -or !$Identity.$name) {throw 'Incomplete public identity.'}
        $public[$name]=$Identity.$name
    }
    $json=$public | ConvertTo-Json
    if (Test-Path -LiteralPath $file) {
        $file=Get-LocalPath $file
        if ([IO.FileInfo]::new($file).Length -gt 4096 -or [IO.File]::ReadAllText($file,$utf8) -cne $json) {
            throw 'The destination already contains a different identity. Select a fresh folder.'
        }
    } else {
        $bytes=$utf8.GetBytes($json)
        $stream=[IO.File]::Open($file,'CreateNew','Write','None')
        try {$stream.Write($bytes,0,$bytes.Length); $stream.Flush($true)} finally {$stream.Dispose()}
        if ([IO.File]::ReadAllText($file,$utf8) -cne $json) {throw 'Public identity read-back failed.'}
    }
    return $file
}

function Complete-FieldEnrollment([string]$Seat,[string]$OutputFolder,[switch]$RepairDelay,$ExpectedAdapter,[switch]$AutomaticSsh) {
    $ErrorActionPreference='Stop'
    if ($RepairDelay -and $AutomaticSsh) {throw 'Choose one SSH startup mode.'}
    $dir=Get-FieldInstall
    $tool=Get-FieldDelayTool
    # Only enrollment and explicit mode changes write the startup policy.
    $mode=if ($RepairDelay) {'Apply'} elseif ($AutomaticSsh) {'Restore'} else {'Inspect'}
    $ok=@(& $tool -Seat $Seat -Mode $mode -Field)
    if ($ok.Count -ne 1) {throw 'Unexpected SSH startup verification response.'}
    $startup=if (!$AutomaticSsh -and $ok[0] -clike "PASS $Seat has delayed automatic SSH startup.*") {'Delayed automatic'}
        elseif (!$RepairDelay -and $ok[0] -ceq "PASS $Seat uses ordinary automatic SSH startup.") {'Automatic'}
        else {throw 'SSH startup verification did not pass.'}
    $id=([IO.File]::ReadAllText("$dir\StationIdentity.json") | ConvertFrom-Json)
    if ($id.Host -cne $Seat -or $Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z') {throw 'Unexpected station identity.'}
    if ($ExpectedAdapter -and ($id.Address -cne $ExpectedAdapter.Address -or $id.Mac -ine $ExpectedAdapter.Mac)) {
        throw 'Wired adapter changed during enrollment. No identity exported. Check the reservation before trusting this seat.'
    }
    if ($AutomaticSsh) {
        try {Set-FieldSshRetry $Seat $id.Fingerprint}
        catch {
            $reason=$_.Exception.Message
            try {
                $rollback=@(& $tool -Seat $Seat -Mode Apply -Field)
                if (!($rollback -like "PASS $Seat has delayed automatic SSH startup.*")) {throw 'Check SSH locally.'}
            } catch {throw "$reason Could not verify delayed startup after retry setup failed. $($_.Exception.Message)"}
            throw "$reason Delayed startup is active. Review the SSH boot task locally."
        }
    } elseif ($RepairDelay) {
        Remove-FieldSshRetry $Seat $id.Fingerprint
    } elseif ($startup -eq 'Automatic' -and !(Get-FieldSshRetry $Seat $id.Fingerprint)) {
        throw 'Missing SSH boot retry. Choose Use automatic startup to configure it or Use delayed startup.'
    }
    $path=''; $problem=''
    if ($OutputFolder) {
        try {$path=Export-FieldIdentity $OutputFolder $id}
        catch {$problem=$_.Exception.Message}
    }
    $policy=[IO.File]::ReadAllText("$dir\ManagementState.json") | ConvertFrom-Json
    [pscustomobject]@{
        Seat=$Seat; Address=$id.Address; Mac=$id.Mac; Fingerprint=$id.Fingerprint
        OperatorIP=$id.OperatorIP; OperatorWifiIP=[string]$policy.OperatorWifiIP
        ExportPath=$path; ExportError=$problem; SshStartup=$startup
    }
}

function Register-FieldStation {
    param([string]$Seat,[string]$Alias,[string]$Folder,[string]$ExpectedFingerprint,
          [string]$OperatorIP,[string]$ServerEndpoint='',[string]$OutputFolder='',[string]$Mac,[string]$Address,
          [string]$OperatorWifiIP='',[switch]$AutomaticSsh)
    $ErrorActionPreference='Stop'
    $station=Get-FieldStation
    if ($station.Seat -cne $Seat) {throw 'Check the physical seat label.'}
    if ($station.Enrolled) {throw 'Already enrolled. Verify the station or export its identity again.'}
    $dir=Get-FieldInstall
    $null=Get-FieldDelayTool
    $null=& "$dir\Test-StationBoot.ps1" -Seat $Seat
    $material=Get-FieldMaterial $Folder
    if ($material.Fingerprint -cne $ExpectedFingerprint -or $material.OperatorIP -cne $OperatorIP -or
        $material.OperatorWifiIP -cne $OperatorWifiIP -or $material.ServerEndpoint -cne $ServerEndpoint) {throw 'Event details changed. Recheck the public folder and laptop fingerprint.'}
    $selected=@(Get-FieldAdapters | Where-Object Alias -eq $Alias)
    if ($selected.Count -ne 1 -or ($Mac -and $selected[0].Mac -ine $Mac) -or
        ($Address -and $selected[0].Address -cne $Address) -or
        $selected[0].Address -in @($OperatorIP,$OperatorWifiIP,$ServerEndpoint.Split(':')[0])) {
        throw 'Wired adapter changed, missing or conflicts with an event address. Refresh and check it again.'
    }
    $core=Get-FieldCore
    $null=& $core -Mode Enroll -OperatorIP $OperatorIP -OperatorWifiIP $OperatorWifiIP -InterfaceAlias $Alias -PublicKeyPath $material.File -ExpectedFingerprint $ExpectedFingerprint -ServerEndpoint $ServerEndpoint
    if (!$OutputFolder) {$OutputFolder=$material.Folder}
    try {$identity=Complete-FieldEnrollment $Seat $OutputFolder -AutomaticSsh:$AutomaticSsh -RepairDelay:(!$AutomaticSsh) -ExpectedAdapter $selected[0]}
    catch {throw "Enrollment completed. Verify the station and check SSH startup before handover. $($_.Exception.Message)"}
    try {$null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Enable}
    catch {throw "SSH enrolled. RDP needs review. Open Verify & hand back, then Enable RDP after fixing the issue. $($_.Exception.Message)"}
    return $identity
}

function Invoke-FieldCommission {
    # One reviewed physical seat. Never authorize a key from drive insertion alone.
    param([Parameter(Mandatory)][hashtable]$Enrollment,[switch]$Cleanup)
    $ErrorActionPreference='Stop'
    $seat=$Enrollment.Seat
    $station=Get-FieldStation
    if ($station.Seat -cne $seat -or $station.Enrolled) {throw 'Check the seat and refresh. Only new stations can use combined setup.'}
    $material=Get-FieldMaterial $Enrollment.Folder
    if ($material.Fingerprint -cne $Enrollment.ExpectedFingerprint -or $material.OperatorIP -cne $Enrollment.OperatorIP -or
        $material.OperatorWifiIP -cne $Enrollment.OperatorWifiIP -or $material.ServerEndpoint -cne $Enrollment.ServerEndpoint) {
        throw 'Public event settings changed. Compare the key and addresses again.'
    }
    $adapter=@(Get-FieldAdapters | Where-Object {$_.Alias -ceq $Enrollment.Alias -and $_.Mac -eq $Enrollment.Mac -and $_.Address -ceq $Enrollment.Address})
    if ($adapter.Count -ne 1) {throw 'Adapter changed. Review the wired station address.'}
    $null=Initialize-FieldStation -Seat $seat -Cleanup:$Cleanup
    $null=Invoke-FieldNotifications -Seat $seat -Mode Check
    $id=Register-FieldStation @Enrollment
    $current=Test-FieldStation -Seat $seat
    if ($current.Fingerprint -cne $id.Fingerprint -or $current.OperatorIP -cne $Enrollment.OperatorIP -or
        $current.OperatorWifiIP -cne $Enrollment.OperatorWifiIP) {throw 'Enrollment mismatch. Check access locally.'}
    $null=Invoke-FieldRemoteDesktop -Seat $seat -Mode Check
    $rows=@(Get-FieldDiagnostics -Seat $seat)
    [pscustomobject]@{Identity=$id;Diagnostics=$rows}
}

function Test-FieldStation([string]$Seat,[string]$OutputFolder='',[switch]$RepairDelay,[switch]$AutomaticSsh) {
    $ErrorActionPreference='Stop'
    $station=Get-FieldStation
    if ($station.Seat -cne $Seat -or !$station.Enrolled) {throw 'Expected this enrolled seat.'}
    $dir=Get-FieldInstall
    $null=& "$dir\Test-StationBoot.ps1" -Seat $Seat
    Complete-FieldEnrollment $Seat $OutputFolder -RepairDelay:$RepairDelay -AutomaticSsh:$AutomaticSsh
}

function Set-FieldStationWifi {
    param([Parameter(Mandatory)][string]$Seat,[Parameter(Mandatory)][string]$OperatorIP,
          [Parameter(Mandatory)][AllowEmptyString()][string]$Previous,
          [Parameter(Mandatory)][AllowEmptyString()][string]$Address,
          [Parameter(Mandatory)][string]$Fingerprint)
    $ErrorActionPreference='Stop'
    $mutex=[Threading.Mutex]::new($false,'Local\StationDesk-Field-RDP')
    $held=$false
    try {
        try {$held=$mutex.WaitOne(0)} catch [Threading.AbandonedMutexException] {$held=$true}
        if (!$held) {throw 'Another RDP or network change is in progress.'}
        $before=Test-FieldStation $Seat
        if ($before.OperatorIP -cne $OperatorIP -or $before.OperatorWifiIP -cne $Previous -or
            $before.Fingerprint -cne $Fingerprint) {throw 'Enrollment changed. Verify the station again.'}
        if ($Address -ceq $Previous) {return $before}
        if ($Address -and ($Address -in @($OperatorIP,$before.Address) -or
            $Address -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or
            $Address -match '\.(0|255)$' -or ([ipaddress]$Address).ToString() -cne $Address)) {
            throw 'Enter a separate reserved Wi-Fi IPv4 address or clear the field.'
        }
        $core=Get-FieldCore
        $managed=Test-FieldRemoteDesktopManaged -Seat $Seat
        $null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Check
        if (Get-NetTCPConnection | Where-Object {$_.LocalPort -in 22,3389 -and $_.State -eq 'Established'}) {
            throw 'Close RDP, SSH, SFTP and the dashboard before updating access.'
        }
        # Close only StationDesk-managed RDP while its authorized sources change.
        if ($managed) {$null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Disable}
        $changed=$false
        try {
            $null=& $core -Mode UpdateOperator -OperatorIP $OperatorIP -OperatorWifiIP $Address
            $changed=$true
            $after=Test-FieldStation $Seat
            if ($after.Fingerprint -cne $Fingerprint -or $after.OperatorIP -cne $OperatorIP -or
                $after.OperatorWifiIP -cne $Address) {throw 'Operator or host verification failed.'}
            if ($managed) {$null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Enable}
            return $after
        } catch {
            $reason=$_.Exception.Message
            try {
                if ($managed -and (Test-FieldRemoteDesktopManaged -Seat $Seat)) {
                    $null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Disable
                }
                if ($changed) {$null=& $core -Mode UpdateOperator -OperatorIP $OperatorIP -OperatorWifiIP $Previous}
                $restored=Test-FieldStation $Seat
                if ($restored.OperatorWifiIP -cne $Previous -or $restored.Fingerprint -cne $Fingerprint) {throw 'Source mismatch.'}
                if ($managed) {$null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Enable}
            } catch {throw "$reason Recovery needs local review. $($_.Exception.Message)"}
            throw "$reason Restored the prior laptop access."
        }
    } finally {
        if ($held) {$mutex.ReleaseMutex()}
        $mutex.Dispose()
    }
}

function Unregister-FieldStation([string]$Seat) {
    $ErrorActionPreference='Stop'
    $station=Get-FieldStation
    if ($station.Seat -cne $Seat -or !$station.Enrolled) {throw 'Expected this enrolled seat.'}
    $dir=Get-FieldInstall
    # Close the scoped listener before removing the SSH enrollment it relies on.
    if (Test-FieldRemoteDesktopManaged -Seat $Seat) {
        $null=Invoke-FieldRemoteDesktop -Seat $Seat -Mode Disable
    }
    $core=Get-FieldCore
    $result=@(& $core -Mode Withdraw)
    if (!($result -like 'PASS Withdraw.*')) {throw 'Could not verify withdrawal. Check locally.'}
    "PASS $Seat withdrawn. Restart and confirm that the laptop can no longer connect."
}
