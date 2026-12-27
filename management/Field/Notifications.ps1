#Requires -Version 5.1
# Dot-source on the deployed station. Touch only the loaded local User's notification values.
# Windows Security policy, notification services, UAC, games and StationDesk notices are separate.
function Get-FieldNotificationPlan {
    $push='Software\Policies\Microsoft\Windows\CurrentVersion\PushNotifications'
    $shell='Software\Policies\Microsoft\Windows\Explorer'
    @(
        @{Key=$push;Name='NoToastApplicationNotification';Value=1}
        @{Key=$push;Name='NoToastApplicationNotificationOnLockScreen';Value=1}
        @{Key=$shell;Name='DisableNotificationCenter';Value=1}
        @{Key=$shell;Name='NoBalloonFeatureAdvertisements';Value=1}
        @{Key='Software\Microsoft\Windows\CurrentVersion\PushNotifications';Name='ToastEnabled';Value=0}
    )
}

function Assert-FieldNoticeFile([string]$Path,[string]$AdminSid,[switch]$Directory) {
    $file=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($file.PSIsContainer -ne $Directory.IsPresent -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (!$Directory -and $file.Length -gt 8192)) {
        throw 'Unexpected notification backup or station state file.'
    }
    # Standard Program Files ACLs include TrustedInstaller. Reject other writers,
    # including generic write/all and deletion of a child via directory rights.
    $trusted='S-1-5-18','S-1-5-32-544',$AdminSid,'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
    $writes=[int][Security.AccessControl.FileSystemRights]'Write,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership' -bor 0x50000000
    $acl=$file.GetAccessControl([Security.AccessControl.AccessControlSections]'Owner, Access')
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) {throw 'Unexpected file owner.'}
    foreach ($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        if ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) {continue}
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -notin $trusted -and
            ([int]$rule.FileSystemRights -band $writes)) {
            throw 'Unexpected write access to the backup or station state file.'
        }
    }
}

function Assert-FieldNoticeConnection($State,[string]$Seat,[string]$Machine,[string]$Connection) {
    $parts=$Connection -split ' '
    if ($parts.Count -ne 4 -or $parts[1] -notmatch '^[1-9][0-9]{0,4}\z' -or [int]$parts[1] -gt 65535 -or $parts[3] -cne '22' -or
        $State.Version -ne 1 -or $State.Host -cne $Seat -or $State.Admin -ine 'administrator' -or $State.MachineGuid -ne $Machine -or
        $State.OperatorIP -isnot [string] -or $State.Address -isnot [string] -or $State.Address -cne $parts[2]) {
        throw 'Use the enrolled operator connection for this station.'
    }
    $sources=@($State.OperatorIP)
    if ($State.PSObject.Properties['OperatorWifiIP']) {
        if ($State.OperatorWifiIP -isnot [string] -or $State.OperatorWifiIP -ceq $State.OperatorIP) {
            throw 'Unexpected notification management address.'
        }
        $sources+=$State.OperatorWifiIP
    }
    if ($parts[0] -cnotin $sources -or $State.Address -cin $sources) {
        throw 'Use the enrolled operator connection for this station.'
    }
    foreach ($ip in $sources+@($State.Address)) {
        $address=$null
        if ($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or $ip -match '\.(0|255)$' -or
            ![ipaddress]::TryParse($ip,[ref]$address) -or $address.ToString() -cne $ip) {
            throw 'Unexpected notification management address.'
        }
    }
    # Wi-Fi is an operator option only. The destination must still be the enrolled Ethernet adapter.
    $wired=@(Get-NetAdapter -Physical | Where-Object {
        $_.Name -ceq $State.Alias -and $_.MacAddress -ieq $State.Mac -and $_.Status -eq 'Up' -and [int]$_.InterfaceType -eq 6
    })
    if ($wired.Count -ne 1) {throw 'Check the enrolled Ethernet adapter.'}
    $local=@(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $wired[0].InterfaceIndex -AddressState Preferred |
        Where-Object {!$_.SkipAsSource})
    if ($local.Count -ne 1 -or $local[0].IPAddress -cne $State.Address) {throw 'Check the enrolled Ethernet address.'}
    $live=@(Get-NetTCPConnection -LocalAddress $parts[2] -LocalPort 22 -RemoteAddress $parts[0] -RemotePort ([int]$parts[1]) -State Established)
    if ($live.Count -ne 1) {throw 'The enrolled SSH connection is no longer active.'}
}

