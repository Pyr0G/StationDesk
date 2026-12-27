#Requires -Version 5.1
# Operate only on a temporary, validated offline image. Do not mount offline
# hives under HKLM, read sign-in values, or log XML contents and account IDs.
function Test-OfflineRegistry18([string]$Mount) {
    $ErrorActionPreference='Stop'
    Assert-Directory18 $Mount 'Windows\System32\config'
    $software="$Mount\Windows\System32\config\SOFTWARE"
    $system="$Mount\Windows\System32\config\SYSTEM"
    foreach ($file in $software,$system){
        if (!(Test-WimLeaf18 $file)){throw 'Missing or redirected offline registry hive.'}
    }
    if ([Environment]::SystemDirectory -ine 'C:\Windows\System32' -or
        (Get-AuthenticodeSignature -LiteralPath 'C:\Windows\System32\offreg.dll').Status -ne 'Valid'){
        throw 'Use an approved Windows builder with the signed Windows Offline Registry library.'
    }
    if (!('StationDesk.Offline18' -as [type])){
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace StationDesk {
    public static class Offline18 {
        const string Lib = @"C:\Windows\System32\offreg.dll";
        [DllImport(Lib, CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern int OROpenHive(string path, out IntPtr hive);
        [DllImport(Lib, ExactSpelling=true)] static extern int ORCloseHive(IntPtr hive);
        [DllImport(Lib, CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern int OROpenKey(IntPtr hive, string path, out IntPtr key);
        [DllImport(Lib, ExactSpelling=true)] static extern int ORCloseKey(IntPtr key);
        [DllImport(Lib, CharSet=CharSet.Unicode, ExactSpelling=true)]
        static extern int ORGetValue(IntPtr hive, string sub, string name, out uint kind, IntPtr bytes, ref uint n);
        static void Check(int code) {
            if (code != 0) throw new InvalidOperationException("Offline registry check failed (" + code + ").");
        }
        static bool Exists(IntPtr hive, string sub) {
            IntPtr key;
            int rc = OROpenKey(hive, sub, out key);
            if (rc == 2 || rc == 3) return false;
            Check(rc);
            Check(ORCloseKey(key));
            return true;
        }
        public static void CheckSoftware(string path) {
            IntPtr hive;
            Check(OROpenHive(path, out hive));
            try {
                const string key = @"Microsoft\Windows NT\CurrentVersion\Winlogon";
                if (!Exists(hive, key)) throw new InvalidOperationException("Missing offline Winlogon key.");
                uint kind, size = 0;
                int rc = ORGetValue(hive, key, "DefaultPassword", out kind, IntPtr.Zero, ref size);
                if (rc != 2) throw new InvalidOperationException("Winlogon password name detected or unavailable for inspection.");
            } finally { Check(ORCloseHive(hive)); }
        }
        public static void CheckSystem(string path) {
            IntPtr hive;
            Check(OROpenHive(path, out hive));
            try {
                if (!Exists(hive, @"ControlSet001\Services")) throw new InvalidOperationException("Missing offline service list.");
                for (int i=1; i<=9; ++i) {
                    string sub = "ControlSet00" + i + @"\Services\";
                    if (Exists(hive, sub+"vgk") || Exists(hive, sub+"vgc"))
                        throw new InvalidOperationException("Install Vanguard separately on each station.");
                }
            } finally { Check(ORCloseHive(hive)); }
        }
    }
}
"@
    }
    [StationDesk.Offline18]::CheckSoftware($software)
    [StationDesk.Offline18]::CheckSystem($system)
}
function Test-SetupAnswer18([string]$File){
    $ErrorActionPreference='Stop'
    if (!(Test-WimLeaf18 $File) -or [IO.FileInfo]::new($File).Length -gt 4MB){throw 'Unexpected Windows setup answer file.'}
    $opts=[Xml.XmlReaderSettings]::new()
    $opts.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $opts.XmlResolver=$null
    try {
        $reader=[Xml.XmlReader]::Create($File,$opts)
        $doc=[Xml.XmlDocument]::new()
        $doc.XmlResolver=$null
        try {$doc.Load($reader)} finally {$reader.Dispose()}
    } catch {throw 'Could not validate a Windows setup answer file. Inspect the offline copy.'}
    $xpath="//*[local-name()='Password' or local-name()='AdministratorPassword' or local-name()='ProductKey' or local-name()='KeyMaterial']"
    foreach ($node in $doc.SelectNodes($xpath)){
        $values=if ($node.SelectNodes('*').Count){$node.SelectNodes("*[local-name()='Key' or local-name()='Value']")}else{@($node)}
        foreach ($v in $values){
            $text=$v.InnerText.Trim()
            if ($text -and $text -notmatch '^\*+\z|^(\*+\s*)?sensitive data deleted(\s*\*+)?\z|^REDACTED\z'){
                throw 'An unredacted Windows setup field requires local review. No value was recorded.'
            }
        }
    }
}
function Get-PilotCaches18 {
    # Old product registration is separate from the signed Riot launcher.
    'ProgramData\Riot Games\Metadata\valorant.live'
    foreach ($user in 'User','Administrator','Default'){
        foreach ($leaf in 'Steam\htmlcache','EpicGamesLauncher\Saved','com.epicgames.eglv2','Riot Games\Riot Client','Google\Chrome\User Data'){
            "Users\$user\AppData\Local\$leaf"
        }
    }
}
function Clear-PilotCaches18([string]$Mount,[string]$Image) {
    $ErrorActionPreference='Stop'
    Assert-Mount18 $Mount $Image
    # This operation is restricted to the exact Windows-only reference. It
    # cannot be used to service a different base, an installed PC or a release.
    if ([IO.FileInfo]::new($Image).Length -ne 16249574985L -or
        (Get-FileHash -LiteralPath $Image).Hash -cne '2F031332F38357A71990CAFA3D27D1BE11A1BCED0F9AD5B0C891897AD8D704C5'){
        throw 'Use a disposable copy of the exact approved Stage 18 pilot.'
    }
    $targets=[Collections.Generic.List[string]]::new()
    foreach ($leaf in Get-PilotCaches18){
        $path=[IO.Path]::GetFullPath("$Mount\$leaf")
        $riot=$leaf -ceq 'ProgramData\Riot Games\Metadata\valorant.live'
        if ($path -cne "$Mount\$leaf" -or (!$riot -and !$path.StartsWith("$Mount\Users\",[StringComparison]::OrdinalIgnoreCase))){throw 'Invalid cache path.'}
        if (!(Test-Path -LiteralPath $path)){continue}
        Assert-Directory18 $Mount $leaf
        if ($riot){
            $allowed=@{'valorant.live.ico'=92398;'valorant.live.product_settings.yaml'=729}
            $items=@(Get-ChildItem -LiteralPath $path -Force)
            if ($items.Count -ne 2){throw 'Review offline Riot product registration.'}
            foreach ($item in $items){
                if ($item.PSIsContainer -or $item.Name -cnotin $allowed.Keys -or $item.Length -ne $allowed[$item.Name]){
                    throw 'Unexpected offline Riot product registration.'
                }
            }
        }
        $queue=[Collections.Generic.Queue[string]]::new()
        $queue.Enqueue($path)
        while ($queue.Count){
            $folder=$queue.Dequeue()
            foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($folder)){
                if ([IO.Directory]::Exists($child)){
                    if ([IO.File]::GetAttributes($child) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected redirect inside a lab cache.'}
                    $queue.Enqueue($child)
                } elseif (!(Test-WimLeaf18 $child)){throw 'Unexpected link inside a lab cache.'}
            }
        }
        $targets.Add($path)
    }
    Assert-Mount18 $Mount $Image
    foreach ($path in $targets){
        $leaf=$path.Substring($Mount.Length+1)
        if ($leaf -cnotin @(Get-PilotCaches18) -or [IO.Path]::GetFullPath($path) -cne "$Mount\$leaf"){throw 'Unexpected cleanup target.'}
        Assert-Directory18 $Mount $leaf
        Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
        if (Test-Path -LiteralPath $path){throw 'Unable to clear the offline lab cache.'}
    }
    return $targets.Count
}
function Test-StationPrivacy18([string]$Mount){
    $ErrorActionPreference='Stop'
    if ($Mount.Length -le 3 -or [IO.Path]::GetFullPath($Mount) -cne $Mount -or [IO.Path]::GetFileName($Mount) -cne 'mounted'){throw 'Use a mounted release copy.'}
    Assert-Directory18 $Mount 'Users'
    if (@(Get-ChildItem -LiteralPath "$Mount\Users" -Directory -Force | Where-Object {
        $_.Name -notin 'User','Administrator','Default','Public','All Users','Default User'
    }).Count){throw 'Unexpected Windows profile in the offline reference.'}
    foreach ($leaf in 'Windows.old','Users\User\Downloads','Users\Administrator\Downloads'){
        if (![IO.Directory]::Exists("$Mount\$leaf")){continue}
        Assert-Directory18 $Mount $leaf
        foreach ($item in Get-ChildItem -LiteralPath "$Mount\$leaf" -Force){
            if ($leaf -eq 'Windows.old' -or $item.PSIsContainer -or $item.Name -ine 'desktop.ini' -or
                $item.Length -gt 4096 -or !(Test-WimLeaf18 $item.FullName)){throw 'Review old Windows content or a nonempty Downloads folder on the offline reference.'}
        }
    }
    foreach ($path in Get-PilotCaches18){
        if (Test-Path -LiteralPath "$Mount\$path"){throw "Lab browser or launcher cache or product registration still present in $path."}
    }
    foreach ($path in 'Windows\Setup\PilotSignin.xml','Windows\Setup\StationProvision.xml','unattend.xml','autounattend.xml',
        'Program Files\Riot Vanguard','ProgramData\Riot Games\Vanguard','Windows\System32\drivers\vgk.sys',
        'ProgramData\Epic\UnrealEngineLauncher\LauncherInstalled.dat',
        'Program Files (x86)\Steam\steamapps\appmanifest_730.acf','Users\User\Epic Games\Fortnite\.egstore',
        'Program Files\Station Maintenance\StationDeskRdp.txt','ProgramData\StationDesk\Event',
        'Program Files\StationDesk\Studio\Transport.ps1','Program Files\StationDesk Data\Seats',
        'Program Files (x86)\Steam\config\loginusers.vdf','Program Files (x86)\Steam\config\loginusers.vdf.bak') {
        if (Test-Path -LiteralPath "$Mount\$path"){throw "Unexpected offline identity, provisioning or anti-cheat marker at $path."}
    }
    foreach ($leaf in 'Windows\Panther\unattend.xml','Windows\Panther\unattend-original.xml',
        'Windows\Panther\Unattend\unattend.xml','Windows\System32\Sysprep\unattend.xml','Windows\System32\Sysprep\Panther\unattend.xml'){
        if ([IO.File]::Exists("$Mount\$leaf")){
            Assert-Directory18 $Mount ([IO.Path]::GetDirectoryName($leaf))
            Test-SetupAnswer18 "$Mount\$leaf"
        }
    }
    foreach ($path in 'ProgramData\ssh','Program Files (x86)\Steam','Program Files (x86)\Steam\config',
        'Program Files\Station Maintenance','Windows\System32\Tasks'){
        if (![IO.Directory]::Exists("$Mount\$path")){continue}
        Assert-Directory18 $Mount $path
        if (@(Get-ChildItem -LiteralPath "$Mount\$path" -Force|Where-Object Name -Match '^(?:ssfn[0-9]+|ssh_host_|authorized_keys|administrators_authorized_keys|operator_ed25519|StationDesk-|Station12-|ManagementState\.|StationIdentity\.)').Count){
            throw "Unexpected saved identity, key or task under $path."
        }
    }
    foreach ($user in 'User','Default','Administrator','Public'){
        foreach ($leaf in '.ssh','.aws','.azure','.git-credentials','AppData\Local\StationDesk','AppData\Roaming\StationDesk',
            'AppData\Local\Epic Games\Launcher\Saved\WebCache','AppData\Local\Epic Games\Launcher\Saved\Config\Windows\GameUserSettings.ini',
            'AppData\Local\Riot Games\Riot Client\Data\RiotClientPrivateSettings.yaml','AppData\Roaming\Riot Games\Riot Client\Data'){
            if (Test-Path -LiteralPath "$Mount\Users\$user\$leaf"){throw "Unexpected $user profile, account or enrollment marker."}
        }
        $history="$Mount\Users\$user\AppData\Roaming\Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
        if ([IO.File]::Exists($history) -and [IO.FileInfo]::new($history).Length){throw "Review $user shell history on the pilot."}
    }
    $wireless='ProgramData\Microsoft\Wlansvc\Profiles\Interfaces'
    if ([IO.Directory]::Exists("$Mount\$wireless")){
        Assert-Directory18 $Mount $wireless
        foreach ($dir in [IO.Directory]::EnumerateDirectories("$Mount\$wireless")){
            if (([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint) -or [IO.Directory]::GetFiles($dir,'*.xml').Length){
                throw 'Review offline wireless profiles.'
            }
        }
    }
    Test-OfflineRegistry18 $Mount
}
