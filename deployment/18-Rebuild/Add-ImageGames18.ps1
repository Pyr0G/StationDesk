#Requires -Version 5.1
<#
Dot-source on the build host. Pass a short, disposable offline WIM mount
path with all offline hives unloaded. The builder owns DISM and must discard
the mount on any exception. Do not retry on a partially serviced image.
Supply the three independently recorded package hashes via -ManifestHashes.
For the PC-01 set also supply -AssetRoot and three separate -AssetHashes.
For the StationDesk defaults supply -PresetRoot and -PresetHashes, keyed by
autoexec.cfg and event.cfg, from the independently pinned Studio manifest.
Use Test-ImageGameSources18 before mounting to validate and size both sets.
After committing, use Test-ImageGames18 on a fresh read-only mount against
the same pinned manifests. These tools never execute a game or an installer.
#>
. "$PSScriptRoot\GameContent.ps1"

function Get-ImageGameOptions18([Collections.IDictionary]$Arguments) {
    # Derive the same pins on build and independent read-only verification.
    # The optional Studio helper authenticates the manifest before returning
    # the two defaults. Never derive trust from the loose .cfg files.
    $options=@{ContentRoot=$Arguments.ContentRoot;ManifestHashes=$Arguments.ManifestHashes}
    if ($Arguments.AssetRoot -or $Arguments.AssetHashes) {
        if (!$Arguments.AssetRoot -or !$Arguments.AssetHashes) {throw 'Supply both AssetRoot and AssetHashes.'}
        $options.AssetRoot=$Arguments.AssetRoot
        $options.AssetHashes=$Arguments.AssetHashes
    }
    if ($Arguments.StudioRoot -or $Arguments.StudioManifestSha256) {
        if (!$Arguments.StudioRoot -or !$Arguments.StudioManifestSha256) {throw 'Supply both StudioRoot and StudioManifestSha256.'}
        $studio=Assert-GamePath18 $Arguments.StudioRoot
        $options.PresetRoot=[IO.Path]::Combine($studio,'Studio\Defaults')
        $options.PresetHashes=Get-StudioPresetHashes18 -StudioRoot $studio -StudioManifestSha256 $Arguments.StudioManifestSha256
    }
    return $options
}

function Assert-ImageGamePins18([Collections.IDictionary]$Pins,[string]$Kind) {
    if (!$Pins -or $Pins.Count -ne 3) {throw "Expected exactly three $Kind pins."}
    foreach ($game in 'CS2','VALORANT','Fortnite') {
        if (!$Pins.Contains($game) -or $Pins[$game] -isnot [string] -or
            $Pins[$game] -notmatch '^[0-9a-f]{64}\z') {throw "Invalid or missing $game $Kind pin."}
    }
}

function Get-Cs2ImageDefaults18([string]$Root,[Collections.IDictionary]$Pins) {
    if (!$Root -or !$Pins -or $Pins.Count -ne 2) {throw 'Supply both PresetRoot and two PresetHashes.'}
    $dir=Assert-GamePath18 $Root
    $entries=[IO.DirectoryInfo]::new($dir).GetFileSystemInfos()
    if ($entries.Length -ne 2) {throw 'Expected only the two approved CS2 defaults.'}
    foreach ($name in 'autoexec.cfg','event.cfg') {
        if ($name -cnotin $entries.Name -or !$Pins.Contains($name) -or $Pins[$name] -isnot [string] -or
            $Pins[$name] -notmatch '^[0-9a-f]{64}\z') {throw "Invalid CS2 default or pin for $name"}
        $file=Assert-GamePath18 "$dir\$name" -File
        $length=[IO.FileInfo]::new($file).Length
        if (!$length -or $length -gt 1MB -or (Get-GameHash18 $file) -ine $Pins[$name]) {
            throw "CS2 default size or hash mismatch for $name"
        }
        [pscustomobject]@{Path="game\csgo\cfg\$name";Source=$file;Length=$length;Hash=$Pins[$name].ToUpperInvariant()}
    }
}

