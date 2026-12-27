# Offline imports use a single, signed INF family and a reviewed device and
# Windows build. The Windows driver store remains responsible for ranking.
. "$PSScriptRoot\VendorTools.ps1"
function Assert-DriverSignature4([string]$Inf,[string]$Catalog) {
    $signature=Get-AuthenticodeSignature -LiteralPath $Catalog
    if ($signature.Status -ne 'Valid' -or !$signature.SignerCertificate){throw 'The driver catalog is not trusted.'}
    if (!('StationInf4' -as [type])){
        Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Runtime.InteropServices;
public static class StationInf4 {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct Signer {
        public uint Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Catalog;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Publisher;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Version;
        public uint Score;
    }
    [DllImport("setupapi.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    static extern bool SetupVerifyInfFileW(string file, IntPtr platform, ref Signer info);
    [DllImport("wintrust.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    static extern IntPtr CryptCATOpen(string file, uint flags, IntPtr provider, uint version, uint encoding);
    [DllImport("wintrust.dll", ExactSpelling=true)] static extern bool CryptCATClose(IntPtr cat);
    [DllImport("wintrust.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern IntPtr CryptCATGetMemberInfo(IntPtr cat, string tag);
    [DllImport("wintrust.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
    static extern bool CryptCATAdminAcquireContext2(out IntPtr ctx, IntPtr sub, string algorithm, IntPtr policy, uint flags);
    [DllImport("wintrust.dll", ExactSpelling=true)] static extern bool CryptCATAdminReleaseContext(IntPtr ctx, uint flags);
    [DllImport("wintrust.dll", ExactSpelling=true, SetLastError=true)]
    static extern bool CryptCATAdminCalcHashFromFileHandle2(IntPtr ctx, Microsoft.Win32.SafeHandles.SafeFileHandle f, ref uint n, byte[] hash, uint flags);

    public static void CheckMembers(string catalog, string[] paths) {
        IntPtr cat = CryptCATOpen(catalog, 0, IntPtr.Zero, 0, 0);
        if (cat==IntPtr.Zero || cat==new IntPtr(-1)) throw new InvalidDataException("Windows could not read the catalog.");
        try {
            IntPtr context;
            if (!CryptCATAdminAcquireContext2(out context,IntPtr.Zero,"SHA256",IntPtr.Zero,0))
                throw new InvalidDataException("Windows catalog verifier unavailable.");
            try {
                foreach (string path in paths) {
                    if (String.Equals(catalog,path,StringComparison.OrdinalIgnoreCase)) continue;
                    using (var stream = File.OpenRead(path)) {
                        uint length = 32;
                        byte[] bytes = new byte[length];
                        if (!CryptCATAdminCalcHashFromFileHandle2(context,stream.SafeFileHandle,ref length,bytes,0) || length != bytes.Length)
                            throw new InvalidDataException("Windows could not check a catalog member.");
                        string tag = BitConverter.ToString(bytes).Replace("-","");
                        if (CryptCATGetMemberInfo(cat,tag)==IntPtr.Zero)
                            throw new InvalidDataException("The signed catalog does not cover " + Path.GetFileName(path) + ".");
                    }
                }
            } finally { CryptCATAdminReleaseContext(context,0); }
        } finally { CryptCATClose(cat); }
    }

    public static void Verify(string file, string catalog) {
        Signer info = new Signer();
        info.Size = (uint)Marshal.SizeOf(typeof(Signer));
        if (!SetupVerifyInfFileW(file,IntPtr.Zero,ref info))
            throw new InvalidDataException("Windows rejected the INF signature. SetupAPI " + Marshal.GetLastWin32Error().ToString("X8"));
        if (!String.Equals(Path.GetFileName(info.Catalog),Path.GetFileName(catalog),StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("The selected catalog does not match the INF signature.");
    }
}
"@
    }
    [StationInf4]::Verify($Inf,$Catalog)
    return $signature.SignerCertificate.GetNameInfo('SimpleName',$false)
}
function Assert-DriverMembers4([string]$Catalog,[string[]]$Paths) {
    if (!$Paths.Count -or !$Catalog){throw 'Empty driver package.'}
    [StationInf4]::CheckMembers($Catalog,$Paths)
}
function Test-DriverOrigin4([string]$Source){
    return $Source -ceq 'Windows Driver Store' -or
        ($Source -cmatch '^https://[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(?:/[-a-zA-Z0-9_./%]*)?\z' -and !$Source.Contains('..') -and
         $Source.Length -le 240 -and [uri]::IsWellFormedUriString($Source,[UriKind]::Absolute))
}
function Read-DriverInf4([string]$Path,[string]$Hardware){
    Assert-StudioGamePath $Path
    if ($Hardware -cnotmatch '^(?:PCI|USB|HDAUDIO|INTELAUDIO|ACPI)\\[A-Z0-9_&.-]{4,190}\z'){throw 'Supply the exact compatible hardware ID from inventory.'}
    if ([IO.FileInfo]::new($Path).Length -gt 16MB){throw 'INF is too large.'}
    $text=[IO.File]::ReadAllText($Path,[Text.Encoding]::Default)
    $info=[regex]::Match($text,'(?ims)^\s*\[Version\]\s*(.+?)(?=^\s*\[|\z)').Groups[1].Value
    $class=[regex]::Match($info,'(?im)^[ \t]*Class\s*=\s*([a-z0-9]+)\b').Groups[1].Value
    $version=[regex]::Match($info,'(?im)^[ \t]*DriverVer\s*=\s*[^,\r\n]+,\s*(\d{1,5}(?:\.\d{1,5}){3})\s*(?:;.*)?$').Groups[1].Value
    $cat=[regex]::Match($info,'(?im)^[ \t]*CatalogFile(?:\.NT(?:amd64)?)?\s*=\s*"?([a-z0-9._-]+\.cat)"?\s*(?:;.*)?$').Groups[1].Value
    if ($class -notin 'Display','Media','Net','System','HDC','SCSIAdapter' -or !$version -or !$cat -or
        $text -match '(?im)^\s*(?:FirmwareId|FirmwareVersion|FirmwareFilename)\s*=' -or
        $text -notmatch ('(?im)^[^;\r\n]*,\s*'+[regex]::Escape($Hardware)+'\s*(?:,|;|$)')){throw 'Firmware, an unsupported INF or an unmatched hardware ID requires separate review.'}
    $provider=[regex]::Match($info,'(?im)^[ \t]*Provider\s*=\s*["]?([^";\r\n]+)').Groups[1].Value.Trim()
    if ($provider -match '^%([A-Za-z0-9_.-]+)%\z'){
        $var=[regex]::Escape($Matches[1])
        $strings=[regex]::Match($text,'(?ims)^\s*\[Strings\]\s*(.+?)(?=^\s*\[|\z)').Groups[1].Value
        $provider=[regex]::Match($strings,'(?im)^[ \t]*'+$var+'\s*=\s*["]?([^";\r\n]+)').Groups[1].Value.Trim()
    }
    if (!$provider -or $provider.Length -gt 120 -or $provider -match '[\x00-\x1f%]'){throw 'Cannot determine the signed INF provider. Review locally.'}
    $version=([version]$version).ToString()
    $file=[IO.Path]::Combine([IO.Path]::GetDirectoryName($Path),$cat)
    Assert-StudioGamePath $file
    $signer=Assert-DriverSignature4 $Path $file
    return [pscustomobject]@{Version=$version;Class=$class;Signer=$signer;Catalog=$cat;Provider=$provider}
}
function Test-DriverMatch4($Meta,$Devices,[int]$Build,[switch]$Upgrade) {
    if ($Meta.Build -ne $Build -or $Build -lt 22000 -or $Meta.Architecture -cne 'amd64'){throw 'Driver package targets a different Windows build or architecture.'}
    $match=@($Devices|Where-Object {$_.IDs -contains $Meta.Hardware -and $_.Class -eq $Meta.Class})
    if ($match.Count -ne 1 -or $match[0].Provider -ine $Meta.Provider){throw 'No single hardware and provider match. Review locally.'}
    if ($Upgrade -and ($Meta.Source -ceq 'Windows Driver Store' -or $match[0].Fault -or $match[0].State -ne 'Installed' -or $Meta.Class -notin 'Display','Media','System' -or
        $match[0].Version -notmatch '^\d+(?:\.\d+){3}$' -or [version]$Meta.Version -le [version]$match[0].Version)){
        throw 'Use this package only for local recovery or review. No automatic downgrade or storage and network change.'
    }
    return $match[0]
}
function Get-DriverRecoveryMatch4($Meta,$Devices,[int]$Build){
    if ($Meta.Build -ne $Build -or $Build -lt 22000 -or $Meta.Architecture -cne 'amd64'){
        throw 'This offline package does not match the Windows build.'
    }
    # Before network bring-up a missing device may have no class or provider.
    # Permit the reviewed cache and local extraction only. The installer and WUA use IDs alone.
    $found=@($Devices | Where-Object {
        $_.IDs -contains $Meta.Hardware -or
            ($_.PSObject.Properties['RecoveryID'] -and $_.RecoveryID -and $_.RecoveryID -ceq $Meta.Hardware)
    })
    if ($found.Count -ne 1){throw 'Use a package for exactly one attached device.'}
    if ($found[0].State -ceq 'Error 28' -and !$found[0].Provider -and $found[0].Class -in 'Unknown',$Meta.Class){return $found[0]}
    return Test-DriverMatch4 $Meta $Devices $Build
}
function Export-DriverRecovery4([string]$File,[string]$Hash,[string]$Root,[switch]$Station) {
    $ErrorActionPreference='Stop'
    if ($Hash -cnotmatch '^[A-F0-9]{64}\z' -or $File -notmatch '\.zip\z'){throw 'Supply the approved ZIP and SHA-256.'}
    Assert-StudioGamePath $File
    Assert-StudioGamePath $Root -Folder
    $free=[IO.DriveInfo]::new($Root.Substring(0,3)).AvailableFreeSpace
    if ([IO.FileInfo]::new($File).Length -gt 2GB -or (Get-FileHash -LiteralPath $File).Hash -cne $Hash){
        throw 'Check the original ZIP and its independent SHA-256.'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[IO.Compression.ZipFile]::OpenRead($File)
    try {
        $size=($archive.Entries|Measure-Object -Property Length -Sum).Sum
        if (!$size -or $size -gt 4GB -or $size+[IO.FileInfo]::new($File).Length+32MB -gt $free){throw 'Check driver package size and free space.'}
    } finally {$archive.Dispose()}
    $tag=[guid]::NewGuid().ToString('N').Substring(0,10)
    # Catalog APIs can retain handles under Files. Publish the verified ZIP
    # last with a file rename. A partial folder has no usable Device.zip.
    $final="$Root\Driver-$($Hash.Substring(0,12))-$tag"
    if ((Test-Path -LiteralPath $final) -or [IO.Path]::GetDirectoryName($final) -ine $Root){throw 'Use a fresh destination.'}
    $null=New-Item -ItemType Directory -Path $final
    $stored="$final\Checking.part"
    [IO.File]::Copy($File,$stored,$false)
    $meta=Expand-DriverArchive4 $stored "$final\Files" $Hash
    $label='Hardware must be confirmed at the station.'
    if ($Station){
        Assert-StudioGameActor -Local
        $device=Get-DriverRecoveryMatch4 $meta @(Read-MaintenanceDevices4) ([Environment]::OSVersion.Version.Build)
        $label="Matched $($device.Name) / $($device.State). Use Device Manager only after local review."
    }
    $note=@(
        'StationDesk 4.1   /   Offline driver review'
        "$($meta.Provider)  $($meta.Version)   /   $($meta.Class)"
        "Windows amd64 build $($meta.Build)   /   $($meta.Hardware)"
        "Catalog signed by $($meta.Signer)"
        "Source  $($meta.Source)"
        "Approved ZIP SHA-256  $Hash"
        "Review Files\$($meta.Inf) and the matching signed catalog before use."
        'Check Device.zip against the release owner digest kept separately.'
        'In Windows, open StationDesk administrator tools, Servicing, Driver packages.'
        'Enter the approved ZIP hash, then review Device.zip on the physical station.'
        'WinPE support requires a separately approved storage or network driver.'
        'Keep the original boot media and previous driver. No driver has been installed.'
    )
    Assert-StudioGamePath $final -Folder
    Assert-StudioGamePath $stored
    if ((Get-FileHash -LiteralPath $stored).Hash -cne $Hash){throw 'The recovery copy changed during verification.'}
    [IO.File]::WriteAllLines("$final\READ-ME.txt",[string[]]$note,[Text.UTF8Encoding]::new($true))
    [IO.File]::Move($stored,"$final\Device.zip")
    return [pscustomobject]@{Path=$final;SHA256=$Hash;Driver=$meta;Detail=$label}
}
function Request-DriverRecovery4([string]$Cached='') {
    if ($ui.Demo -or (!$ui.Server -and !$ui.Admin) -or (Busy4)){throw 'Use the management server or physical station administrator tools.'}
    $digest=(FieldText driverHash).ToUpperInvariant()
    if ($digest -cnotmatch '^[A-F0-9]{64}\z'){throw 'Enter the independently approved driver ZIP SHA-256 first.'}
    if ($Cached){
        if ($ui.Server -or !$ui.Admin -or $Cached -cne $digest){throw 'Match the independent SHA-256 to this cached package before review.'}
        $file=Join-Path (Get-StationData4 Drivers) "$digest.zip"
        Assert-StudioGamePath $file
    } else {$file=Select-PublicFile4 'StationDesk driver package|*.zip'}
    if (!$file){return}
    $dest=if ($ui.Server){ChoosePath}else{'StationDesk Data on this station'}
    if (!$dest){return}
    $message="Copy and validate the signed package in a new recovery folder. No driver will be installed.`r`n`r`n$file`r`n$dest`r`n`r`nSHA-256  $digest"
    if (!(CheckPrompt 'Prepare local recovery files' $message)){return}
    if (Busy4){throw 'Wait for pending checks to finish.'}
    Run-Job4 DriverRecovery @{Path=$file;Hash=$digest;Root=$dest}
    Notice 'Checking the package signature and catalog members before local recovery.' $accent
}
function Draw-DriverRecovery4($parent){
    Entry $parent driverHash 'Approved ZIP SHA-256' $ui.DriverHash 0 64
    $ui.Fields.driverHash.Add_TextChanged({$ui.DriverHash=FieldText driverHash})
    $r=Panel $parent wrap '0,8,0,0'
    if ($ui.Server){
        Btn $r 'Prepare driver ZIP' makeDriver
        Btn $r 'Export recovery folder' driverRecovery
        if ($ui.Page -eq 'Servicing'){Btn $r 'Review and cache ZIP' distribute CacheDriver primary}
    } elseif ($ui.Admin){
        Btn $r 'Check local recovery ZIP' driverRecovery $null primary
        Btn $r 'Device Manager' deviceManager
    }
    if ($ui.RecoveryPath){
        Entry $parent lastRecovery 'Last verified recovery folder' $ui.RecoveryPath
        $ui.Fields.lastRecovery.IsReadOnly=$true
    }
}
function Assert-PackageLeaf4([string]$Name){
    if ($Name.Length -gt 175 -or $Name -cnotmatch '^[A-Za-z0-9_+(). -]+(?:/[A-Za-z0-9_+(). -]+)*\z' -or
        $Name -match '(?:^|/)(?:[. ]|(?:con|com[0-9]|prn|lpt[0-9]|aux|nul)(?:[./]|$))|[. ](?:/|$)' -or
        $Name -match '\.(?:ps1|cmd|bat|vbs|js|lnk|url|psm1|reg|msi|hta|scr)$'){throw 'Unsupported path in the driver package.'}
}
function New-DriverArchive4([string]$Inf,[string]$Hardware,[string]$Provider,[int]$Build,[string]$Source,[string]$Destination){
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $d=Read-DriverInf4 $Inf $Hardware
    if (!$Provider -or $Provider.Length -gt 120 -or $Provider -match '[\x00-\x1f]' -or $Build -lt 22000 -or
        !(Test-DriverOrigin4 $Source) -or $Provider -ine $d.Provider){throw 'Confirm the signed INF provider, Windows build and public vendor URL without login or query data.'}
    $folder=[IO.Path]::GetDirectoryName($Inf)
    $meta=[ordered]@{Inf=[IO.Path]::GetFileName($Inf);Hardware=$Hardware;Class=$d.Class;Version=$d.Version;Signer=$d.Signer
        Provider=$Provider;Build=$Build;Architecture='amd64';Source=$Source}
    Assert-StudioGamePath $Destination -MissingOK
    $paths=[Collections.Generic.Queue[string]]::new()
    $paths.Enqueue($folder)
    $files=@{}
    while ($paths.Count){
        foreach ($file in [IO.Directory]::EnumerateFileSystemEntries($paths.Dequeue())){
            $relative=$file.Substring($folder.Length+1).Replace('\','/')
            Assert-PackageLeaf4 $relative
            if([IO.Directory]::Exists($file)){Assert-StudioGamePath $file -Folder;$paths.Enqueue($file);continue}
            Assert-StudioGamePath $file
            if (($relative -match '\.inf$' -and $file -ine $Inf) -or $relative -eq 'driver.json'){throw 'Use a clean extracted package containing only one INF.'}
            $files[$relative]=$file
        }
    }
    if ($Destination -notmatch '\.zip\z' -or $Destination.StartsWith("$folder\",[StringComparison]::OrdinalIgnoreCase) -or
        $files.Count -gt 11999 -or !$files.Count){throw 'Choose a new ZIP outside a supported driver folder.'}
    $total=0L
    foreach($path in $files.Values){
        $size=[IO.FileInfo]::new($path).Length
        $total+=$size
        if ($size -gt 2GB -or $total -gt 4GB-4096){throw 'The package is too large for controlled staging.'}
    }
    Assert-DriverMembers4 "$folder\$($d.Catalog)" ([string[]]$files.Values)
    $zip=[IO.Compression.ZipFile]::Open($Destination,'Create')
    try {
        $manifest=$zip.CreateEntry('driver.json')
        $str=$manifest.Open()
        try {$bytes=[Text.Encoding]::UTF8.GetBytes(($meta|ConvertTo-Json -Compress));$str.Write($bytes,0,$bytes.Length)}finally{$str.Dispose()}
        foreach($key in $files.Keys){$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$files[$key],$key,'Fastest')}
    } finally {$zip.Dispose()}
    if ([IO.FileInfo]::new($Destination).Length -gt 2GB){throw 'Package exceeds 2 GiB. Keep for separate local review only.'}
    [pscustomobject]@{Path=$Destination;SHA256=(Get-FileHash -LiteralPath $Destination).Hash;Driver=$meta}
}
function Expand-DriverArchive4([string]$Archive,[string]$Folder,[string]$Digest){
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Assert-StudioGamePath $Archive
    Assert-StudioGamePath $Folder -MissingOK -Folder
    if ($Digest -cnotmatch '^[A-F0-9]{64}\z' -or (Get-FileHash -LiteralPath $Archive).Hash -cne $Digest -or [IO.FileInfo]::new($Archive).Length -gt 2GB){throw 'Driver archive hash or size mismatch.'}
    $zip=[IO.Compression.ZipFile]::OpenRead($Archive)
    try{
        $total=0L;$names=@{}
        if($zip.Entries.Count -gt 12000){throw 'Driver package contains too many files.'}
        foreach($e in $zip.Entries){
            $leaf=$e.FullName;Assert-PackageLeaf4 $leaf
            $total+=$e.Length
            if ($names.ContainsKey($leaf) -or $total -gt 4GB -or $e.Length -gt 2GB -or "$Folder\$leaf".Length -gt 245){throw 'Duplicate, oversized or long driver path.'}
            $names[$leaf]=$true
        }
        if (!$names['driver.json'] -or @($names.Keys|Where-Object {$_ -match '\.inf$'}).Count -ne 1){throw 'Missing driver manifest or multiple INF files.'}
        $null=New-Item -ItemType Directory -Path $Folder
        foreach($e in $zip.Entries){
            $target=[IO.Path]::Combine($Folder,$e.FullName.Replace('/','\'))
            $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e,$target,$false)
        }
    } finally {$zip.Dispose()}
    $meta=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes "$Folder\driver.json" 4096))|ConvertFrom-Json
    if ($meta.Inf -cnotmatch '^[A-Za-z0-9_.-]+\.inf\z' -or !$meta.Provider -or $meta.Provider -match '[\x00-\x1f]' -or
        $meta.Architecture -cne 'amd64' -or [string]$meta.Build -cnotmatch '^[2-9][0-9]{4}\z' -or [int]$meta.Build -lt 22000 -or !(Test-DriverOrigin4 $meta.Source)){throw 'Invalid driver provenance.'}
    $inf=Read-DriverInf4 "$Folder\$($meta.Inf)" $meta.Hardware
    if ($meta.Provider -ine $inf.Provider){throw 'Driver provider differs from the signed INF.'}
    $paths=@(foreach($name in $names.Keys){if ($name -cne 'driver.json'){[IO.Path]::Combine($Folder,$name.Replace('/','\'))}})
    Assert-DriverMembers4 "$Folder\$($inf.Catalog)" $paths
    foreach($key in 'Class','Version','Signer'){if ($meta.$key -cne $inf.$key){throw 'Driver metadata and signed package differ.'}}
    return $meta
}
function Read-DriverArchive4([string]$Archive,[string]$Root,[string]$Digest){
    Assert-StudioGamePath $Root -Folder
    $temp=Join-Path $Root ('Review-'+[guid]::NewGuid().ToString('N'))
    if (Test-Path -LiteralPath $temp){throw 'Choose an empty review directory.'}
    try {return Expand-DriverArchive4 $Archive $temp $Digest}
    finally {
        if ([IO.Directory]::Exists($temp)){
            $target=(Resolve-Path -LiteralPath $temp).Path
            if ($target -ine $temp -or [IO.Path]::GetDirectoryName($target) -ine $Root -or [IO.Path]::GetFileName($target) -cnotmatch '^Review-[0-9a-f]{32}\z'){throw 'Unexpected driver review directory.'}
            Assert-StudioGamePath $target -Folder
            $queue=[Collections.Generic.Queue[string]]::new()
            $queue.Enqueue($target)
            while ($queue.Count){
                foreach($child in [IO.Directory]::EnumerateFileSystemEntries($queue.Dequeue())){
                    if ([IO.File]::GetAttributes($child) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in the driver review folder.'}
                    if ([IO.Directory]::Exists($child)){$queue.Enqueue($child)}
                }
            }
            Remove-Item -LiteralPath $target -Recurse -Force
        }
    }
}
function Install-DriverCache4([string]$File,[string]$Hash) {
    $dir=Get-StationData4 Drivers -Create
    $meta=Read-DriverArchive4 $File $dir $Hash
    $match=Get-DriverRecoveryMatch4 $meta @(Read-MaintenanceDevices4) ([Environment]::OSVersion.Version.Build)
    $cache="$dir\$Hash.zip"
    if (![IO.File]::Exists($cache)){[IO.File]::Copy($File,$cache,$false)}
    if ((Get-FileHash -LiteralPath $cache).Hash -cne $Hash){throw 'Local driver cache changed.'}
    $index="$dir\$Hash.json"
    Write-StudioGameBytes $index ([Text.Encoding]::UTF8.GetBytes(($meta|ConvertTo-Json -Compress))) -Replace:([IO.File]::Exists($index))
    if ($match.State -ceq 'Error 28'){return "Cached $($meta.Provider) $($meta.Version) for $($match.Name). Needs local action. Review the signed package on the PC."}
    return "Verified $($meta.Provider) $($meta.Version) for $($match.Name). Current $($match.Version). Read hardware to review installation."
}
function Get-CachedDrivers4($Devices) {
    $dir=Get-StationData4 Drivers
    if (![IO.Directory]::Exists($dir)){return}
    foreach($file in @(Get-ChildItem -LiteralPath $dir -File -Filter '*.json'|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 12)){
        $hash=$file.BaseName
        if ($hash -cnotmatch '^[A-F0-9]{64}\z'){continue}
        $meta=[Text.Encoding]::UTF8.GetString((Read-StudioGameBytes $file.FullName 4096))|ConvertFrom-Json
        $state='Recovery / review'
        try {$null=Test-DriverMatch4 $meta $Devices ([Environment]::OSVersion.Version.Build) -Upgrade;$state='Available'}catch{}
        New-MaintenanceRow4 'Cached driver' $state "$hash   /   $($meta.Hardware)   /   $($meta.Provider) $($meta.Version)   /   $($meta.Source)"
    }
}
function Install-CachedDriver4([string]$Hash,$Devices) {
    if ($Hash -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid driver hash.'}
    $dir=Get-StationData4 Drivers
    $temp="$dir\Install-$([guid]::NewGuid().ToString('N'))"
    $meta=Expand-DriverArchive4 "$dir\$Hash.zip" $temp $Hash
    $current=Test-DriverMatch4 $meta $Devices ([Environment]::OSVersion.Version.Build) -Upgrade
    $StationJob4.Hardware=$meta.Hardware;$StationJob4.Version=$meta.Version;$StationJob4.Provider=$meta.Provider
    if ($current.InfName -notmatch '^oem[0-9]+\.inf\z'){throw 'Export the working driver locally before changing this device.'}
    $backup="$dir\Recovery-$($StationJob4.Id)"
    $null=New-Item -ItemType Directory -Path $backup
    $pnputil=Join-Path ([Environment]::SystemDirectory) 'pnputil.exe'
    $null=& $pnputil /export-driver $current.InfName $backup
    if ($LASTEXITCODE -ne 0 -or !@(Get-ChildItem -LiteralPath $backup -File -Recurse -Filter '*.inf').Count){throw 'Cannot export the current driver. Installation cancelled.'}
    $wua=New-Object -ComObject Microsoft.Update.Session
    if($wua.CreateUpdateInstaller().IsBusy -ne $false){throw 'Windows Update is busy.'}
    Assert-MaintenanceIdle4
    Assert-JobTime4
    Set-StationJob4 Installing 'Installing a verified local driver. Previous package exported.'
    $null=& $pnputil /add-driver "$temp\$($meta.Inf)" /install
    $code=$LASTEXITCODE
    if ($code -notin 0,3010){throw "PnPUtil returned $code. Check Device Manager and the recovery folder."}
    if ($code -eq 3010 -or (Test-MaintenanceRestart4)){return 'Restart required. Confirm separately and verify the active driver.'}
    Set-StationJob4 Verifying 'Verifying the active driver and device health.'
    if (!(Test-ActiveDriver4 @(Read-MaintenanceDevices4) $StationJob4)){throw 'Windows did not activate the reviewed driver. Inspect Device Manager.'}
    return "Active $($meta.Provider) $($meta.Version) verified. Check display, sound, network and games locally."
}
function Open-DriverTool4([string]$Vendor) {
    $exe=switch ($Vendor){
        NVIDIA {'C:\Program Files\NVIDIA Corporation\NVIDIA app\CEF\NVIDIA app.exe'}
        AMD {'C:\Program Files\AMD\CNext\CNext\RadeonSoftware.exe'}
        Intel {'C:\Program Files (x86)\Intel\Driver and Support Assistant\DSATray.exe'}
        default {throw 'Unsupported vendor.'}
    }
    Assert-StudioGamePath $exe
    $sig=Get-AuthenticodeSignature -LiteralPath $exe
    $company=switch($Vendor){AMD{'Advanced Micro Devices'};NVIDIA{'NVIDIA'};Intel{'Intel'}}
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -notlike "$company*"){throw 'Check the vendor signature.'}
    Start-Process -FilePath $exe -WorkingDirectory ([IO.Path]::GetDirectoryName($exe)) -WindowStyle Normal
    'Needs local action. Confirm the detected model and review updates in the vendor tool.'
}
function Draw-WindowsDrivers4($parent,$Record){
    $scan=$Record.ScanWindows
    $p=Card $parent 'Windows driver offers' 'Compare the installed version, device and source before choosing one update path. Firmware always requires separate local review.'
    if (!$scan){Txt $p 'Scan Windows Update to see offers from the configured source.' 13 $muted;return}
    if (!$scan.Ok){Txt $p $scan.Text 13 $bad;return}
    $offers=@($scan.Rows|Where-Object Name -in 'Driver','Firmware / BIOS')
    $ready=$scan.At -le (Get-Date) -and ((Get-Date)-$scan.At).TotalMinutes -le 15 -and $scan.Rows.Name -notcontains 'More results'
    $source=@($scan.Rows|Where-Object Name -eq Source|ForEach-Object Detail)
    Txt $p "$($scan.At.ToString('HH:mm'))    $($source -join ' ')" 13 $muted
    if (!$ready){Txt $p 'Incomplete or expired scan. Check Windows Update locally and scan again.' 13 $accent}
    if (!$offers.Count -and $ready){Txt $p 'Windows returned no visible driver or firmware offers.' 13 $muted}
    foreach ($row in $offers){
        Rule $p
        $approved=$ready -and $row.Name -ceq 'Driver' -and (Test-MaintenanceToken4 $row.Status)
        Pair $p $row.Name $(if($approved){'Available'}else{'Local review'}) $(if($approved){$violet}else{$accent})
        Txt $p $row.Detail 13 $muted
        if ($approved){
            $tools=Panel $p wrap '0,6,0,0'
            $key=Get-MaintenanceKey4 (Get-Seat4 $ui.Focus)
            Btn $tools 'Review Windows driver pilot' service4 @{Key=$key;Action='InstallWindows';Token=$row.Status;At=$scan.At} tiny
            if ($ui.Server -and $ui.Ledger.Count -and (Test-QualifiedPilot4 $row (Get-RolloutHardware4 $Record))){
                Btn $tools 'Roll out to selection' jobs4 @{Action='Rollout';Token=$row.Status} primary
            }
        }
    }
}
function Copy-DriverDigest4([string]$Digest) {
    if ($ui.Demo){Notice 'Isolated preview. Clipboard actions are disabled.' $accent;return}
    if ($Digest -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid cached ZIP SHA-256.'}
    [Windows.Clipboard]::SetText($Digest)
    Notice 'Copied the cached ZIP SHA-256. Compare it with the independently approved value.' $good
}
function Draw-DriverDesk4($parent,$Record) {
    $panel=Card $parent 'Offline drivers' 'Prepare a signed driver ZIP here or from Hardware. Cache it before reviewing installation. Windows chooses the best match. Keep storage and Ethernet recovery media locally.'
    Draw-DriverRecovery4 $panel
    Draw-WindowsDrivers4 $parent $Record
    if (!$Record.Hardware.Ok){Txt $panel 'Read hardware to check devices, vendor tools and cached packages.' 13 $muted;return}
    $key=Get-MaintenanceKey4 (Get-Seat4 $ui.Focus)
    Draw-VendorTools4 $parent $Record.Hardware.Rows
    foreach($row in @($Record.Hardware.Rows|Where-Object Name -eq 'Cached driver')){
        $details=[Windows.Controls.TextBox]::new()
        $details.IsReadOnly=$true;$details.TextWrapping='Wrap';$details.Text=$row.Detail
        $details.FontSize=13;$details.Foreground=$muted;$details.Margin='0,5,8,6'
        [Windows.Automation.AutomationProperties]::SetName($details,'Cached driver details')
        Put $panel $details
        if ($row.Status -ne 'Available'){Txt $panel 'Local recovery or review only' 13 $accent Normal '0,0,0,6'}
        # Snapshot this row's digest on its own button. Never populate the independent approval field.
        $token=[regex]::Match($row.Detail,'^([A-F0-9]{64}) ').Groups[1].Value
        if (!$token){continue}
        $tools=Panel $panel wrap
        $copy=[Windows.Controls.Button]::new();$copy.Content='Copy SHA-256';$copy.Tag=$token
        $copy.ToolTip="Copy the cached ZIP digest beginning $($token.Substring(0,12))."
        [Windows.Automation.AutomationProperties]::SetName($copy,$copy.Content)
        [Windows.Automation.AutomationProperties]::SetHelpText($copy,$copy.ToolTip)
        $copy.Add_Click({
            param($sender,$eventArgs)
            try {Copy-DriverDigest4 $sender.Tag}
            catch {Notice 'Could not copy the SHA-256. Select it in the package details and press Ctrl+C.' $bad}
        })
        Put $tools $copy
        if ($row.Status -eq 'Available'){
            Btn $tools 'Review offline pilot' service4 @{Key=$key;Action='InstallDriver';Token=$token;At=$Record.Hardware.At}
            if ($ui.Server -and $ui.Ledger.Count -and (Test-QualifiedPilot4 $row (Get-RolloutHardware4 $Record))){
                Btn $tools 'Roll out to selection' jobs4 @{Action='Rollout';Type='InstallDriver';Token=$token} primary
            }
        }elseif (!$ui.Server -and $ui.Admin){
            Btn $tools 'Check cached recovery ZIP' driverRecovery $token
        }
    }
}
function Assert-DriverReview4($Record,$Request) {
    $hw=$Record.Hardware
    if (!$hw.Ok -or $Request.At -ne $hw.At -or $hw.At -gt (Get-Date) -or ((Get-Date)-$hw.At).TotalMinutes -gt 15 -or $Request.Token -cnotmatch '^[A-F0-9]{64}\z'){
        throw 'Refresh the hardware inventory and driver cache before approval.'
    }
    $row=@($hw.Rows|Where-Object {$_.Name -eq 'Cached driver' -and $_.Status -eq 'Available' -and $_.Detail.StartsWith($Request.Token+' ')})
    if ($row.Count -ne 1){throw 'Driver cache changed. Confirm the exact package.'}
    return $row[0]
}
