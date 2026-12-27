# Package intake shared by interactive setup, physical pilot tests and offline imaging.
function Assert-AppFolder4([string]$Path) {
    if ($Path -notmatch '^[a-zA-Z]:\\[^:]+$' -or [IO.Path]::GetFullPath($Path) -ine $Path){throw 'Use an absolute local installation folder.'}
    $item=[IO.DirectoryInfo]::new($Path)
    while ($item) {
        if ($item.Exists -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Refusing a linked installation directory.'}
        $item=$item.Parent
    }
}
function Test-AppManifest4([string]$Folder,[string]$Manifest,[string]$Digest=''){
    $items=@{}
    $manifestPath="$Folder\$Manifest"
    if (([IO.File]::GetAttributes($manifestPath) -band [IO.FileAttributes]::ReparsePoint) -or [IO.FileInfo]::new($manifestPath).Length -gt 262144){throw 'Invalid release manifest.'}
    if ($Digest -and (Get-FileHash -LiteralPath $manifestPath).Hash -ine $Digest){throw "Unapproved manifest $Manifest."}
    foreach ($row in [IO.File]::ReadAllLines($manifestPath)){
        if ($row -cnotmatch '^([A-F0-9]{64})  ((?:[A-Za-z0-9_-]+\\)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.[A-Za-z0-9]+)\z'){throw 'Invalid release manifest entry.'}
        $key=$Matches[2];$hash=$Matches[1]
        if ($key.Contains('..') -or $items.ContainsKey($key) -or $key -ieq $Manifest){throw 'Invalid or duplicate package path.'}
        $file="$Folder\$key"
        Assert-AppFolder4 ([IO.Path]::GetDirectoryName($file))
        if (([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint) -or (Get-FileHash -LiteralPath $file).Hash -cne $hash){throw "Damaged file $key"}
        $items.Add($key,$hash)
    }
    return $items
}
function Confirm-AppRelease4([string]$Folder,[ValidateSet('Server','Client')][string]$Role,[string]$Digest='',[switch]$Installed) {
    Assert-AppFolder4 $Folder
    $items=Test-AppManifest4 $Folder SHA256SUMS.txt $Digest
    foreach ($required in "StationDesk.$Role.exe",'Preview.exe','Install.exe','Studio\App.ps1','Studio\Install.ps1','Payload.sha256'){
        if (!$items.ContainsKey($required)){throw "Missing $required"}
    }
    $payload=Test-AppManifest4 $Folder Payload.sha256 $items['Payload.sha256']
    foreach($name in $payload.Keys){if($items[$name] -cne $payload[$name]){throw 'Inconsistent payload and archive manifests.'}}
    foreach($name in $items.Keys){
        if (!$payload.ContainsKey($name) -and $name -cnotin "StationDesk.$Role.exe",'Preview.exe','Install.exe','Payload.sha256'){throw 'Unexpected file outside launcher payload.'}
        if ($name -match '\.(?:csv|vdf|key|pem|pfx)$|(^|\\)(?:Event|Audit|Transfers|Secrets|\.ssh)(\\|$)'){throw 'Event data cannot ship in an application.'}
    }
    $items.Add('SHA256SUMS.txt',(Get-FileHash -LiteralPath "$Folder\SHA256SUMS.txt").Hash)
    $dirs=[Collections.Generic.Queue[string]]::new()
    $dirs.Enqueue($Folder)
    while($dirs.Count){
        foreach($file in [IO.Directory]::EnumerateFileSystemEntries($dirs.Dequeue())){
            $relative=$file.Substring($Folder.Length+1)
            if (([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected link in the release tree.'}
            if ([IO.Directory]::Exists($file)){
                if (!@($items.Keys|Where-Object {$_.StartsWith($relative+'\',[StringComparison]::OrdinalIgnoreCase)}).Count){throw "Unexpected folder $relative."}
                $dirs.Enqueue($file);continue
            }
            if ($Installed -and $Role -eq 'Client' -and $relative -ceq 'ImageVersion.txt'){
                $null=Read-ImageVersion4 $file
                continue
            }
            if (!$items.ContainsKey($relative)){throw "Unexpected package file $relative"}
        }
    }
    if ($Digest -and $items['SHA256SUMS.txt'] -ine $Digest){throw 'Release manifest changed during verification.'}
    return $items
}
function Read-ImageVersion4([string]$Path) {
    if (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -or [IO.FileInfo]::new($Path).Length -gt 128){throw 'Invalid installed image marker.'}
    $label=[IO.File]::ReadAllText($Path)
    if ($label -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_ .+-]{0,62}(\r?\n)?\z'){throw 'Unexpected installed image marker.'}
    return $label
}
function Copy-AppTree4([string]$Source,[string]$Destination,$Items){
    Assert-AppFolder4 $Destination
    if (Test-Path -LiteralPath $Destination){throw 'Staging folder already exists.'}
    $null=[IO.Directory]::CreateDirectory($Destination)
    foreach ($key in $Items.Keys) {
        $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$Destination\$key"))
        [IO.File]::Copy("$Source\$key","$Destination\$key",$false)
    }
}
function New-AppShortcut4([string]$Path,[string]$Target,[string]$Arguments,[string]$Working,[string]$Icon) {
    Assert-AppFolder4 ([IO.Path]::GetDirectoryName($Path))
    if ([IO.File]::Exists($Path) -and ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint)){throw 'Unexpected shortcut link.'}
    $shell=New-Object -ComObject WScript.Shell
    $lnk=$shell.CreateShortcut($Path)
    $lnk.TargetPath=$Target;$lnk.Arguments=$Arguments;$lnk.WorkingDirectory=$Working
    $lnk.IconLocation=$Icon;$lnk.Save()
    $check=$shell.CreateShortcut($Path)
    if ($check.TargetPath -ine $Target -or $check.Arguments -cne $Arguments){throw 'Windows could not verify the shortcut.'}
}
function Set-AppShortcuts4([string]$Desktop,[string]$Menu,[string]$Destination,[ValidateSet('Client','Server')][string]$Role) {
    $ErrorActionPreference='Stop'
    $name="StationDesk $Role"
    $target="$Destination\StationDesk.$Role.exe"
    $tag=[guid]::NewGuid().ToString('N')
    $paths=[ordered]@{"$Desktop\$name.lnk"='';"$Menu\$name.lnk"='';"$Menu\$name Preview.lnk"='--preview'}
    $identity=New-Object -ComObject WScript.Shell
    $pending=@{}
    $changes=[Collections.Generic.Stack[string]]::new()
    $backups=@{}
    $done=$false
    try {
        # Create and verify all three links before replacing a live one.
        foreach ($path in $paths.Keys){
            $parent=[IO.Path]::GetDirectoryName($path)
            Assert-AppFolder4 $parent
            $null=[IO.Directory]::CreateDirectory($parent)
            if (Test-Path -LiteralPath $path){
                if (![IO.File]::Exists($path) -or ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -or
                    $identity.CreateShortcut($path).TargetPath -ine $target){throw "Existing shortcut belongs to another application. Check $path"}
                $backups[$path]="$path.old-$tag"
            }
            $temp="$path.new-$tag.lnk"
            $pending[$path]=$temp
            New-AppShortcut4 $temp $target $paths[$path] $Destination "$Destination\Studio\StationDesk.ico,0"
        }
        foreach($path in $paths.Keys){
            if($backups.ContainsKey($path)){[IO.File]::Replace($pending[$path],$path,$backups[$path])}
            else {[IO.File]::Move($pending[$path],$path)}
            $changes.Push($path)
        }
        $done=$true
    } finally {
        if (!$done){
            while ($changes.Count){
                $path=$changes.Pop()
                if($backups.ContainsKey($path)){[IO.File]::Replace($backups[$path],$path,[NullString]::Value)}
                else {[IO.File]::Delete($path)}
            }
        }
        # A failed housekeeping deletion must not roll back an already complete install.
        foreach ($file in $pending.Values){try {[IO.File]::Delete($file)}catch{Write-Warning 'Check the unused shortcut staging file.'}}
        if ($done){foreach ($file in $backups.Values){try {[IO.File]::Delete($file)}catch{Write-Warning 'Check the old shortcut backup.'}}}
    }
}
function Install-AppTree4([string]$Source,[string]$Destination,[string]$Role,[string]$Digest,[scriptblock]$OnInstalled,[switch]$Repair) {
    if ($Digest -notmatch '^[0-9A-Fa-f]{64}\z'){throw 'A trusted package digest is required.'}
    $items=Confirm-AppRelease4 $Source $Role $Digest -Installed:($Source -ieq $Destination)
    Assert-AppFolder4 $Destination
    $tag=[guid]::NewGuid().ToString('N')
    $parent=[IO.Path]::GetDirectoryName($Destination)
    $prefix=[IO.Path]::GetFileName($Destination)
    $stage="$parent\$prefix.pending-$tag"
    $backup="$parent\$prefix.previous-$tag"
    $existing=[IO.Directory]::Exists($Destination)
    if ($Repair -and (!$existing -or $Source -ieq $Destination)){throw 'Start repair from a separate verified copy of the installed release.'}
    if ($Source -ine $Destination -and ($Source.StartsWith("$Destination\",[StringComparison]::OrdinalIgnoreCase) -or
        $Destination.StartsWith("$Source\",[StringComparison]::OrdinalIgnoreCase))){throw 'Keep the installer separate from the installed application.'}
    if ($existing){
        if ($Repair) {
            if (![IO.File]::Exists("$Destination\SHA256SUMS.txt") -or ([IO.File]::GetAttributes("$Destination\SHA256SUMS.txt") -band [IO.FileAttributes]::ReparsePoint) -or (Get-FileHash -LiteralPath "$Destination\SHA256SUMS.txt").Hash -ine $Digest){throw 'Repair requires the same verified release manifest.'}
        } else {
            $current=Confirm-AppRelease4 $Destination $Role -Installed
            if ($current['SHA256SUMS.txt'] -ieq $Digest){
                if ($OnInstalled){& $OnInstalled}
                return 'Verified existing files and refreshed shortcuts.'
            }
        }
    }
    Copy-AppTree4 $Source $stage $items
    $null=Confirm-AppRelease4 $stage $Role $Digest
    if ($existing -and $Role -eq 'Client' -and [IO.File]::Exists("$Destination\ImageVersion.txt")){
        $value=Read-ImageVersion4 "$Destination\ImageVersion.txt"
        [IO.File]::WriteAllText("$stage\ImageVersion.txt",$value)
    }
    if ($existing){[IO.Directory]::Move($Destination,$backup)}
    $swapped=$false
    try {
        [IO.Directory]::Move($stage,$Destination);$swapped=$true
        $null=Confirm-AppRelease4 $Destination $Role $Digest -Installed
        if ($OnInstalled){& $OnInstalled}
    } catch {
        if ($swapped){[IO.Directory]::Move($Destination,$stage)}
        if ($existing){[IO.Directory]::Move($backup,$Destination)}
        throw
    }
    if ($existing){return "Installed and verified. Previous release retained at $backup"}
    return "Installed and verified in $Destination"
}