function Get-ImageGamePlan18 {
    [CmdletBinding()]
    param([string]$Mount,[string]$ContentRoot,[Collections.IDictionary]$ManifestHashes,
          [string]$AssetRoot,[Collections.IDictionary]$AssetHashes,
          [string]$PresetRoot,[Collections.IDictionary]$PresetHashes,[switch]$Verify,[switch]$SourcesOnly)
    $ErrorActionPreference='Stop'
    $titles=@('CS2','VALORANT','Fortnite')
    Assert-ImageGamePins18 $ManifestHashes 'game'
    $source=Assert-GamePath18 $ContentRoot
    $roots=@($source)
    $target=''
    if ($PSBoundParameters.ContainsKey('AssetRoot') -or $PSBoundParameters.ContainsKey('AssetHashes')) {
        if (!$AssetRoot -or !$AssetHashes) {throw 'Supply both AssetRoot and AssetHashes.'}
        Assert-ImageGamePins18 $AssetHashes 'asset'
        $AssetRoot=Assert-GamePath18 $AssetRoot
        $roots+=$AssetRoot
    }
    if (!$SourcesOnly) {$target=Assert-GameMount18 $Mount}
    foreach ($root in $roots) {
        if (!$Verify -and [IO.Directory]::GetFileSystemEntries($root).Count -ne 3) {throw 'Unexpected game collection layout.'}
    }
    $paths=@($roots)
    $defaults=@()
    if ($PSBoundParameters.ContainsKey('PresetRoot') -or $PSBoundParameters.ContainsKey('PresetHashes')) {
        $defaults=@(Get-Cs2ImageDefaults18 $PresetRoot $PresetHashes)
        $paths+=$PresetRoot
    }
    if ($target) {$paths+=$target}
    for ($i=0;$i -lt $paths.Count;$i++) {
        for ($j=0;$j -lt $i;$j++) {
            $left=$paths[$i].TrimEnd('\')+'\'
            $right=$paths[$j].TrimEnd('\')+'\'
            if ($left.StartsWith($right,[StringComparison]::OrdinalIgnoreCase) -or
                $right.StartsWith($left,[StringComparison]::OrdinalIgnoreCase)) {throw 'Overlapping game collections or image mount.'}
        }
    }
    $total=0L
    $plans=@(foreach ($game in $titles) {
        $layout=Get-GameLayout18 $game
        $dest=if ($target) {[IO.Path]::Combine($target,$layout.Target)} else {''}
        if (!$Verify -and !$SourcesOnly) {
            # Inspect existing ancestors before any package is staged, including
            # when the last game conflicts with a pre-existing installation.
            $item=$target
            foreach ($part in $layout.Target.Split('\')) {
                $item=[IO.Path]::Combine($item,$part)
                if (!(Test-Path -LiteralPath $item)) {break}
                $null=Assert-GamePath18 $item
                if ($item -ieq $dest) {throw "Game destination exists. No overwrite at $dest"}
            }
        }
        $extra=@{}
        if ($AssetRoot) {$extra=@{AssetRoot=$AssetRoot;ExpectedAssetHash=$AssetHashes[$game]}}
        if ($defaults.Count -and $game -ceq 'CS2') {$extra.Defaults=$defaults}
        if ($Verify) {$extra.InstalledRoot=$dest}
        $plan=Get-GamePlan18 $layout $source $ManifestHashes[$game] @extra
        $plan.Destination=$dest
        $total+=$plan.Bytes
        $plan
    })
    if (($plans | Measure-Object AssetBytes -Sum).Sum -gt 2300MB) {throw 'Unexpected total game asset size.'}
    if (!$Verify -and !$SourcesOnly -and [IO.DriveInfo]::new($target.Substring(0,3)).AvailableFreeSpace -lt $total) {
        throw "The mounted volume lacks room for $total bytes of game content."
    }
    return $plans
}

function Assert-ImageGameLengths18([string]$PlannedMount,[object[]]$Plans) {
    # DISM runs from Windows PowerShell. Check the actual enumerated file,
    # parent, pending and committed names before copying the reference WIM.
    if ($PlannedMount -notmatch '^[A-Za-z]:\\' -or
        [IO.Path]::GetFullPath($PlannedMount) -cne $PlannedMount) {throw 'Expected a canonical planned mount path.'}
    foreach ($plan in $Plans) {
        $dest=[IO.Path]::Combine($PlannedMount,$plan.Layout.Target)
        $stage=Get-GameStagePath18 $dest
        foreach ($row in $plan.Rows) {
            foreach ($path in $row.Source,"$stage\$($row.Path)","$dest\$($row.Path)") {
                if ($path.Length -gt 259 -or [IO.Path]::GetDirectoryName($path).Length -gt 247) {
                    throw "Windows path limit for $($plan.Layout.Game). Use a shorter source or work directory. Path $path"
                }
            }
        }
    }
}

function Test-ImageGameSources18 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$ContentRoot,
          [Parameter(Mandatory)][Collections.IDictionary]$ManifestHashes,
          [string]$AssetRoot,[Collections.IDictionary]$AssetHashes,
          [string]$PresetRoot,[Collections.IDictionary]$PresetHashes,[string]$PlannedMount)
    $ErrorActionPreference='Stop'
    $options=@{}+$PSBoundParameters
    $options.Remove('PlannedMount')
    $plans=@(Get-ImageGamePlan18 @options -SourcesOnly)
    if ($PlannedMount) {Assert-ImageGameLengths18 $PlannedMount $plans}
    foreach ($plan in $plans) {
        $null=Invoke-GameFiles18 $plan.Layout $plan.Rows '' $plan.Lines
    }
    foreach ($plan in $plans) {Get-GameResult18 $plan}
}

function Add-ImageGames18 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Mount,
          [Parameter(Mandatory)][string]$ContentRoot,
          [Parameter(Mandatory)][Collections.IDictionary]$ManifestHashes,
          [string]$AssetRoot,[Collections.IDictionary]$AssetHashes,
          [string]$PresetRoot,[Collections.IDictionary]$PresetHashes)
    $ErrorActionPreference='Stop'
    $plans=@(Get-ImageGamePlan18 @PSBoundParameters)
    try {
        # Source bytes are hashed as they are copied. Verify every destination
        # on disk before publishing even the first game directory.
        foreach ($plan in $plans) {
            $plan.Stage=New-GameStage18 $plan.Destination $plan.Bytes
            $null=Invoke-GameFiles18 $plan.Layout $plan.Rows $plan.Stage $plan.Lines
        }
        foreach ($plan in $plans) {
            $null=Assert-GamePath18 $plan.Stage
            [IO.Directory]::Move($plan.Stage,$plan.Destination)
        }
    } catch {throw "Game staging failed. Discard this disposable mount before retrying. $($_.Exception.Message)"}
    foreach ($plan in $plans) {Get-GameResult18 $plan}
}

