function Save-TransferPreset4([byte[]]$Bytes,[string]$Digest,[string]$Folder) {
    if (!$Bytes.Length -or $Bytes.Length -gt 196608 -or $Digest -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid preset transfer.'}
    $item=[Text.Encoding]::ASCII.GetString($Bytes)|ConvertFrom-Json
    if ($item.Manifest -isnot [string] -or $item.Config -isnot [string] -or $item.Graphics -isnot [string]){throw 'Invalid preset fields.'}
    Assert-StudioGamePath $Folder -Folder -MissingOK
    $null=New-Item -ItemType Directory -Path $Folder
    Write-StudioGameBytes "$Folder\manifest.json" ([Convert]::FromBase64String($item.Manifest))
    Write-StudioGameBytes "$Folder\event.cfg" ([Convert]::FromBase64String($item.Config))
    if ($item.Graphics){Write-StudioGameBytes "$Folder\graphics.txt" ([Convert]::FromBase64String($item.Graphics))}
    $pack=Get-StudioPreset $Folder
    if ($pack.ManifestHash -cne $Digest -or [bool]$pack.Video -ne [bool]$item.Graphics){throw 'Preset differs from the approved digest.'}
    return $pack
}
function Save-ApprovedPreset4($Pack,[string]$Root) {
    $safe="$Root\Approved-$($Pack.ManifestHash)"
    Assert-StudioGamePath $safe -Folder -MissingOK
    if (![IO.Directory]::Exists($safe)) {
        $stage="$Root\Saving-$([guid]::NewGuid().ToString('N'))"
        $null=New-Item -ItemType Directory -Path $stage
        Write-StudioGameBytes "$stage\manifest.json" $Pack.ManifestBytes
        Write-StudioGameBytes "$stage\event.cfg" $Pack.Cfg
        if ($Pack.Video){Write-StudioGameBytes "$stage\graphics.txt" $Pack.VideoBytes}
        if ((Get-StudioPreset $stage).ManifestHash -cne $Pack.ManifestHash){throw 'Preset backup verification failed.'}
        [IO.Directory]::Move($stage,$safe)
    }
    if ((Get-StudioPreset $safe).ManifestHash -cne $Pack.ManifestHash){throw 'Preset backup has changed.'}
    return $safe
}
function Read-PresetRecord4([byte[]]$Bytes) {
    $record=[Text.Encoding]::ASCII.GetString($Bytes)|ConvertFrom-Json -ErrorAction Stop
    foreach ($key in 'Manifest','Current'){
        if ($record.$key -isnot [string] -or $record.$key -cnotmatch '^[A-F0-9]{64}\z'){throw 'Invalid preset recovery record.'}
    }
    return $record
}
function Get-LiveConfigHash4([string]$Path) {
    Assert-StudioGamePath $Path -MissingOK
    if ([IO.File]::Exists($Path)){return Get-StudioGameHash (Read-StudioGameBytes $Path)}
    return ''
}
function Restore-PresetPublication4([string]$Root) {
    $ErrorActionPreference='Stop'
    Assert-StudioGameActor
    $pending="$Root\publishing.json"
    $pointer="$Root\previous.json"
    $record=Read-PresetRecord4 (Read-StudioGameBytes $pending 2048)
    if ($record.Present -isnot [bool] -or $record.Pointer -isnot [string]){throw 'Missing preset recovery state.'}
    $previous=$null
    if ($record.Pointer){
        $previous=[Convert]::FromBase64String($record.Pointer)
        $null=Read-PresetRecord4 $previous
    }
    $prior="$Root\Approved-$($record.Manifest)"
    $old=Get-StudioPreset $prior
    $next=Get-StudioPreset "$Root\Approved-$($record.Current)"
    if ($old.ManifestHash -cne $record.Manifest -or $next.ManifestHash -cne $record.Current){throw 'Recovery package changed.'}
    $layout=Get-StudioGameLayout
    $current=(Get-StudioPreset $layout.Bundle).ManifestHash
    $now=Get-LiveConfigHash4 $layout.Cfg
    $expected=if ($record.Present){$old.Hash}else{''}
    if (($current -cnotin $record.Manifest,$record.Current -and [IO.Directory]::Exists("$Root\CurrentPreset")) -or
        $now -cnotin $expected,$next.Hash){throw 'The game or preset changed during recovery. Review it locally.'}
    $pointerExists=[IO.File]::Exists($pointer)
    if ($pointerExists){
        $raw=Read-StudioGameBytes $pointer 512
        $pin=Read-PresetRecord4 $raw
        if ([Convert]::ToBase64String($raw) -cne $record.Pointer -and
            ($pin.Manifest -cne $record.Manifest -or $pin.Current -cne $record.Current)){
            throw 'The preset recovery pointer changed. Review it locally.'
        }
    }
    if ($current -cne $record.Manifest){$null=Install-StudioPreset -Source $prior -ManifestHash $record.Manifest -Remote}
    if ($now -cne $expected){
        Assert-StudioGameActor
        if ((Get-LiveConfigHash4 $layout.Cfg) -cne $now){throw 'Configuration changed while restoring it.'}
        if ($record.Present){Write-StudioGameBytes $layout.Cfg $old.Cfg -Replace}
        else {[IO.File]::Delete($layout.Cfg)}
    }
    if ((Get-StudioPreset (Get-StudioGameLayout).Bundle).ManifestHash -cne $record.Manifest -or
        (Get-LiveConfigHash4 $layout.Cfg) -cne $expected){throw 'Could not verify the restored preset.'}
    if ($previous){Write-StudioGameBytes $pointer $previous -Replace:$pointerExists}
    elseif ($pointerExists){[IO.File]::Delete($pointer)}
    [IO.File]::Delete($pending)
    return 'Recovered the prior package and configuration after an interrupted publication.'
}
function Publish-StationPreset4([byte[]]$Bytes,[string]$Digest,[switch]$Rollback,[string]$Expected='') {
    $ErrorActionPreference='Stop'
    Assert-StudioGameActor
    $root=Get-StationData4 Games -Create
    $pointer="$root\previous.json"
    $pending="$root\publishing.json"
    $lock="$root\publication.lock"
    Assert-StudioGamePath $lock -MissingOK
    try {$held=[IO.File]::Open($lock,'OpenOrCreate','ReadWrite','None')}catch{throw 'Another preset change is in progress. Refresh the station.'}
    try {
        $layout=Get-StudioGameLayout
        $old=Get-StudioPreset $layout.Bundle
        if ($Expected -and $old.ManifestHash -cne $Expected){throw 'Preset changed after review. Refresh and approve again.'}
        if ([IO.File]::Exists($pending)){
            if (!$Rollback){throw 'Roll back the interrupted publication before publishing a new package.'}
            return Restore-PresetPublication4 $root
        }
        $prior=Get-LiveConfigHash4 $layout.Cfg
        if ($prior -and $prior -cne $old.Hash){throw 'A local event.cfg differs. Review or reset it locally before publishing.'}
        $previous=''
        if ([IO.File]::Exists($pointer)){
            $raw=Read-StudioGameBytes $pointer 512
            $record=Read-PresetRecord4 $raw
            $previous=[Convert]::ToBase64String($raw)
        }
        if ($Rollback){
            if (!$previous -or $record.Current -cne $old.ManifestHash){throw 'No matching preset to restore. Review it locally.'}
            $Digest=$record.Manifest
            $folder="$root\Approved-$Digest"
            $next=Get-StudioPreset $folder
            if ($next.ManifestHash -cne $Digest){throw 'Previous preset changed.'}
        } else {
            $folder="$root\Received-$([guid]::NewGuid().ToString('N'))"
            $next=Save-TransferPreset4 $Bytes $Digest $folder
        }
        if ($old.ManifestHash -ceq $Digest -and $prior -ceq $next.Hash){return "Already verified package and event.cfg. Manifest $Digest"}
        $null=Save-ApprovedPreset4 $old $root
        $source=Save-ApprovedPreset4 $next $root
        Assert-StudioGameActor
        if ((Get-StudioPreset (Get-StudioGameLayout).Bundle).ManifestHash -cne $old.ManifestHash -or
            (Get-LiveConfigHash4 $layout.Cfg) -cne $prior){throw 'Configuration changed after review.'}
        $link=@{Manifest=$old.ManifestHash;Current=$Digest}
        $journal=$link+@{Present=[bool]$prior;Pointer=$previous}
        Write-StudioGameBytes $pending ([Text.Encoding]::ASCII.GetBytes(($journal |ConvertTo-Json -Compress)))
        try {
            $null=Set-StudioGameFile $layout.Cfg $layout.Backup $next.Cfg -ExpectedHash $prior
            if ((Get-LiveConfigHash4 $layout.Cfg) -cne $next.Hash){throw 'Preset file verification failed.'}
            $null=Install-StudioPreset -Source $source -ManifestHash $Digest -Remote
            if ((Get-StudioPreset (Get-StudioGameLayout).Bundle).ManifestHash -cne $Digest -or
                (Get-LiveConfigHash4 $layout.Cfg) -cne $next.Hash){throw 'Installed preset verification failed.'}
            if ($old.ManifestHash -cne $Digest) {
                Write-StudioGameBytes $pointer ([Text.Encoding]::ASCII.GetBytes(($link|ConvertTo-Json -Compress))) -Replace:([bool]$previous)
            }
            [IO.File]::Delete($pending)
        } catch {
            try {$null=Restore-PresetPublication4 $root}
            catch {throw 'Preset change was interrupted. Close games and use Roll back preset to recover. Review local edits first.'}
            throw 'Preset publication failed. Restored and verified the prior package and event.cfg.'
        }
        return "Verified package and event.cfg. Manifest $Digest"
    } finally {$held.Dispose()}
}
function Receive-StationFile4([string]$Action,[string]$Token,[string]$Folder=(Get-StationData4 Incoming),[string]$Expected='') {
    if ($Token -cnotmatch '^([a-f0-9]{32})\.([A-F0-9]{64})\.([A-Za-z0-9]{1,64})\z'){throw 'Invalid transfer identity.'}
    $file="$Folder\transfer-$($Matches[1]).part";$hash=$Matches[2];$tag=$Matches[3]
    Assert-StudioGamePath $file
    try {
        $max=switch($Action){PublishMap{4096};PublishPreset{196608};SetWallpaper{16MB};CacheDriver{2GB};CacheSensor{2MB};default{throw 'Unknown transfer type.'}}
        if([IO.FileInfo]::new($file).Length -gt $max -or (Get-FileHash -LiteralPath $file).Hash -cne $hash){throw 'Transfer changed or incomplete. No update applied.'}
        Assert-StudioGameActor
        switch ($Action){
            PublishMap {return Install-SeatMap4 $file $hash $tag}
            PublishPreset {return Publish-StationPreset4 (Read-StudioGameBytes $file $max) $tag -Expected $Expected}
            SetWallpaper {
                if ($tag -cne 'image'){throw 'Expected desktop picture.'}
                return Set-StationDesktop4 (Read-StudioGameBytes $file $max)
            }
            CacheDriver {if($tag -cne 'driver'){throw 'Expected driver package.'};return Install-DriverCache4 $file $hash}
            CacheSensor {if($tag -cne 'sensor'){throw 'Expected sensor provider.'};return Install-SensorPackage4 $file $hash}
        }
    } finally {if([IO.File]::Exists($file)){[IO.File]::Delete($file)}}
}
