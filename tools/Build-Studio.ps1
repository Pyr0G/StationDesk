#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Output,[string]$SignerThumbprint,[uri]$TimestampServer,[string]$SignToolPath,
      [string]$PresetSource,[string]$PresetManifestHash,[string]$SteamSeats,[string]$SteamHash,[switch]$AllowUnassigned,[string]$PresentMonFolder,
      [System.Collections.IDictionary]$VendorInstallers,[switch]$ApprovedVendorDistribution,[switch]$ClientOnly,[switch]$ServerOnly,
      [ValidateNotNullOrEmpty()][string]$NetworkEvent,
      [ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$NetworkManifestSHA256,
      [ValidatePattern('^[0-9A-Fa-f]{64}\z')][string]$NetworkBootSHA256)
$ErrorActionPreference='Stop'
if ($ServerOnly -and $ClientOnly) {throw 'Choose only one role or omit both switches.'}
if (($NetworkEvent -or $NetworkManifestSHA256 -or $NetworkBootSHA256) -and
    !($NetworkEvent -and $NetworkManifestSHA256 -and $NetworkBootSHA256)) {
    throw 'Specify NetworkEvent, NetworkManifestSHA256 and NetworkBootSHA256 together.'
}
if ($ClientOnly -and $NetworkEvent) {throw 'The network receiver template belongs to the Server build.'}
if ($ServerOnly -and ($PresetSource -or $PresetManifestHash -or $VendorInstallers)) {throw 'Presets and vendor installers belong to the Client build.'}
$root=Split-Path -Parent $PSScriptRoot
$source="$root\management\Studio"
. "$source\Games.ps1"
. "$source\Sensors.ps1"
. "$source\VendorTools.ps1"
if ($VendorInstallers -and (!$ApprovedVendorDistribution -or $VendorInstallers.Count -gt 4)){
    throw 'Confirm distribution rights for the official vendor installers before packaging.'
}
$vendorRows=@()
if (($PresetSource -or $PresetManifestHash) -and (!$PresetSource -or $PresetManifestHash -notmatch '^[A-Fa-f0-9]{64}\z')) {
    throw 'Give the approved preset source and independent manifest digest together.'
}
if ($SteamSeats -or $SteamHash) {
    if (!$SteamSeats -or $SteamHash -notmatch '^[A-Fa-f0-9]{64}\z'){throw 'Supply an independently verified seat list digest.'}
    $seats=Get-SeatDocument4 $SteamSeats $SteamHash.ToUpperInvariant()
    if ($seats.Count -ne 10 -and !$AllowUnassigned){throw 'Expected ten distinct event account assignments.'}
    Write-Host ('Validated {0} assignments. Seat data is separate from application packages.' -f $seats.Count)
}
$compiler='C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (![IO.File]::Exists($compiler)) {throw 'Install Windows .NET Framework 4.8 with its x64 C# compiler.'}
. "$PSScriptRoot\Studio-Publisher.ps1"
. "$source\Installation.ps1"
$publisher=if ($SignerThumbprint -or $TimestampServer -or $SignToolPath){Get-ApprovedPublisher4 $SignerThumbprint $TimestampServer $SignToolPath}
if ($PresentMonFolder) {
    $frameExe=Confirm-FrameProvider4 $PresentMonFolder
    $frameName=(Get-FrameProvider4).Name
}
$allowed=@(
    'App','AutoCapture','ChromePolicy','Commands','Controller','Deployment','Desktop','Drivers','Endpoint','FirstVideo','FrameStream','GameDesk','Games','Guide',
    'GpuTelemetry','HwInfoMemory','Install','Installation','Inventory','Join','Launch','Local','Maintenance','Model','Operations','Pages','PlayerSession',
    'ManagementPing','Preferences','Publishing','Receive','RecordingCleanup','Reports','SeatMap','SensorCapture','Sensors','ServiceDesk','ServiceState',
    'SteamStartup','Transfer','Transport','UpdateWorker','VendorTools','VideoProfile','Widgets','Withdrawal','Worker'
)|ForEach-Object {"$_.ps1"}
$allowed+=@('Mark.png','StationDesk.ico','Shell.xaml','README.md','Games.md','Maintenance.md','Packaging.md','Sensors.md','Transport.md')
$Output=[IO.Path]::GetFullPath($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output))
if ($NetworkEvent) {
    $NetworkEvent=(Resolve-Path -LiteralPath $NetworkEvent -ErrorAction Stop).ProviderPath
    Assert-AppFolder4 $NetworkEvent
    Assert-AppFolder4 $Output
    if ($Output.StartsWith($NetworkEvent.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Use an output directory outside the source Event folder.'
    }
    $launcher=(Get-Command py.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
}
if (Test-Path -LiteralPath $Output) {throw 'Choose a new release directory.'}
$null=New-Item -ItemType Directory -Path $Output
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Copy-AppFile([string]$From,[string]$To) {
    if ([IO.File]::GetAttributes($From) -band [IO.FileAttributes]::ReparsePoint) {throw "Refusing link $From"}
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($To))
    [IO.File]::Copy($From,$To,$false)
}
function Write-Manifest([string]$Dir,[string]$FileName) {
    $rows=foreach ($f in (Get-ChildItem -LiteralPath $Dir -File -Recurse | Sort-Object FullName)) {
        $hash=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
        $hash+'  '+$f.FullName.Substring($Dir.Length+1)
    }
    [IO.File]::WriteAllLines("$Dir\$FileName",[string[]]$rows,[Text.Encoding]::ASCII)
    (Get-FileHash -LiteralPath "$Dir\$FileName").Hash
}
function New-StudioSender4([string]$Destination) {
    # The verified receiver manifest supplies media metadata for each deployment.
    $net="$root\deployment\Network"
    & $compiler /nologo /noconfig /target:exe /platform:x64 /optimize+ /warnaserror+ /r:System.dll /r:System.Core.dll "/out:$Destination" "$net\Protocol.cs" "$net\Multicast.cs" "$net\Sender.cs" "$net\StudioSender.cs"
    if ($LASTEXITCODE -ne 0 -or ![IO.File]::Exists($Destination)) {throw 'Compilation failed for the StationNet sender.'}
    if ($publisher){Add-PublisherSignature4 $Destination $publisher}
}
$roles=if ($ClientOnly) {'Client'} elseif ($ServerOnly) {'Server'} else {'Server','Client'}
$receipts=@(foreach ($role in $roles) {
    $dir="$Output\$role"
    $exe="StationDesk.$role.exe"
    $omit=if ($role -eq 'Server') {'Endpoint.ps1'} else {'Transport.ps1'}
    Copy-AppFile "$root\LICENSE" "$dir\Studio\LICENSE.txt"
    foreach ($name in $allowed) {
        if ($name -eq $omit){continue}
        Copy-AppFile "$source\$name" "$dir\Studio\$name"
    }
    foreach ($file in 'App.ps1','Shell.xaml','Mark.png','StationDesk.ico','Install.ps1','Maintenance.ps1','Maintenance.md') {
        if (![IO.File]::Exists("$dir\Studio\$file")) {throw "Missing $file"}
    }
    if ($PresentMonFolder) {
        # Stage18 installs the Client tree directly. Keep the original Intel pair
        # in each requested role and verify its bytes again before sealing it.
        Copy-AppFile $frameExe "$dir\Studio\PresentMon\$frameName"
        Copy-AppFile "$PresentMonFolder\LICENSE.txt" "$dir\Studio\PresentMon\LICENSE.txt"
        $null=Confirm-FrameProvider4 "$dir\Studio\PresentMon"
    }
    if ($role -eq 'Server') {
        New-StudioSender4 "$dir\Studio\StationNet.exe"
        foreach ($script in 'NetworkDeployment.ps1','NetworkRunner.ps1','NetworkKit.ps1','NetworkUsb.ps1') {
            Copy-AppFile "$source\$script" "$dir\Studio\$script"
        }
        if ($NetworkEvent) {
            # Validate the pinned release and embed only the receiver files, before sealing the payload.
            $template="$dir\Studio\StationNetTemplate.zip"
            & $launcher -3 -B "$root\deployment\Network\build.py" --event $NetworkEvent --manifest-sha256 $NetworkManifestSHA256 --boot-sha256 $NetworkBootSHA256 --template $template | Out-Host
            if ($LASTEXITCODE -ne 0 -or ![IO.File]::Exists($template)) {throw 'StationNet receiver template failed.'}
        }
        $files='Field\Operator.ps1','Laptop\Kit\Setup-Event.ps1'
    } else {
        $files='Field\Station.ps1','Field\Diagnostics.ps1','Field\RemoteDesktop.ps1','Field\Notifications.ps1','Field\Chrome.ps1',
            'Station\12-Management.ps1','Station\Set-StationSshStartup.ps1'
        Copy-AppFile "$root\deployment\18-Rebuild\SeatGames\Games.ps1" "$dir\SeatGames\Games.ps1"
        Copy-AppFile "$source\RiotSetup.ps1" "$dir\Studio\RiotSetup.ps1"
        Copy-AppFile "$source\PlayerPicture.ps1" "$dir\Studio\PlayerPicture.ps1"
        if ((Get-FileHash -LiteralPath "$dir\Studio\Mark.png").Hash -cne 'B58A65AFDC1108598E72754574458F2CC260A2101912AB394F1E4D027E7A2641') {
            throw 'Unexpected player account picture.'
        }
    }
    foreach ($file in $files) {Copy-AppFile "$root\management\$file" "$dir\$file"}
    Set-StudioScriptSignatures4 $dir $role $publisher
    foreach ($script in Get-ChildItem -LiteralPath $dir -File -Recurse -Filter '*.ps1') {
        $t=$e=$null
        $null=[Management.Automation.Language.Parser]::ParseFile($script.FullName,[ref]$t,[ref]$e)
        if ($e) {throw "$($script.Name) $($e[0].Extent.StartLineNumber) $($e[0].Message)"}
    }
    if ($PresetSource -and $role -eq 'Client') {
            $null=New-StudioPreset -Source $PresetSource -Destination "$dir\Studio\Preset"
            $null=New-Item -ItemType Directory -Path "$dir\Studio\Defaults"
            $verified=Initialize-StudioImagePreset -Bundle "$dir\Studio\Preset" -CfgFolder "$dir\Studio\Defaults" -BackupFolder "$dir\Studio\FactoryBackup"
            if ($verified.ManifestHash -ine $PresetManifestHash) {throw 'Unexpected CS2 preset digest.'}
    }
    if ($role -eq 'Client' -and $VendorInstallers -and $VendorInstallers.Count){
        $folder="$dir\Studio\Vendors"
        $null=New-Item -ItemType Directory -Path $folder
        foreach ($tool in @($VendorInstallers.Keys|Sort-Object)){
            $item=$VendorInstallers[$tool]
            $checked=Copy-VendorInstaller4 $tool $item.Path $item.SHA256 $folder
            $vendorRows+=@($checked|Select-Object Id,Tool,Publisher,Version,Hash)
        }
    }
    $payload=Write-Manifest $dir 'Payload.sha256'
    $generated="$Output\$role.Build.cs"
    [IO.File]::WriteAllText($generated,'internal static class Build { internal const string PayloadDigest = "'+$payload+'"; }')
    foreach ($entry in $exe,'Preview.exe','Install.exe') {
        $symbol=[IO.Path]::GetFileNameWithoutExtension($entry).ToUpperInvariant()
        if ($entry -eq $exe) {$symbol='MAIN'}
        & $compiler /nologo /target:winexe /platform:x64 /optimize+ /debug- /r:System.Windows.Forms.dll "/define:$($role.ToUpperInvariant()),$symbol" "/win32icon:$source\StationDesk.ico" "/out:$dir\$entry" "$source\Host.cs" $generated
        if ($LASTEXITCODE -ne 0 -or ![IO.File]::Exists("$dir\$entry")) {throw "Compilation failed for $role $entry."}
        if ($publisher){Add-PublisherSignature4 "$dir\$entry" $publisher}
    }
    $digest=Write-Manifest $dir 'SHA256SUMS.txt'
    $null=Confirm-AppRelease4 $dir $role $digest
    [IO.Compression.ZipFile]::CreateFromDirectory($dir,"$Output\$role.zip",'Optimal',$true)
    # Local shortcuts stay outside the portable packages. The installer regenerates them at the destination.
    $shell=New-Object -ComObject WScript.Shell
    foreach ($mode in 'GUI','Preview') {
        $link=$shell.CreateShortcut("$Output\$role PowerShell $mode.lnk")
        $link.TargetPath=Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
        $link.Arguments="-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File ""$dir\Studio\App.ps1"" -Role $role"
        if ($mode -eq 'Preview') {$link.Arguments+=' -Preview'}
        $link.IconLocation="$dir\Studio\StationDesk.ico,0"
        $link.WorkingDirectory=$dir
        $link.Save()
    }
    [pscustomobject]@{Role=$role;Signer=if ($publisher){$publisher.Signer}else{[string]::Empty};Version='4.1.0';ManifestSHA256=$digest;PayloadSHA256=$payload;ArchiveSHA256=(Get-FileHash -LiteralPath "$Output\$role.zip").Hash;Executable="$role\$exe";Signed=[bool]$SignerThumbprint}
})
[IO.File]::WriteAllLines("$Output\SHA256SUMS.txt",[string[]]@($receipts|ForEach-Object {"$($_.ArchiveSHA256)  $($_.Role).zip"}),[Text.Encoding]::ASCII)
$record=[ordered]@{BuildUTC=[datetime]::UtcNow.ToString('o');PresetSHA256=$PresetManifestHash;SeatListSHA256=$SteamHash;VendorTools=$vendorRows;Applications=$receipts}
[IO.File]::WriteAllText("$Output\Release.json",($record|ConvertTo-Json -Depth 4))
$receipts
