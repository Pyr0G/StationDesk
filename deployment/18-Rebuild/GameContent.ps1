#Requires -Version 5.1
<#
Dot-source on the packaging host or in x64 WinPE. No changes on load.
Only package a NEW, clean install verified with its official launcher, before
any player has run the game. Close launchers first. Never point this at a
personal installation. The operator must attest this with -VerifiedCleanSource.
Use an existing, trusted, empty or versioned GameContent directory. Keep the
returned ManifestHash in the release inventory, independent of the package.
Runtime files and archives only. No account data, launcher state, anti-cheat
drivers or loose settings. Complete the installation and verify it through
each official launcher on hardware. Interrupted copies remain in a new
.pending-* directory and never replace an existing game.
#>

function Get-GameLayout18([string]$Game) {
    switch ($Game) {
        'CS2' {
            [pscustomobject]@{
                Game='CS2'; Source='Counter-Strike Global Offensive'
                Target='Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive'
                Allowed='^game\\(bin|core|csgo|csgo_core|csgo_imported|csgo_lv)\\'
                Binary='game\bin\win64\cs2.exe'; Archive='^game\\csgo\\pak[0-9]+_[0-9]+\.vpk\z'
                Required=@('game\csgo\gameinfo.gi')
            }
        }
        'VALORANT' {
            [pscustomobject]@{
                Game='VALORANT'; Source='VALORANT\live'; Target='Riot Games\VALORANT\live'
                Allowed='^((Engine|ShooterGame)\\(Binaries|Content|Plugins)\\|VALORANT\.exe\z)'
                Binary='ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe'
                Required=@('VALORANT.exe')
                Archive='^ShooterGame\\Content\\Paks\\.+\.(pak|ucas)\z'
            }
        }
        'Fortnite' {
            [pscustomobject]@{
                Game='Fortnite'; Source='Fortnite'; Target='Users\User\Epic Games\Fortnite'
                Allowed='^(Engine|FortniteGame)\\(Binaries|Content|Plugins)\\'
                Binary='FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
                Required=@()
                Archive='^FortniteGame\\Content\\Paks\\.+\.(pak|ucas)\z'
            }
        }
        default {throw 'Expected CS2, VALORANT or Fortnite.'}
    }
}

