#Requires -Version 5.1
# Read archive members as data. Never load a package assembly or run a launcher.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Release,
      [Parameter(Mandatory)][ValidatePattern('^[A-Fa-f0-9]{64}\z')][string]$ReceiptSHA256,
      [ValidatePattern('^[a-fA-F0-9]{40}\z')][string]$RequiredPublisher,[switch]$ClientOnly,[switch]$ServerOnly)
$ErrorActionPreference='Stop'
if ($ServerOnly -and $ClientOnly){throw 'Choose only one role or omit both switches.'}
$root=Split-Path -Parent $PSScriptRoot
. "$root\management\Studio\Installation.ps1"
. "$root\management\Studio\Games.ps1"
. "$root\management\Studio\Sensors.ps1"
. "$root\management\Studio\VendorTools.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem
$folder=[IO.Path]::GetFullPath((Resolve-Path -LiteralPath $Release).Path).TrimEnd('\')
Assert-AppFolder4 $folder
function Test-ReceiptFile4([string]$Path,[string]$Digest) {
    if ($Digest -cnotmatch '^[A-F0-9]{64}\z' -or ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $Path).Hash -cne $Digest){throw "Unapproved or damaged $([IO.Path]::GetFileName($Path))."}
}
Test-ReceiptFile4 "$folder\Release.json" $ReceiptSHA256.ToUpperInvariant()
if ([IO.FileInfo]::new("$folder\Release.json").Length -gt 32768){throw 'Excessive build receipt.'}
$record=[IO.File]::ReadAllText("$folder\Release.json")|ConvertFrom-Json
# The caller selects the expected roles independently of the supplied receipt.
[string[]]$roles=if ($ClientOnly) {'Client'} elseif ($ServerOnly) {'Server'} else {'Server','Client'}
if (@($record.Applications).Count -ne $roles.Count){throw "Expected $($roles.Count) app receipts."}
foreach($pin in $record.PresetSHA256,$record.SeatListSHA256){
    if ($pin -and ($pin -isnot [string] -or $pin -notmatch '^[A-Fa-f0-9]{64}\z')){throw 'Invalid release input digest.'}
}
$summaryPath="$folder\SHA256SUMS.txt"
if (([IO.File]::GetAttributes($summaryPath) -band [IO.FileAttributes]::ReparsePoint) -or
    [IO.FileInfo]::new($summaryPath).Length -gt 300){throw 'Unexpected archive summary.'}