function Test-ImageGames18 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Mount,
          [Parameter(Mandatory)][string]$ContentRoot,
          [Parameter(Mandatory)][Collections.IDictionary]$ManifestHashes,
          [string]$AssetRoot,[Collections.IDictionary]$AssetHashes,
          [string]$PresetRoot,[Collections.IDictionary]$PresetHashes,
          [Collections.Generic.List[string]]$VerifiedFiles)
    $ErrorActionPreference='Stop'
    $options=@{}+$PSBoundParameters
    $options.Remove('VerifiedFiles')
    if ($null -ne $VerifiedFiles -and $VerifiedFiles.Count){throw 'Use an empty list for the verification records.'}
    $plans=@(Get-ImageGamePlan18 @options -Verify)
    foreach ($plan in $plans) {
        $null=Invoke-GameFiles18 $plan.Layout $plan.Rows '' $plan.Lines -MountedImage
    }
    # Publish only after all three mounted trees match their complete plans.
    # Never include paths to source packages, account data or mount directories.
    if ($null -ne $VerifiedFiles){
        $unique=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($plan in $plans){
            for ($i=0;$i -lt $plan.Rows.Count;$i++){
                $row=$plan.Rows[$i]
                $path="$($plan.Layout.Target)\$($row.Path)"
                if (!$unique.Add($path) -or $path -match '[\x00-\x1f:"/|?*<>]'){throw 'Invalid or duplicate verified game path.'}
                $VerifiedFiles.Add("$($plan.Lines[$i+1].Substring(0,64))  $($row.Length)  $path")
            }
        }
    }
    foreach ($plan in $plans) {Get-GameResult18 $plan}
}

function Save-VerifiedGames18([string]$Parent,[Collections.Generic.List[string]]$Rows) {
    $ErrorActionPreference='Stop'
    $folder=Assert-GamePath18 $Parent
    if (!$Rows.Count -or $Rows.Count -gt 100000){throw 'Missing or excessive game verification records.'}
    $path=Join-Path $folder 'GameFiles.sha256'
    $data=[Text.UTF8Encoding]::new($false,$true).GetBytes(($Rows -join "`r`n")+"`r`n")
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$hash=[BitConverter]::ToString($sha.ComputeHash($data)).Replace('-','')}finally{$sha.Dispose()}
    if (!(Test-Path -LiteralPath $path)){
        $stream=[IO.File]::Open($path,'CreateNew','Write','None')
        try {$stream.Write($data,0,$data.Length)}finally{$stream.Dispose()}
    }
    $null=Assert-GamePath18 $path -File
    if ((Get-FileHash -LiteralPath $path).Hash -cne $hash){throw 'Unexpected or changed game verification manifest. Preserve it for review.'}
    return $hash
}
