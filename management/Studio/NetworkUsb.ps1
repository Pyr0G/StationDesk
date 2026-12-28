# The USB key receives data files only. Never invoke code from the batch or boot media.
function Get-NetworkUsbRoot4([string]$Letter) {
    if ($Letter -cnotmatch '^[A-Z]\z') {throw 'Choose a USB drive letter.'}
    $Letter+':\'
}

function Get-NetworkUsbTargets4([string]$Letter) {
    $filter=@{}
    if ($Letter) {$filter.DriveLetter=$Letter}
    foreach ($v in Get-Volume @filter -ErrorAction Stop) {
        $drive=[string]$v.DriveLetter
        if ($drive -cnotmatch '^[A-Z]\z' -or ($Letter -and $Letter -cne $drive) -or
            $v.FileSystem -ne 'FAT32' -or $v.DriveType -ne 'Removable' -or
            $v.FileSystemLabel -match 'Ventoy|VTOYEFI' -or !$v.UniqueId -or
            $v.HealthStatus -ne 'Healthy' -or $v.SizeRemaining -lt 4MB) {continue}
        try {
            $part=Get-Partition -DriveLetter $drive -ErrorAction Stop
            if (@($part).Count -ne 1 -or $part.DriveLetter -ne $drive -or $part.IsBoot -or
                $part.IsSystem -or $part.IsOffline -or $part.IsReadOnly -or $part.IsHidden) {continue}
            $disk=Get-Disk -Number $part.DiskNumber -ErrorAction Stop
            if (@($disk).Count -ne 1 -or $disk.Number -ne $part.DiskNumber -or !$disk.UniqueId -or
                $disk.BusType -ne 'USB' -or $disk.IsBoot -or $disk.IsSystem -or $disk.IsOffline -or
                $disk.IsReadOnly -or $disk.HealthStatus -ne 'Healthy') {continue}
            $root=Get-NetworkUsbRoot4 $drive
            $null=Assert-NetworkFolder4 ($root+'EFI\Boot')
            $null=Assert-NetworkFolder4 ($root+'sources')
            Assert-NetworkFile4 ($root+'EFI\Boot\bootx64.efi') 16MB
            Assert-NetworkFile4 ($root+'sources\boot.wim') 4GB
        } catch {continue}
        [pscustomobject]@{
            Letter=$drive
            Name=('{0}:  {1}  /  {2}  /  {3:N1} GiB' -f $drive,$v.FileSystemLabel,$disk.FriendlyName,($v.Size/1GB))
            Identity=($disk.UniqueId,$disk.Number,$part.PartitionNumber,$part.Offset,$part.Size,$v.UniqueId -join '|')
        }
    }
}

function Assert-NetworkUsbTarget4([string]$Letter,[string]$Identity) {
    $target=@(Get-NetworkUsbTargets4 -Letter $Letter)
    if (!$Identity -or $target.Count -ne 1 -or $target[0].Identity -cne $Identity) {
        throw 'WinPE USB key missing or changed. Refresh the drive list and check the key.'
    }
}

