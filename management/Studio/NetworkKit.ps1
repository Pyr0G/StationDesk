# Windows PowerShell 5.1. The template is part of the checked Server payload.
# The shared key and active kit record are created under the operator profile.
function Read-NetworkTemplate4 {
    $studio=Assert-NetworkFolder4 $PSScriptRoot
    $manifest=[IO.Path]::Combine([IO.Directory]::GetParent($studio).FullName,'SHA256SUMS.txt')
    $template="$studio\StationNetTemplate.zip"
    if (![IO.File]::Exists($template)) {
        throw 'This Server has no WinPE template. Use a Server built with -NetworkEvent, or choose an existing Kit.pin.'
    }
    Assert-NetworkFile4 $manifest 262144
    Assert-NetworkFile4 $template 4MB
    Add-Type -AssemblyName System.IO.Compression
    $file=[IO.File]::OpenRead($template)
    try {
        $trusted=[IO.File]::OpenRead($manifest)
        try {
            if (!$ui.Build -or $ui.Build -cne (Get-NetworkDigest4 $manifest) -or
                ((Get-NetworkDigest4 $template)+'  Studio\StationNetTemplate.zip') -cnotin [IO.File]::ReadAllLines($manifest)) {
                throw 'Server template verification failed. Reopen the verified StationDesk Server release.'
            }
        } finally {$trusted.Dispose()}
        $zip=[IO.Compression.ZipArchive]::new($file,[IO.Compression.ZipArchiveMode]::Read,$true)
        try {
            $expected=@(Get-NetworkPayloadNames4 | Where-Object {$_ -cne 'session.key'})
            if ($zip.Entries.Count -ne $expected.Count) {throw 'Expected nine receiver template files.'}
            $files=@{}
            foreach ($entry in $zip.Entries) {
                $name=$entry.FullName
                if ($name -cnotin $expected -or $files.ContainsKey($name) -or $entry.Length -lt 1 -or $entry.Length -gt 1MB) {
                    throw 'Unexpected file in receiver template.'
                }
                $inputStream=$entry.Open()
                try {
                    $bytes=[byte[]]::new($entry.Length)
                    $n=0
                    while ($n -lt $bytes.Length) {
                        $count=$inputStream.Read($bytes,$n,$bytes.Length-$n)
                        if (!$count) {throw "Incomplete receiver file $name."}
                        $n+=$count
                    }
                    if ($inputStream.ReadByte() -ne -1) {throw "Oversized receiver file $name."}
                    $files[$name]=$bytes
                } finally {$inputStream.Dispose()}
            }
            return $files
        } finally {$zip.Dispose()}
    } finally {$file.Dispose()}
}

function New-NetworkKit4 {
    if (!$ui.Server -or $ui.Demo -or $ui.NetworkDesk.Process) {throw 'Use the live Server with no sender running.'}
    $files=Read-NetworkTemplate4
    $root=Get-NetworkStoreRoot4
    $null=Assert-NetworkFolder4 ([IO.Path]::GetDirectoryName($root))
    if ([IO.DriveInfo]::new($root.Substring(0,3)).DriveType -ne 'Fixed') {
        throw 'Keep the private kit on the operator computer.'
    }
    $id=[guid]::NewGuid().ToString('N')
    $kits="$root\NetworkDeployment\Kits"
    $batch="$kits\Kit-$id"
    $kit="$batch\StationNet"
    foreach ($dir in $root,"$root\NetworkDeployment",$kits,$batch,$kit) {
        if (![IO.Directory]::Exists($dir)) {$null=[IO.Directory]::CreateDirectory($dir)}
        elseif ($dir -in $batch,$kit) {throw 'New kit folder already exists.'}
        $null=Assert-NetworkFolder4 $dir
    }
    $key=[byte[]]::new(32)
    $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($key)
        $files['session.key']=$key
        $rows=foreach ($name in (Get-NetworkPayloadNames4)) {
            $path="$kit\$name"
            $file=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try {$file.Write($files[$name],0,$files[$name].Length)} finally {$file.Dispose()}
            (Get-NetworkDigest4 $path)+'  '+$name
        }
    } finally {
        $rng.Dispose()
        [Array]::Clear($key,0,$key.Length)
    }
    [IO.File]::WriteAllLines("$kit\Kit.sha256",[string[]]$rows,[Text.Encoding]::ASCII)
    [IO.File]::WriteAllText("$batch\Kit.pin",(Get-NetworkDigest4 "$kit\Kit.sha256"),[Text.Encoding]::ASCII)
    $verified=Get-NetworkKit4 $batch
    # Publish only a complete verified batch. No existing receiver folder is edited.
    $record="$root\ActiveKit.txt"
    $next="$root\ActiveKit-$id.tmp"
    $text=$verified.Pin+[Environment]::NewLine+$batch+[Environment]::NewLine
    [IO.File]::WriteAllText($next,$text,[Text.UTF8Encoding]::new($false))
    if ([IO.File]::ReadAllText($next) -cne $text) {throw 'Cannot verify the active kit record.'}
    if ([IO.File]::Exists($record)) {
        Assert-NetworkFile4 $record 4096 0
        [IO.File]::Replace($next,$record,[NullString]::Value)
    } else {[IO.File]::Move($next,$record)}
    return $verified
}