function Get-FieldNoticeContext([string]$Seat) {
    if ($Seat -cnotmatch '^PC-(0[1-9]|1[0-5])\z' -or $Seat -cne [Environment]::MachineName -or $Seat -cne $env:COMPUTERNAME -or
        $PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or $env:SystemRoot -ine 'C:\Windows' -or
        $PSSenderInfo -or (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {throw 'Use the named Windows station.'}
    $id=[Security.Principal.WindowsIdentity]::GetCurrent()
    if (!$id.User.Value.EndsWith('-500') -or !([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Use the elevated built-in Administrator.'
    }
    $pc=Get-CimInstance Win32_ComputerSystem
    $player=Get-LocalUser -Name User
    $sid=$player.SID.Value
    if ($pc.Name -ine $Seat -or $pc.PartOfDomain -or $pc.UserName -ine "$Seat\User" -or !$player.Enabled -or
        $player.SID.AccountDomainSid.Value -ne $id.User.AccountDomainSid.Value -or $sid -match '-(500|501|503|504)$' -or
        $sid -in @((Get-LocalGroupMember -SID 'S-1-5-32-544').SID.Value)) {
        throw 'Expected the active local standard User desktop.'
    }
    $profile=Get-ItemPropertyValue "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" ProfileImagePath
    if ([Environment]::ExpandEnvironmentVariables($profile) -ine 'C:\Users\User' -or !(Test-Path "Registry::HKEY_USERS\$sid")) {
        throw 'Expected the loaded station User profile.'
    }
    $base='C:\Program Files\Station Maintenance'
    $pin="$base\Test-StationBoot.ps1"
    foreach ($path in 'C:\Users','C:\Users\User',$pin) {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected station path link.'}
    }
    Assert-FieldNoticeFile 'C:\Program Files' $id.User.Value -Directory
    Assert-FieldNoticeFile $base $id.User.Value -Directory
    if ((Get-FileHash -LiteralPath $pin).Hash -cne 'E4772D5326F972FF56356CFDFC161A6AD55949491CB61A19E39FE2831B82E68E') {
        throw 'Expected the Stage 16 deployment.'
    }
    if ($env:SSH_CONNECTION) {
        $file="$base\ManagementState.json"
        Assert-FieldNoticeFile $file $id.User.Value
        $data=[IO.File]::ReadAllText($file) | ConvertFrom-Json
        $machine=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Cryptography' MachineGuid
        Assert-FieldNoticeConnection $data $Seat $machine $env:SSH_CONNECTION
    } elseif (!$env:SSH_CLIENT -and [Environment]::UserInteractive -and $env:SESSIONNAME -notlike 'RDP-*' -and
        [Diagnostics.Process]::GetCurrentProcess().SessionId -gt 0) {
        # Local UAC elevation from the player's desktop.
    } else {throw 'Use the station console or the enrolled SSH session.'}
    @{Seat=$Seat;Sid=$sid;AdminSid=$id.User.Value;Backup="$base\StationDeskNotifications.txt"}
}

function Open-FieldNoticeKey([string]$Sid,[string]$Key,[switch]$Create) {
    # Verify the actual opened handle at each component. RegistryKey.Name alone
    # can repeat the requested path even when a user-controlled key is a link.
    if (!('StationDesk.NoticeKey' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace StationDesk {
    public static class NoticeKey {
        [DllImport("ntdll.dll")]
        static extern int NtQueryKey(SafeRegistryHandle key, int info, [Out] byte[] data, int length, out int used);
        public static string Path(SafeRegistryHandle key) {
            byte[] data = new byte[2048];
            int used;
            if (NtQueryKey(key, 3, data, data.Length, out used) != 0 || used < 4)
                throw new InvalidOperationException("Cannot verify the opened registry key.");
            return System.Text.Encoding.Unicode.GetString(data, 4, BitConverter.ToInt32(data, 0));
        }
    }
}
'@
    }
    $handle=[Microsoft.Win32.Registry]::Users.OpenSubKey($Sid,$Create.IsPresent)
    if (!$handle) {throw 'The User hive is no longer loaded.'}
    try {
        $expected="\REGISTRY\USER\$Sid"
        if ([StationDesk.NoticeKey]::Path($handle.Handle) -ine $expected) {throw 'Unexpected User hive link.'}
        foreach ($part in $Key.Split('\')) {
            $child=if ($Create) {$handle.CreateSubKey($part)} else {$handle.OpenSubKey($part)}
            if (!$child) {return}
            $handle.Dispose()
            $handle=$child
            $expected+='\'+$part
            if ([StationDesk.NoticeKey]::Path($handle.Handle) -ine $expected) {throw 'Unexpected notification registry link.'}
        }
        $result=$handle
        $handle=$null
        return $result
    } finally {if ($handle) {$handle.Dispose()}}
}

function Read-FieldNoticeValue([string]$Sid,$Item) {
    $k=Open-FieldNoticeKey $Sid $Item.Key
    if (!$k) {return '-'}
    try {
        if ($Item.Name -notin $k.GetValueNames()) {return '-'}
        if ($k.GetValueKind($Item.Name) -ne 'DWord') {throw "Unexpected notification type for $($Item.Name)."}
        $value=$k.GetValue($Item.Name)
        if ($value -isnot [int] -or $value -notin 0,1) {throw "Unexpected notification value for $($Item.Name)."}
        return [string]$value
    } finally {$k.Dispose()}
}

function Write-FieldNoticeValue([string]$Sid,$Item,[string]$Value) {
    $k=Open-FieldNoticeKey $Sid $Item.Key -Create
    try {
        if ($Value -ceq '-') {$k.DeleteValue($Item.Name,$false)}
        else {$k.SetValue($Item.Name,[int]$Value,[Microsoft.Win32.RegistryValueKind]::DWord)}
    } finally {$k.Dispose()}
}

function Invoke-FieldNotifications {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Seat,[ValidateSet('Check','Apply','Restore')][string]$Mode='Check')
    $ErrorActionPreference='Stop'
    $ctx=Get-FieldNoticeContext $Seat
    $items=@(Get-FieldNotificationPlan)
    $current=@(foreach ($item in $items) {Read-FieldNoticeValue $ctx.Sid $item})
    $target=@(foreach ($item in $items) {[string]$item.Value})
    if ($Mode -eq 'Check') {
        if (($current -join '') -cne ($target -join '')) {throw 'Player notification settings are not applied.'}
        return "PASS $Seat player notification settings verified."
    }
    # Fixed versioned order. The backup stores only the seat, SID and five
    # single-character values. No paths or commands are read from it.
    $prefix="v1|$Seat|$($ctx.Sid)|"
    if (!(Test-Path -LiteralPath $ctx.Backup)) {
        if ($Mode -eq 'Restore') {throw 'No original notification settings were saved.'}
        $bytes=[Text.Encoding]::ASCII.GetBytes($prefix+($current -join ''))
        $stream=[IO.File]::Open($ctx.Backup,'CreateNew','Write','None')
        try {$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)} finally {$stream.Dispose()}
    }
    Assert-FieldNoticeFile $ctx.Backup $ctx.AdminSid
    $text=[IO.File]::ReadAllText($ctx.Backup)
    if (!$text.StartsWith($prefix,[StringComparison]::Ordinal) -or $text.Substring($prefix.Length) -cnotmatch '^[01-]{5}\z') {
        throw 'Notification backup does not match this station and User.'
    }
    $original=$text.Substring($prefix.Length).ToCharArray()
    for ($i=0;$i -lt $items.Count;$i++) {
        if ($current[$i] -notin @($target[$i],[string]$original[$i])) {throw "Newer setting at $($items[$i].Name). Review before changing."}
        if ($Mode -eq 'Restore') {$target[$i]=[string]$original[$i]}
    }
    $changed=[Collections.Generic.Stack[int]]::new()
    try {
        for ($i=0;$i -lt $items.Count;$i++) {
            if ($current[$i] -ceq $target[$i]) {continue}
            if ((Read-FieldNoticeValue $ctx.Sid $items[$i]) -cne $current[$i]) {throw 'Player notification settings changed during operation.'}
            Write-FieldNoticeValue $ctx.Sid $items[$i] $target[$i]
            $changed.Push($i)
        }
        foreach ($i in 0..($items.Count-1)) {
            if ((Read-FieldNoticeValue $ctx.Sid $items[$i]) -cne $target[$i]) {throw 'Player notification verification failed.'}
        }
    } catch {
        $failure=$_.Exception.Message
        $bad=$false
        while ($changed.Count) {
            $i=$changed.Pop()
            try {
                if ((Read-FieldNoticeValue $ctx.Sid $items[$i]) -ceq $target[$i]) {Write-FieldNoticeValue $ctx.Sid $items[$i] $current[$i]}
                if ((Read-FieldNoticeValue $ctx.Sid $items[$i]) -cne $current[$i]) {$bad=$true}
            } catch {$bad=$true}
        }
        if ($bad) {throw 'Notification rollback incomplete. Keep the backup and review the User profile.'}
        throw $failure
    }
    $result=if ($Mode -eq 'Apply') {'muted'} else {'restored'}
    "PASS $Seat player notifications $result. Restart Windows for all changes to take effect."
}