function Test-GameWimFile18([string]$Path) {
    # On a DISM mount, WIM-backed regular files carry IO_REPARSE_TAG_WIM.
    # Read the tag of the leaf itself, without following a link. Avoid
    # starting a separate process for every game file during read-back.
    if (!('StationDesk.GameWimFile18' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace StationDesk {
    public static class GameWimFile18 {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct FindData {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Written;
            public uint High, Low, ReparseTag, Reserved;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern IntPtr FindFirstFileW(string path, out FindData item);
        [DllImport("kernel32.dll", ExactSpelling = true)]
        private static extern bool FindClose(IntPtr h);
        public static bool Check(string path) {
            FindData data;
            IntPtr h = FindFirstFileW(path, out data);
            if (h == new IntPtr(-1)) return false;
            try {
                return (data.Attributes & 0x410) == 0x400 && data.ReparseTag == 0x80000008;
            } finally { FindClose(h); }
        }
    }
}
'@ -ErrorAction Stop
    }
    return [StationDesk.GameWimFile18]::Check($Path)
}

function Assert-GameItem18([IO.FileAttributes]$Attributes,[string]$MountedLeaf) {
    if (!($Attributes -band [IO.FileAttributes]::ReparsePoint)) {return}
    if ($MountedLeaf -and !($Attributes -band [IO.FileAttributes]::Directory) -and (Test-GameWimFile18 $MountedLeaf)) {return}
    throw 'Links in a game path are not supported.'
}

function Assert-GamePath18([string]$Path,[switch]$File,[switch]$Create,[switch]$MountedLeaf) {
    # Walk from a local drive root downward before opening each component.
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2).Contains(':') -or
        $Path -match '[\x00-\x1f"<>|*?/]|~[0-9]|\\\\' -or $Path -match '\\(\.\.?|[^\\]*[ .])(?:\\|\z)') {
        throw 'Use an absolute, plain local game path.'
    }
    $base=$Path.Substring(0,3)
    if ([IO.DriveInfo]::new($base).DriveType -notin 'Fixed','Removable') {throw 'Use a local game drive.'}
    $current=$base
    $rest=$Path.Substring(3).TrimEnd('\')
    if (!$rest -and $File) {throw 'Expected a file.'}
    if ($rest) {
        foreach ($part in $rest.Split('\')) {
            if (!$part -or $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|\z)') {throw 'Invalid game path component.'}
            $current=[IO.Path]::Combine($current,$part)
            if ($Create -and ![IO.Directory]::Exists($current)) {[void][IO.Directory]::CreateDirectory($current)}
            $attrs=[IO.File]::GetAttributes($current)
            $wantFile=$File -and ($current -ieq $Path)
            if ($wantFile -and $MountedLeaf -and !$Create) {Assert-GameItem18 $attrs $current}
            else {Assert-GameItem18 $attrs}
            if ([bool]($attrs -band [IO.FileAttributes]::Directory) -eq $wantFile) {throw 'Unexpected file type in a game path.'}
        }
    }
    return $current
}

function Assert-GameExecutable18([string]$Path) {
    # Reject placeholders and mislabeled non-x64 files. The official launcher
    # remains responsible for confirming the build, signatures and updates.
    $reader=[IO.BinaryReader]::new([IO.File]::Open($Path,'Open','Read','Read'))
    try {
        if ($reader.BaseStream.Length -ge 90 -and $reader.ReadUInt16() -eq 0x5A4D) {
            $reader.BaseStream.Position=60
            $offset=$reader.ReadUInt32()
            if ($offset -ge 64 -and $offset -le ($reader.BaseStream.Length-26)) {
                $reader.BaseStream.Position=$offset
                if ($reader.ReadUInt32() -eq 0x4550 -and $reader.ReadUInt16() -eq 0x8664) {
                    $reader.BaseStream.Position=$offset+24
                    if ($reader.ReadUInt16() -eq 0x20B) {return}
                }
            }
        }
        throw "Expected an x64 Windows game executable at $Path"
    } finally {$reader.Dispose()}
}

function Get-GameRows18($Layout,[string]$Root,[switch]$Strict,[switch]$MountedImage,
                         [Collections.IDictionary]$Assets,[switch]$AssetsOnly,[switch]$WithDefaults) {
    $dirs=[Collections.Generic.Stack[string]]::new()
    $dirs.Push($Root)
    $found=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    $archive=$false
    while ($dirs.Count) {
        $dir=$dirs.Pop()
        $items=[IO.DirectoryInfo]::new($dir).GetFileSystemInfos()
        if ($Strict -and !$items.Length) {throw 'Unexpected empty directory in game package.'}
        foreach ($item in $items) {
            if ($MountedImage -and $item -is [IO.FileInfo]) {Assert-GameItem18 $item.Attributes $item.FullName}
            else {Assert-GameItem18 $item.Attributes}
            $rel=$item.FullName.Substring($Root.Length+1)
            if ($item.Name -match '[\x00-\x1f:<>|*?"/]|~[0-9]|[ .]\z|^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|\z)') {
                throw 'Invalid name in game directory.'
            }
            $ignore=$item.Name -match '^(\.|Saved$|SaveGames$|Logs?$|Cache$|Config$|cfg$|userdata$|Screenshots$|Workshop$|addons$|custom$|demos$|profiles?$|temp$|Account[s]?$|WebCache|CrashDumps$|PersistentDownloadDir$)'
            # Only the read-back of an explicitly pinned CS2 image may
            # traverse this folder. Never collect loose player settings.
            $defaultFile=$false
            if ($WithDefaults -and $MountedImage -and $Layout.Game -ceq 'CS2') {
                if ($rel -ceq 'game\csgo\cfg' -and $item -is [IO.DirectoryInfo]) {$ignore=$false}
                if ($rel.StartsWith('game\csgo\cfg\',[StringComparison]::OrdinalIgnoreCase)) {
                    if ($rel -cnotin 'game\csgo\cfg\autoexec.cfg','game\csgo\cfg\event.cfg' -or
                        $item -isnot [IO.FileInfo]) {throw 'Unexpected file or directory in CS2 defaults.'}
                    $defaultFile=$true
                }
            }
            if ($item -is [IO.DirectoryInfo] -and !$ignore) {$dirs.Push($item.FullName);continue}
            # Include only known runtime files and engine assets. Exclude all
            # account/launcher metadata and loose player configs, including
            # Steam appmanifest files and Epic's .egstore working directory.
            $asset=$item.Extension -match '^\.(exe|dll|vpk|pak|ucas|utoc|sig|uasset|ubulk|uexp|bk2|bik|wem|bnk|pck|locres|locmeta|ushaderbytecode|ushadercode|vcs|ttf|otf|webm|mp4|vtex_c|vmat_c|vmdl_c|vmap_c)\z'
            if ($Layout.Game -eq 'CS2' -and $rel -match '^game\\(csgo|core|csgo_core|csgo_imported|csgo_lv)\\(gameinfo\.gi|steam\.inf)\z') {$asset=$true}
            $supplement=$Assets -and $Assets.Contains($rel)
            if ($ignore -or (!$defaultFile -and !$supplement -and ($AssetsOnly -or $rel -notmatch $Layout.Allowed -or !$asset))) {
                if ($Strict) {throw 'Unexpected file or directory in game package.'}
                continue
            }
            if ($found.ContainsKey($rel)) {throw 'Duplicate game path.'}
            if ($item.Length -gt 0 -and $rel -match $Layout.Archive) {$archive=$true}
            $found.Add($rel,$item)
        }
    }
    if (!$AssetsOnly) {
        if (!$found.ContainsKey($Layout.Binary) -or !$found[$Layout.Binary].Length -or !$archive) {
            throw "Missing $($Layout.Game) game executable or archives."
        }
        foreach ($required in $Layout.Required) {
            if (!$found.ContainsKey($required) -or !$found[$required].Length) {throw "Missing $($Layout.Game) file $required"}
        }
    }
    foreach ($name in $found.Keys) {
        if ($name -notmatch $Layout.Archive) {continue}
        if ($name -match '\.vpk\z') {
            $index=$name -replace '_[0-9]+\.vpk\z','_dir.vpk'
        } elseif ($name -match '\.ucas\z') {
            $index=[IO.Path]::ChangeExtension($name,'.utoc')
            # A split Unreal container can share the parent table of contents.
            if (!$found.ContainsKey($index)) {$index=$index -replace '_s[0-9]+\.utoc\z','.utoc'}
        } else {continue}
        if (!$found.ContainsKey($index) -or !$found[$index].Length) {throw "Missing $($Layout.Game) container index $index"}
    }
    if (!$AssetsOnly) {Assert-GameExecutable18 $found[$Layout.Binary].FullName}
    $keys=[string[]]$found.Keys
    [array]::Sort($keys,[StringComparer]::Ordinal)
    foreach ($rel in $keys) {
        [pscustomobject]@{Path=$rel;Source=$found[$rel].FullName;Length=$found[$rel].Length}
    }
}

function Get-GameHash18([string]$Source,[string]$Destination,[switch]$MountedImage) {
    # Hash the bytes being copied. FileStream copies only the unnamed stream.
    $sha=[Security.Cryptography.SHA256]::Create()
    $reader=$writer=$crypto=$null
    try {
        $null=Assert-GamePath18 $Source -File -MountedLeaf:$MountedImage
        $reader=[IO.File]::Open($Source,'Open','Read','Read')
        if ($Destination) {
            $null=Assert-GamePath18 ([IO.Path]::GetDirectoryName($Destination)) -Create
            $writer=[IO.File]::Open($Destination,'CreateNew','Write','None')
            $crypto=[Security.Cryptography.CryptoStream]::new($reader,$sha,[Security.Cryptography.CryptoStreamMode]::Read)
            $crypto.CopyTo($writer,1MB)
            $writer.Flush($true)
            $hash=$sha.Hash
        } else {$hash=$sha.ComputeHash($reader)}
        return [BitConverter]::ToString($hash).Replace('-','')
    } finally {
        if ($writer) {$writer.Dispose()}
        if ($crypto) {$crypto.Dispose()}
        if ($reader) {$reader.Dispose()}
        $sha.Dispose()
    }
}

function Invoke-GameFiles18($Layout,[object[]]$Rows,[string]$Target,[string[]]$Manifest,[switch]$MountedImage) {
    $lines=[Collections.Generic.List[string]]::new()
    $lines.Add("StationDesk GameContent 1 $($Layout.Game)")
    if ($Manifest -and ($Manifest.Count -ne ($Rows.Count+1) -or $Manifest[0] -cne $lines[0])) {throw 'Incorrect game manifest or file count.'}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $total=[long]($Rows | Measure-Object Length -Sum).Sum
    $done=0L
    try {
        foreach ($row in $Rows) {
            if ($timer.ElapsedMilliseconds -gt 1000) {
                Write-Progress -Activity "Verify $($Layout.Game) game content" -Status "$($lines.Count) / $($Rows.Count) files" -PercentComplete ([int](100.0*$done/$total))
                $timer.Restart()
            }
            $outFile=if ($Target) {[IO.Path]::Combine($Target,$row.Path)} else {''}
            $hash=Get-GameHash18 $row.Source $outFile -MountedImage:$MountedImage
            $line="$hash  $($row.Length)  $($row.Path)"
            if ($Manifest -and $Manifest[$lines.Count] -cne $line) {throw "Game manifest mismatch for $($row.Path)"}
            if ($outFile -and ((Get-GameHash18 $outFile) -cne $hash -or [IO.FileInfo]::new($outFile).Length -ne $row.Length)) {
                throw "Game read-back failed for $($row.Path)"
            }
            $lines.Add($line)
            $done+=$row.Length
        }
    } finally {Write-Progress -Activity "Verify $($Layout.Game) game content" -Completed}
    return $lines.ToArray()
}

function Get-GameStagePath18([string]$Destination) {
    # Keep temporary names short for Windows PowerShell path limits. Stage
    # under the final parent so the files inherit the intended permissions.
    $leaf='.pending-'+[guid]::NewGuid().ToString('N').Substring(0,12)
    [IO.Path]::Combine([IO.Path]::GetDirectoryName($Destination),$leaf)
}

function New-GameStage18([string]$Destination,[long]$Bytes) {
    if ([IO.DriveInfo]::new($Destination.Substring(0,3)).AvailableFreeSpace -lt $Bytes) {throw 'Insufficient space for game files.'}
    $parent=Assert-GamePath18 ([IO.Path]::GetDirectoryName($Destination)) -Create
    if (Test-Path -LiteralPath $Destination -ErrorAction Stop) {throw "Game destination exists. No overwrite at $Destination"}
    $stage=Get-GameStagePath18 $Destination
    if (Test-Path -LiteralPath $stage -ErrorAction Stop) {throw 'Temporary game destination already exists.'}
    return Assert-GamePath18 $stage -Create
}

function New-GameContentPackage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Game,[Parameter(Mandatory)][string]$Source,
          [Parameter(Mandatory)][string]$ContentRoot,[switch]$VerifiedCleanSource)
    $ErrorActionPreference='Stop'
    if (!$VerifiedCleanSource) {throw 'Require a fresh launcher-verified install before first play. Never package personal installations.'}
    $layout=Get-GameLayout18 $Game
    $root=Assert-GamePath18 $ContentRoot
    $src=Assert-GamePath18 $Source
    if (!$src.EndsWith(('\'+$layout.Source),[StringComparison]::OrdinalIgnoreCase) -or
        ($root+'\').StartsWith(($src+'\'),[StringComparison]::OrdinalIgnoreCase)) {throw 'Incorrect or overlapping game source directory.'}
    $dest=[IO.Path]::Combine($root,$layout.Game)
    $rows=@(Get-GameRows18 $layout $src)
    $bytes=[long]($rows | Measure-Object Length -Sum).Sum
    $stage=New-GameStage18 $dest $bytes
    $data=Assert-GamePath18 "$stage\Files" -Create
    $lines=@(Invoke-GameFiles18 $layout $rows $data)
    $manifest="$stage\SHA256SUMS.txt"
    $utf8=[Text.UTF8Encoding]::new($false,$true)
    $stream=[IO.File]::Open($manifest,'CreateNew','Write','None')
    try {
        $writer=[IO.StreamWriter]::new($stream,$utf8)
        try {foreach ($line in $lines) {$writer.WriteLine($line)}} finally {$writer.Dispose()}
    } finally {$stream.Dispose()}
    $separator=[Environment]::NewLine
    if (([IO.File]::ReadAllLines($manifest,$utf8) -join $separator) -cne ($lines -join $separator)) {throw 'Failed manifest read-back.'}
    $hash=Get-GameHash18 $manifest
    [IO.Directory]::Move($stage,$dest)
    [pscustomobject]@{Game=$layout.Game; ManifestHash=$hash; Files=$rows.Count; Bytes=$bytes; Destination=$dest}
}

function Assert-GameMount18([string]$Mount) {
    $target=Assert-GamePath18 $Mount
    $win=[IO.Path]::Combine($target,'Windows')
    if ($win -in @($env:SystemRoot,[Environment]::GetFolderPath('Windows'))) {throw 'Only apply to offline Windows.'}
    foreach ($hive in 'SYSTEM','SOFTWARE') {
        $file=Assert-GamePath18 "$win\System32\config\$hive" -File -MountedLeaf
        # Also reject an alias for a live or concurrently serviced installation.
        $handle=[IO.File]::Open($file,'Open','Read','None')
        $handle.Dispose()
    }
    return $target
}

function Read-GameManifest18($Layout,[string]$ContentRoot,[string]$ExpectedManifestHash,[switch]$Installed,[switch]$Supplement) {
    $root=Assert-GamePath18 $ContentRoot
    $pkg=Assert-GamePath18 ([IO.Path]::Combine($root,$Layout.Game))
    $manifest=Assert-GamePath18 "$pkg\SHA256SUMS.txt" -File
    if ([IO.FileInfo]::new($manifest).Length -gt 64MB) {throw 'Unexpected game manifest size.'}
    $data=''
    if (!$Installed) {
        if ([IO.Directory]::GetFileSystemEntries($pkg).Count -ne 2) {throw 'Unexpected game package layout.'}
        $data=Assert-GamePath18 "$pkg\Files"
    }
    $buffer=[IO.File]::ReadAllBytes($manifest)
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$digest=[BitConverter]::ToString($sha.ComputeHash($buffer)).Replace('-','')} finally {$sha.Dispose()}
    if ($ExpectedManifestHash -and $ExpectedManifestHash -ine $digest) {throw 'Game manifest hash mismatch.'}
    $lines=[Text.UTF8Encoding]::new($false,$true).GetString($buffer) -split '\r?\n'
    $kind=if ($Supplement) {'GameAssets'} else {'GameContent'}
    if ($lines.Count -lt 4 -or $lines[-1].Length -or
        ![string]::Equals($lines[0],"StationDesk $kind 1 $($Layout.Game)",[StringComparison]::Ordinal)) {throw 'Invalid game manifest.'}
    $lines=$lines[0..($lines.Count-2)]
    [pscustomobject]@{Package=$pkg;Data=$data;Hash=$digest;Lines=$lines}
}

function Get-GameAssetIndex18([string]$Game,[string[]]$Lines) {
    # This supplement is the separately inventoried PC-01 set. A changed
    # package layout needs a new review, even with freshly supplied pins.
    $counts=@{CS2=21;VALORANT=5;Fortnite=51}
    if ($Lines.Count -ne (1+$counts[$Game])) {throw "Unexpected $Game asset count."}
    $required=switch ($Game) {
        'CS2' {
            'game\csgo\panorama\fonts\stratum2.uifont'
            'game\thirdpartylegalnotices.txt'
            foreach ($map in 'de_eldorado','de_debris','de_poseidon') {
                "game\csgo_community_addons\$map\$($map)_dir.vpk"
                "game\csgo_community_addons\$map\$($map)_000.vpk"
            }
        }
        'VALORANT' {
            'Engine\Programs\CrashReportClient\Content\Paks\CrashReportClient.pak'
            'Engine\Binaries\ThirdParty\CEF3\Win64\icudtl.dat'
            'Engine\Binaries\ThirdParty\CEF3\Win64\Resources\icudtl.dat'
            'Engine\Binaries\ThirdParty\CEF3\Win64\v8_context_snapshot.bin'
            'Engine\Binaries\ThirdParty\CEF3\Win64\snapshot_blob.bin'
        }
        'Fortnite' {
            'FortniteGame\Content\Paks\global.umeta'
            'Engine\Programs\CrashReportClient\Content\Paks\CrashReportClient.pak'
            'Engine\Content\Renderer\TessellationTable.bin'
            'FortniteGame\Content\Legal\FortniteThirdPartySoftware.txt'
            'FortniteGame\Binaries\Win64\configrules.bin'
            'NOTICES.txt'
        }
        default {throw 'Unknown game supplement.'}
    }
    # The receiver sorted with the source Windows locale. Match by path
    # and keep the original authenticated lines, independent of host locale.
    $index=[hashtable]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in $Lines[1..($Lines.Count-1)]) {
        if ($line -cnotmatch '^[0-9A-F]{64}  (0|[1-9][0-9]{0,8})  ([a-zA-Z0-9._\\-]{1,175})\z' -or
            [long]$Matches[1] -gt 300MB) {throw "Invalid $Game asset manifest record."}
        $name=$Matches[2]
        if ($name -notin $required -and
            !($Game -eq 'CS2' -and $name -match '^game\\csgo_community_addons\\(de_eldorado|de_debris|de_poseidon)\\\1_[0-9]{3}\.vpk\z') -and
            !($Game -eq 'Fortnite' -and $name -match '^FortniteGame\\Content\\Paks\\[A-Za-z0-9_-][A-Za-z0-9_.-]*\.uondemandtoc\z')) {
            throw "Unexpected $Game asset path."
        }
        if ($index.ContainsKey($name)) {throw "Duplicate $Game asset path."}
        $index.Add($name,$line)
    }
    foreach ($name in $required) {
        if (!$index.ContainsKey($name)) {throw "Missing $Game asset $name"}
    }
    return $index
}

function Get-GamePlan18($Layout,[string]$ContentRoot,[string]$ExpectedManifestHash,[string]$InstalledRoot,
                        [string]$AssetRoot,[string]$ExpectedAssetHash,[object[]]$Defaults) {
    $installed=[bool]$InstalledRoot
    $main=Read-GameManifest18 $Layout $ContentRoot $ExpectedManifestHash -Installed:$installed
    $lines=$main.Lines
    $index=$null
    $assetHash=''
    $extras=@()
    if ($AssetRoot) {
        if ($ExpectedAssetHash -notmatch '^[0-9a-f]{64}\z') {throw 'Missing asset pin.'}
        $assets=Read-GameManifest18 $Layout $AssetRoot $ExpectedAssetHash -Installed:$installed -Supplement
        $index=Get-GameAssetIndex18 $Layout.Game $assets.Lines
        $assetHash=$assets.Hash
    }
    # Only use actual enumerated names. Never interpret manifest data as paths.
    # On a remount enumerate the merged tree once, reading only the two small
    # pinned manifests from the external disk.
    if ($installed) {
        $data=Assert-GamePath18 $InstalledRoot
        $rows=@(Get-GameRows18 $Layout $data -Strict -MountedImage -Assets $index -WithDefaults:([bool]$Defaults))
        if ($Defaults) {
            $found=@($rows | Where-Object {$_.Path -cin $Defaults.Path})
            if ($found.Count -ne 2) {throw 'Missing CS2 defaults in the mounted image.'}
            $rows=@($rows | Where-Object {$_.Path -cnotin $Defaults.Path})
        }
        if ($AssetRoot) {
            $extras=@($rows | Where-Object {$index.ContainsKey($_.Path)})
            $rows=@($rows | Where-Object {!$index.ContainsKey($_.Path)})
        }
    } else {
        $rows=@(Get-GameRows18 $Layout $main.Data -Strict)
        if ($AssetRoot) {
            $extras=@(Get-GameRows18 $Layout $assets.Data -Strict -Assets $index -AssetsOnly)
            foreach ($row in $rows) {
                if ($index.ContainsKey($row.Path)) {throw 'Overlapping game and asset files.'}
            }
        }
    }
    if ($lines.Count -ne ($rows.Count+1) -or ($AssetRoot -and $extras.Count -ne $index.Count)) {
        throw 'Incorrect game manifest or file count.'
    }
    $assetBytes=0L
    if ($AssetRoot) {
        $rows+=$extras
        $assetBytes=[long]($extras | Measure-Object Length -Sum).Sum
        $lines+=@(foreach ($extra in $extras) {$index[$extra.Path]})
    }
    if ($Defaults) {
        if ($Layout.Game -cne 'CS2' -or $Defaults.Count -ne 2) {throw 'Expected two CS2 defaults.'}
        # The source of a verification row must be the mounted file, not
        # the template in the Studio package. Compare path, length and pin.
        if ($installed) {$rows+=$found} else {$rows+=$Defaults}
        $lines+=@(foreach ($file in $Defaults) {"$($file.Hash)  $($file.Length)  $($file.Path)"})
    }
    for ($i=0;$i -lt $rows.Count;$i++) {
        $row=$rows[$i]
        $line=$lines[$i+1]
        if ($line -cnotmatch '^[0-9A-F]{64}  ' -or
            ![string]::Equals($line.Substring(64),"  $($row.Length)  $($row.Path)",[StringComparison]::Ordinal)) {
            throw "Game manifest mismatch for $($row.Path)"
        }
    }
    $bytes=[long]($rows | Measure-Object Length -Sum).Sum
    [pscustomobject]@{
        Layout=$Layout;ManifestHash=$main.Hash;AssetHash=$assetHash;AssetBytes=$assetBytes
        Rows=$rows;Lines=$lines;Bytes=$bytes;Destination=$main.Package;Stage=''
    }
}

function Get-GameResult18($Plan) {
    [pscustomobject]@{Game=$Plan.Layout.Game;ManifestHash=$Plan.ManifestHash;AssetHash=$Plan.AssetHash;Files=$Plan.Rows.Count;Bytes=$Plan.Bytes;Destination=$Plan.Destination}
}

function Read-GamePackage18($Layout,[string]$ContentRoot,[string]$ExpectedManifestHash,[string]$Mount) {
    $plan=Get-GamePlan18 $Layout $ContentRoot $ExpectedManifestHash
    $stage=''
    if ($Mount) {
        $target=Assert-GameMount18 $Mount
        $plan.Destination=[IO.Path]::Combine($target,$Layout.Target)
        $stage=New-GameStage18 $plan.Destination $plan.Bytes
    }
    $null=Invoke-GameFiles18 $Layout $plan.Rows $stage $plan.Lines
    if ($Mount) {[IO.Directory]::Move($stage,$plan.Destination)}
    Get-GameResult18 $plan
}

function Test-GameContentPackage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Game,[Parameter(Mandatory)][string]$ContentRoot,
          [ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$ExpectedManifestHash)
    $ErrorActionPreference='Stop'
    Read-GamePackage18 (Get-GameLayout18 $Game) $ContentRoot $ExpectedManifestHash ''
}

function Install-GameContentPackage {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Game,[Parameter(Mandatory)][string]$ContentRoot,
          [Parameter(Mandatory)][string]$Mount,
          [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$ExpectedManifestHash)
    $ErrorActionPreference='Stop'
    Read-GamePackage18 (Get-GameLayout18 $Game) $ContentRoot $ExpectedManifestHash $Mount
}