$summary=[IO.File]::ReadAllLines($summaryPath)
if ($summary.Count -ne $roles.Count){throw "Expected $($roles.Count) ZIP digests."}
foreach ($role in $roles){
    $row=@($record.Applications|Where-Object Role -ceq $role)
    if ($row.Count -ne 1 -or $row[0].Version -cne '4.1.0' -or $row[0].Signed -isnot [bool]){throw "Unknown or duplicate $role release."}
    $app=$row[0]
    foreach ($key in 'ArchiveSHA256','ManifestSHA256','PayloadSHA256'){
        if ($app.$key -isnot [string] -or $app.$key -cnotmatch '^[A-F0-9]{64}\z'){throw "Missing or invalid $role $key."}
    }
    if ($app.Signed -and ($app.Signer -isnot [string] -or $app.Signer -notmatch '^[A-Fa-f0-9]{40}\z')){throw "Missing $role publisher."}
    if ($app.Executable -cne "$role\StationDesk.$role.exe" -and $app.Executable -cne "$folder\$role\StationDesk.$role.exe"){throw "Wrong $role executable path."}
    if ($RequiredPublisher -and (!$app.Signed -or $app.Signer -ine $RequiredPublisher)){throw "Unapproved $role publisher."}
    $base="$folder\$role"
    $zip="$folder\$role.zip"
    Test-ReceiptFile4 $zip $app.ArchiveSHA256
    if ("$($app.ArchiveSHA256)  $role.zip" -cnotin $summary){throw 'Inconsistent ZIP digest list.'}
    $items=Confirm-AppRelease4 $base $role $app.ManifestSHA256
    if ($items['Payload.sha256'] -cne $app.PayloadSHA256){throw 'Unexpected launcher payload digest.'}
    foreach ($asset in 'README.md','Games.md','Maintenance.md','Packaging.md','Sensors.md','Transport.md'){
        if (!$items.ContainsKey("Studio\$asset")){throw "Missing $role help asset $asset."}
    }
    if ([IO.File]::ReadAllText("$base\Studio\App.ps1").Contains("'Guide'") -and !$items.ContainsKey('Studio\Guide.ps1')){
        throw "Missing $role offline help."
    }
    $net=@('Studio\NetworkDeployment.ps1','Studio\NetworkRunner.ps1','Studio\StationNet.exe')
    $kitScripts=@('Studio\NetworkKit.ps1','Studio\NetworkUsb.ps1')
    $template='Studio\StationNetTemplate.zip'
    $hasTemplate=$items.ContainsKey($template)
    if ($hasTemplate -or [IO.File]::ReadAllText("$base\Studio\App.ps1").Contains('NetworkKit.ps1') -or
        @($kitScripts | Where-Object {$items.ContainsKey($_)}).Count) {
        $net+=$kitScripts
    }
    $netFiles=@($net | Where-Object {$items.ContainsKey($_)})
    if (@($items.Keys | Where-Object {$_ -match '(^|\\)(session\.key|Kit\.pin|Kit\.sha256)$'}).Count){throw 'Private kit material inside the application.'}
    if ($role -eq 'Client'){
        if ($netFiles.Count -or $hasTemplate){throw 'StationNet belongs only in Server.'}
        if ($items.ContainsKey('Studio\Transport.ps1') -or !$items.ContainsKey('Studio\Endpoint.ps1') -or
            $items.ContainsKey('Field\Operator.ps1')){throw 'Wrong client role.'}
        $vendorFiles=@($items.Keys|Where-Object {$_ -like 'Studio\Vendors\*'})
        $vendorRows=@($record.VendorTools|Where-Object {$_})
        if ($vendorRows.Count -ne $vendorFiles.Count){throw 'Unexpected vendor package contents.'}
        $vendorSeen=@{}
        foreach ($tool in $vendorRows){
            $spec=Get-InstallerSpec4 $tool.Tool
            $key="Studio\Vendors\$($spec.Id)-Installer.exe"
            if ($vendorSeen.ContainsKey($key) -or $items[$key] -cne $tool.Hash -or $tool.Id -cne $spec.Id){throw 'Unapproved vendor installer.'}
            $vendorSeen[$key]=$true
            $checked=Confirm-VendorInstaller4 $tool.Tool "$base\$key" $tool.Hash
            if ($checked.Version -cne $tool.Version -or $checked.Publisher -cne $tool.Publisher){throw 'Changed vendor installer metadata.'}
        }
        if ($record.PresetSHA256){
            $preset=Get-StudioPreset "$base\Studio\Preset"
            if ($preset.ManifestHash -cne $record.PresetSHA256 -or $items['Studio\Defaults\event.cfg'] -cne $preset.Hash -or
                !$items.ContainsKey('Studio\Defaults\autoexec.cfg') -or !$items.ContainsKey('Studio\FactoryBackup\original.json')){
                throw 'Expected the checked default and original marker.'
            }
        }
        $startupText=[IO.File]::ReadAllText("$base\Station\Set-StationSshStartup.ps1")
        if (![string]::IsNullOrEmpty($items['Station\12-Management.ps1']) -and
            !$startupText.Contains($items['Station\12-Management.ps1'])){throw 'Wrong verifier digest in station startup helper.'}
        foreach ($name in '12-Management.ps1','Set-StationSshStartup.ps1'){
            $pin=$items["Station\$name"]
            if (!$pin -or ![IO.File]::ReadAllText("$base\Field\Station.ps1").Contains($pin)){throw 'Invalid station helper binding.'}
        }
    } else {
        # Older verified releases predate the optional network sender.
        if (($hasTemplate -or $netFiles.Count -or [IO.File]::ReadAllText("$base\Studio\App.ps1").Contains('NetworkDeployment')) -and
            $netFiles.Count -ne $net.Count){throw 'Incomplete StationNet sender package.'}
        if ($hasTemplate) {
            $allowed=@('10-Accounts.ps1','Deploy-Network.ps1','GameFiles.sha256','Load.cmd','Menu.ps1',
                'Reference.sha256','StationNet.exe','Target.ps1','Test-StationBoot.ps1')
            $receiver=[IO.Compression.ZipFile]::OpenRead("$base\$template")
            try {
                if ($receiver.Entries.Count -ne $allowed.Count) {throw 'Expected nine receiver files without keys.'}
                $found=@{}
                foreach ($entry in $receiver.Entries) {
                    if ($entry.FullName -cnotin $allowed -or $found.ContainsKey($entry.FullName) -or
                        $entry.Length -lt 1 -or $entry.Length -gt 1MB) {throw 'Invalid StationNet template entry.'}
                    $found[$entry.FullName]=$true
                }
            } finally {$receiver.Dispose()}
        }
        if ($items.ContainsKey('Studio\Endpoint.ps1') -or !$items.ContainsKey('Studio\Transport.ps1') -or
            !$items.ContainsKey('Field\Operator.ps1')){throw 'Wrong server role.'}
    }
    # Earlier releases may have PresentMon only on Server. For each present
    # copy, only the verified Intel console keeps its own publisher signature.
    $intelExe=$null
    $frameFiles=@($items.Keys | Where-Object {$_ -like 'Studio\PresentMon\*'})
    if ($frameFiles.Count) {
        $expected="Studio\PresentMon\$((Get-FrameProvider4).Name)"
        if ($frameFiles.Count -ne 2 -or $expected -cnotin $frameFiles -or 'Studio\PresentMon\LICENSE.txt' -cnotin $frameFiles) {
            throw "Unexpected $role PresentMon contents. Require the exact console and license pair."
        }
        $null=Confirm-FrameProvider4 "$base\Studio\PresentMon"
        $intelExe=$expected
    }
    if ($app.Signed){
        foreach ($name in $items.Keys){
            if ($name -notmatch '\.(ps1|exe)$' -or $name -ceq $intelExe -or ($role -eq 'Client' -and $vendorSeen.ContainsKey($name))){continue}
            $sig=Get-AuthenticodeSignature -LiteralPath "$base\$name"
            if ($sig.Status -ne 'Valid' -or !$sig.TimeStamperCertificate -or $sig.SignerCertificate.Thumbprint -cne $app.Signer){throw "Check timestamp and publisher for $name"}
        }
    }
    $seen=@{}
    $sha=[Security.Cryptography.SHA256]::Create()
    $archive=[IO.Compression.ZipFile]::OpenRead($zip)
    try {
        foreach ($entry in $archive.Entries){
            $path=$entry.FullName.Replace('/','\')
            if (!$path.StartsWith("$role\",[StringComparison]::Ordinal)){throw 'Unexpected package root.'}
            $name=$path.Substring($role.Length+1)
            if (!$items.ContainsKey($name) -or $seen.ContainsKey($name) -or $name -cnotin $items.Keys -or
                $entry.Length -ne [IO.FileInfo]::new("$base\$name").Length){throw 'Unexpected archive member.'}
            $stream=$entry.Open()
            try {$digest=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')}finally{$stream.Dispose()}
            if ($digest -cne $items[$name]){throw "Archive readback mismatch for $name."}
            $seen[$name]=$true
        }
        if ($seen.Count -ne $items.Count){throw 'Incomplete release archive.'}
    } finally {$archive.Dispose();$sha.Dispose()}
    [pscustomobject]@{Role=$role;Version=$app.Version;Files=$seen.Count;PublisherSigned=$app.Signed;Archive=$app.ArchiveSHA256;Manifest=$app.ManifestSHA256}
}
Test-ReceiptFile4 "$folder\Release.json" $ReceiptSHA256.ToUpperInvariant()
