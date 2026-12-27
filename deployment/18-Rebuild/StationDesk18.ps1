#Requires -Version 5.1
# Only the repository helpers run on the packaging computer. The candidate is data.
. "$PSScriptRoot\..\..\management\Studio\Installation.ps1"
. "$PSScriptRoot\..\..\management\Studio\SteamStartup.ps1"
$studioMenu18='ProgramData\Microsoft\Windows\Start Menu\Programs\StationDesk'
$studioHome18='Program Files\StationDesk'
$studioData18='Program Files\StationDesk Data'

function Get-LegacyMenu18 {
    foreach ($name in 'Station Setup','Player Checks','Game Sign-in') {"$studioMenu18\$name.cmd"}
}
function Get-StudioVersion18([string]$Digest) {
    if ($Digest -notmatch '^[A-Fa-f0-9]{64}\z'){throw 'Supply an independently recorded client manifest SHA-256.'}
    return 'Stage18-StationDesk-4.1-'+$Digest.Substring(0,16).ToUpperInvariant()
}
function Get-StudioFiles18([string]$StudioRoot,[string]$StudioManifestSha256) {
    $null=Get-StudioVersion18 $StudioManifestSha256
    $items=Confirm-AppRelease4 $StudioRoot Client $StudioManifestSha256
    foreach ($name in 'Studio\Endpoint.ps1','Studio\SteamStartup.ps1','Studio\Defaults\event.cfg','Studio\Defaults\autoexec.cfg',
        'Studio\FactoryBackup\original.json','Studio\Preset\event.cfg','Studio\Preset\graphics.txt','Studio\Preset\manifest.json',
        'Studio\StationDesk.ico','Station\12-Management.ps1','SeatGames\Games.ps1') {
        if (!$items.ContainsKey($name)){throw "Client is missing the required image file $name."}
    }
    if ($items['Studio\Preset\event.cfg'] -cne $items['Studio\Defaults\event.cfg'] -or
        [IO.File]::ReadAllText("$StudioRoot\Studio\FactoryBackup\original.json") -cne '{"Hash":"","Content":""}' -or
        $items.ContainsKey('Studio\Transport.ps1') -or $items.ContainsKey('Field\Operator.ps1')){throw 'Wrong client defaults or operator content in the image package.'}
    return $items
}
function Get-StudioPresetHashes18([string]$StudioRoot,[string]$StudioManifestSha256) {
    $files=Get-StudioFiles18 $StudioRoot $StudioManifestSha256
    return @{'event.cfg'=$files['Studio\Defaults\event.cfg'];'autoexec.cfg'=$files['Studio\Defaults\autoexec.cfg']}
}
function Get-StudioLinks18 {
    return [ordered]@{
        'Users\Public\Desktop\StationDesk Client.lnk'=''
        "$studioMenu18\StationDesk Client.lnk"=''
        "$studioMenu18\StationDesk Client Preview.lnk"='--preview'
    }
}
function Assert-StudioBytes18([string]$Path,[byte[]]$Expected) {
    if (!$Expected.Length -or !(Test-WimLeaf18 $Path) -or [IO.FileInfo]::new($Path).Length -ne $Expected.Length -or
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) -cne [Convert]::ToBase64String($Expected)){throw "Unexpected file in the offline image $Path"}
}
function Install-Studio18([string]$Mount,[string]$StudioRoot,[string]$StudioManifestSha256,[Collections.IDictionary]$Payload) {
    $ErrorActionPreference='Stop'
    Assert-Mount18 $Mount ([IO.Path]::Combine([IO.Path]::GetDirectoryName($Mount),'Windows18.wim'))
    $files=Get-StudioFiles18 $StudioRoot $StudioManifestSha256
    $links=Get-StudioLinks18
    foreach ($path in 'Program Files','Users\Public\Desktop',$studioMenu18,([IO.Path]::GetDirectoryName($steamStart18))){Assert-Directory18 $Mount $path}
    foreach ($path in (@($studioHome18,$studioData18)+@($links.Keys))){
        if (Test-Path -LiteralPath "$Mount\$path"){throw "Existing client or station data in the offline image $path."}
    }
    foreach ($path in Get-LegacyMenu18) {Assert-StudioBytes18 "$Mount\$path" $Payload[$path]}
    Assert-StudioBytes18 "$Mount\$steamStart18" (Get-SteamStartBytes18)
    Copy-AppTree4 $StudioRoot "$Mount\$studioHome18" $files
    $null=Confirm-AppRelease4 "$Mount\$studioHome18" Client $StudioManifestSha256
    [IO.File]::WriteAllText("$Mount\$studioHome18\ImageVersion.txt",(Get-StudioVersion18 $StudioManifestSha256),[Text.Encoding]::ASCII)
    $null=[IO.Directory]::CreateDirectory("$Mount\$studioData18\Games")
    $null=[IO.Directory]::CreateDirectory("$Mount\$studioData18\Incoming")
    [IO.File]::Copy("$Mount\$studioHome18\Studio\FactoryBackup\original.json","$Mount\$studioData18\Games\original.json",$false)
    foreach ($path in $links.Keys) {
        New-AppShortcut4 "$Mount\$path" "C:\$studioHome18\StationDesk.Client.exe" $links[$path] "C:\$studioHome18" "C:\$studioHome18\Studio\StationDesk.ico,0"
    }
    foreach ($path in Get-LegacyMenu18) {
        Assert-StudioBytes18 "$Mount\$path" $Payload[$path]
        [IO.File]::Delete("$Mount\$path")
    }
    Assert-StudioBytes18 "$Mount\$steamStart18" (Get-SteamStartBytes18)
    [IO.File]::WriteAllBytes("$Mount\$steamStart18",(Get-StartupCommandBytes4))
}
function Test-Studio18([string]$Mount,[string]$StudioRoot,[string]$StudioManifestSha256) {
    $ErrorActionPreference='Stop'
    $files=Get-StudioFiles18 $StudioRoot $StudioManifestSha256
    $links=Get-StudioLinks18
    $expected=@{}
    foreach ($key in $files.Keys){$expected["$studioHome18\$key"]=$files[$key]}
    $expected["$studioData18\Games\original.json"]=$files['Studio\FactoryBackup\original.json']
    $marker="$studioHome18\ImageVersion.txt"
    $expected[$marker]='marker'
    Assert-Directory18 $Mount "$studioData18\Incoming"
    if ([IO.Directory]::GetFileSystemEntries("$Mount\$studioData18\Incoming").Length){throw 'Unexpected file in incoming station data.'}
    $queue=[Collections.Generic.Queue[string]]::new()
    foreach ($path in $studioHome18,$studioData18){Assert-Directory18 $Mount $path;$queue.Enqueue($path)}
    while ($queue.Count){
        $dir=$queue.Dequeue()
        foreach ($child in [IO.Directory]::EnumerateFileSystemEntries("$Mount\$dir")){
            $key=$child.Substring($Mount.Length+1)
            if ([IO.Directory]::Exists($child)){
                Assert-Directory18 $Mount $key
                if ($key -ceq "$studioData18\Incoming"){continue}
                if (!@($expected.Keys|Where-Object {$_.StartsWith($key+'\',[StringComparison]::OrdinalIgnoreCase)}).Count){throw "Unexpected station folder $key."}
                $queue.Enqueue($key)
            } elseif (!$expected.ContainsKey($key) -or !(Test-WimLeaf18 $child)){throw "Unexpected station file or link $key."}
        }
    }
    foreach ($key in $expected.Keys){
        if ($key -eq $marker){Assert-StudioBytes18 "$Mount\$marker" ([Text.Encoding]::ASCII.GetBytes((Get-StudioVersion18 $StudioManifestSha256)));continue}
        if (!(Test-WimLeaf18 "$Mount\$key") -or (Get-FileHash -LiteralPath "$Mount\$key").Hash -cne $expected[$key]){throw "Installed client differs at $key."}
    }
    $shell=New-Object -ComObject WScript.Shell
    foreach ($key in $links.Keys){
        Assert-Directory18 $Mount ([IO.Path]::GetDirectoryName($key))
        if (!(Test-WimLeaf18 "$Mount\$key")){throw "Missing or redirected client shortcut $key."}
        $link=$shell.CreateShortcut("$Mount\$key")
        if ($link.TargetPath -ine "C:\$studioHome18\StationDesk.Client.exe" -or $link.WorkingDirectory -ine "C:\$studioHome18" -or
            $link.Arguments -cne $links[$key]){throw "Wrong shortcut target $key."}
    }
    foreach ($name in Get-LegacyMenu18){if(Test-Path -LiteralPath "$Mount\$name"){throw 'Obsolete Field shortcut is still installed.'}}
    Assert-Directory18 $Mount ([IO.Path]::GetDirectoryName($steamStart18))
    Assert-StudioBytes18 "$Mount\$steamStart18" (Get-StartupCommandBytes4)
    foreach ($start in ([IO.Path]::GetDirectoryName($steamStart18)),'ProgramData\Microsoft\Windows\Start Menu\Programs\Startup'){
        if ([IO.Directory]::Exists("$Mount\$start")){
            Assert-Directory18 $Mount $start
            foreach($item in [IO.Directory]::EnumerateFileSystemEntries("$Mount\$start")){
                if ($item -ine "$Mount\$steamStart18" -and [IO.Path]::GetFileName($item) -match 'Steam|StationDesk'){throw 'Duplicate Steam startup in offline image.'}
            }
        }
    }
}