function New-NetworkUsbBackup4 {
    $path=Get-NetworkStoreRoot4
    $null=Assert-NetworkFolder4 ([IO.Path]::GetDirectoryName($path))
    if ([IO.DriveInfo]::new($path.Substring(0,3)).DriveType -ne 'Fixed') {
        throw 'Backups require a local fixed drive.'
    }
    foreach ($step in '','NetworkDeployment','UsbBackups') {
        if ($step) {$path=[IO.Path]::Combine($path,$step)}
        if (![IO.Directory]::Exists($path)) {$null=[IO.Directory]::CreateDirectory($path)}
        $null=Assert-NetworkFolder4 $path
    }
    $backup=[IO.Path]::Combine($path,[Guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $backup -ErrorAction Stop
    Assert-NetworkFolder4 $backup
}

# The previous kit may predate the current receiver protocol. It still has to
# be a complete, internally consistent 11-file kit. Never execute it.
function Get-NetworkUsbHashes4([string]$Folder,[string]$Pin) {
    $null=Assert-NetworkFolder4 $Folder
    Assert-NetworkFile4 "$Folder\Kit.sha256" 2048
    if (!$Pin) {$Pin=Get-NetworkDigest4 "$Folder\Kit.sha256"}
    $hashes=Get-NetworkReceiverHashes4 $Folder $Pin
    $hashes['Kit.sha256']=$Pin
    foreach ($file in Get-ChildItem -LiteralPath $Folder -Force -ErrorAction Stop) {
        if ($file.Name -cnotin $hashes.Keys -or $file.PSIsContainer -or $file.LinkType -or
            ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Unexpected name or link in StationNet. Keep the existing folder intact.'
        }
    }
    return $hashes
}

function Copy-NetworkUsbFiles4([string]$Source,[string]$Destination,[hashtable]$Hashes) {
    $null=Assert-NetworkFolder4 $Destination
    foreach ($name in $Hashes.Keys) {
        Assert-NetworkFile4 "$Source\$name" 1MB
        [IO.File]::Copy("$Source\$name","$Destination\$name",$false)
    }
    $null=Get-NetworkUsbHashes4 $Destination $Hashes['Kit.sha256']
}

function Move-NetworkUsbFolder4([string]$Root,[string]$From,[string]$To) {
    $null=Assert-NetworkFolder4 $From
    foreach ($path in $From,$To) {
        if ([IO.Path]::GetFullPath($path) -cne $path -or
            [IO.Path]::GetDirectoryName($path).TrimEnd('\') -cne $Root.TrimEnd('\') -or
            [IO.Path]::GetFileName($path) -cnotmatch '^StationNet(\.(stage|rollback)-[a-f0-9]{32})?\z') {
            throw 'Unexpected USB folder path. Stop.'
        }
    }
    [IO.Directory]::Move($From,$To)
}

function Remove-NetworkUsbStage4([string]$Root,[string]$Folder,[hashtable]$Hashes) {
    # Never recursively remove a tree. Clean only our own renamed staging
    # folder, with regular files individually checked against the pinned copy.
    $null=Assert-NetworkFolder4 $Folder
    if ([IO.Path]::GetDirectoryName($Folder).TrimEnd('\') -cne $Root.TrimEnd('\') -or
        [IO.Path]::GetFileName($Folder) -cnotmatch '^StationNet\.(stage|rollback)-[a-f0-9]{32}\z') {
        throw 'Unexpected staging folder. Stop.'
    }
    $files=@(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction Stop)
    foreach ($file in $files) {
        if ($file.Name -cnotin $Hashes.Keys -or $file.PSIsContainer -or $file.LinkType -or
            ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Length -gt 1MB -or
            (Get-NetworkDigest4 $file.FullName) -cne $Hashes[$file.Name]) {
            throw "Unexpected file in $Folder. Check this key manually."
        }
    }
    foreach ($file in $files) {[IO.File]::Delete($file.FullName)}
    [IO.Directory]::Delete($Folder,$false)
}

function Export-NetworkKit4 {
    [CmdletBinding()]
    param([string]$Batch,[string]$Pin,[string]$Letter,[string]$Identity,[switch]$Replace,[string]$ExistingPin)
    $ErrorActionPreference='Stop'
    if (!$ui.Server -or $ui.Demo) {throw 'Export the kit from the live StationDesk Server.'}
    if ($ui.NetworkDesk.Process) {throw 'Wait for the StationNet sender to exit before exporting a kit.'}
    $root=Get-NetworkUsbRoot4 $Letter
    $target=$root+'StationNet'
    $kit=Get-NetworkKit4 $Batch
    if ($kit.Pin -cne $Pin) {throw 'The selected kit changed. Select the kit again.'}
    $source=$kit.Batch+'\StationNet'
    $hashes=Get-NetworkUsbHashes4 $source $Pin
    Assert-NetworkUsbTarget4 $Letter $Identity
    if ((Get-NetworkDigest4 ($root+'sources\boot.wim')) -cne $kit.Media.BootHash) {
        throw 'The USB boot image differs from the verified native WinPE key.'
    }
    Assert-NetworkUsbTarget4 $Letter $Identity
    $old=$null
    if (Test-Path -LiteralPath $target) {
        $old=Get-NetworkUsbHashes4 $target
        $prior=$old['Kit.sha256']
        if ($prior -ceq $Pin) {
            Assert-NetworkUsbTarget4 $Letter $Identity
            return "Verified $target. Already up to date. No files changed."
        }
        if (!$Replace) {
            $ex=[InvalidOperationException]::new("A different verified kit exists at $target. Confirm replacement first.")
            $ex.Data['StationNetExistingPin']=$prior
            throw $ex
        }
        if ($prior -cne $ExistingPin) {throw 'USB kit changed after review. Check it again.'}
        $backup=New-NetworkUsbBackup4
        $null=New-Item -ItemType Directory -Path "$backup\StationNet"
        Copy-NetworkUsbFiles4 $target "$backup\StationNet" $old
        [IO.File]::WriteAllText("$backup\Kit.pin",$prior,[Text.Encoding]::ASCII)
    } elseif ($Replace) {throw 'USB kit missing after review. Check it again.'}

    $id=[Guid]::NewGuid().ToString('N')
    $stage="$target.stage-$id"
    $rollback="$target.rollback-$id"
    $moved=$published=$false
    Assert-NetworkUsbTarget4 $Letter $Identity
    $null=New-Item -ItemType Directory -Path $stage
    try {
        Copy-NetworkUsbFiles4 $source $stage $hashes
        if ((Get-NetworkKit4 $kit.Batch).Pin -cne $Pin) {throw 'The selected kit changed while copying.'}
        Assert-NetworkUsbTarget4 $Letter $Identity
        if ($old) {
            $null=Get-NetworkUsbHashes4 "$backup\StationNet" $prior
            $null=Get-NetworkUsbHashes4 $target $prior
            Move-NetworkUsbFolder4 $root $target $rollback
            $moved=$true
        }
        Move-NetworkUsbFolder4 $root $stage $target
        $published=$true
        $null=Get-NetworkUsbHashes4 $target $Pin
        Assert-NetworkUsbTarget4 $Letter $Identity
    } catch {
        $failure=$_.Exception.Message
        try {
            Assert-NetworkUsbTarget4 $Letter $Identity
            if ($published) {Move-NetworkUsbFolder4 $root $target $stage}
            if ($moved) {
                $null=Get-NetworkUsbHashes4 $rollback $prior
                Move-NetworkUsbFolder4 $root $rollback $target
                $null=Get-NetworkUsbHashes4 $target $prior
            }
            Remove-NetworkUsbStage4 $root $stage $hashes
        } catch {
            throw "Export interrupted. Check $root before use. $failure $($_.Exception.Message)"
        }
        throw "USB kit export failed. $failure"
    }
    if ($moved) {
        $null=Get-NetworkUsbHashes4 "$backup\StationNet" $prior
        $null=Get-NetworkUsbHashes4 $rollback $prior
        Assert-NetworkUsbTarget4 $Letter $Identity
        Remove-NetworkUsbStage4 $root $rollback $old
        return "Verified $target. Previous kit saved at $backup."
    }
    return "Copied and verified $target."
}
