#Requires -Version 5.1
# Offline fixture tests. No real game, launcher, account or disk operations.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\GameContent.ps1"
function Write-FixtureHeader([string]$Path) {
    # Non-runnable DOS / x64 PE header for the game layout check.
    $header=[byte[]]::new(128)
    $header[0]=0x4D; $header[1]=0x5A; $header[60]=64
    $header[64]=0x50; $header[65]=0x45; $header[68]=0x64; $header[69]=0x86
    $header[88]=0x0B; $header[89]=0x02
    [IO.File]::WriteAllBytes($Path,$header)
}
function Expect([bool]$Valid,[string]$Label) {
    if (!$Valid) {throw "Game content test failed: $Label"}
    "PASS $Label"
}
function Reject([scriptblock]$Action,[string]$Label,[string]$Reason='*') {
    try {$null=& $Action} catch {
        if ($_.Exception.Message -notlike $Reason) {throw}
        "PASS rejected $Label"
        return
    }
    throw "Accepted unexpected $Label"
}
function FakeFile([string]$File,[string]$Content='fixture') {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($File))
    [IO.File]::WriteAllText($File,$Content)
}
$leaf='game-fixture-'+[guid]::NewGuid().ToString('N')
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$test=[IO.Path]::Combine($temp,$leaf)
$null=New-Item -Path $test -ItemType Directory
try {
    $ssd="$test\GameContent"
    $null=New-Item -Path $ssd -ItemType Directory
    $mount="$test\Offline"
    foreach ($hive in 'SYSTEM','SOFTWARE') {FakeFile "$mount\Windows\System32\config\$hive"}
    Reject {Test-GameContentPackage -Game Unknown -ContentRoot $ssd} 'unknown game'
    Reject {Assert-GamePath18 "$ssd\..\GameContent"} 'traversal'
    Reject {Assert-GamePath18 "$test\GAMECO~1"} 'short-name alias' '*plain local game path*'
    Reject {Assert-GamePath18 "$test\\GameContent"} 'ambiguous separator' '*plain local game path*'
    Reject {Assert-GamePath18 "$ssd\X:Y"} 'alternate stream'
    Reject {Assert-GamePath18 '\\server\share'} 'remote root'
    Reject {Assert-GameItem18 ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory)} 'junction attributes' '*Links in a game path*'
    Reject {Assert-GameItem18 ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Archive)} 'file link attributes' '*Links in a game path*'
    $ordinary="$mount\Windows\System32\config\SYSTEM"
    Expect (!(Test-GameWimFile18 $ordinary)) 'ordinary file has no WIM tag'
    Reject {Assert-GameItem18 ([IO.FileAttributes]::ReparsePoint) $ordinary} 'untagged file as WIM' '*Links in a game path*'
    $guard=[IO.File]::Open($ordinary,'Open','Read','None')
    try {Reject {Assert-GameMount18 $mount} 'in-use hive'} finally {$guard.Dispose()}
    $archives=@{
        CS2='game\csgo\pak01_000.vpk'
        VALORANT='ShooterGame\Content\Paks\test.pak'
        Fortnite='FortniteGame\Content\Paks\test.ucas'
    }
    foreach ($game in 'CS2','VALORANT','Fortnite') {
        $layout=Get-GameLayout18 $game
        $src="$test\Clean\$($layout.Source)"
        $expected="$mount\$($layout.Target)"
        $asset=$archives[$game]
        $bin=$layout.Binary
        $dataRoot=[IO.Path]::GetDirectoryName($asset)
        $new=@{Game=$game;Source=$src;ContentRoot=$ssd}
        $read=@{Game=$game;ContentRoot=$ssd}
        FakeFile "$src\$bin"
        FakeFile "$src\$dataRoot\autoexec.cfg"
        FakeFile "$src\$dataRoot\loginusers.vdf"
        FakeFile "$src\$dataRoot\Saved\Cache\file.pak"
        FakeFile "$src\$dataRoot\credentials.json"
        FakeFile "$src\userdata\user\file.dll"
        Reject {New-GameContentPackage @new} "$game without verification" '*fresh launcher*'
        Reject {New-GameContentPackage @new -VerifiedCleanSource} "$game missing archive" '*game executable or archives*'
        FakeFile "$src\$asset" ('0123456789'*110000)
        $extra=switch ($game) {
            'CS2' {'game\csgo\gameinfo.gi';'game\csgo\pak01_dir.vpk'}
            'VALORANT' {'VALORANT.exe'}
            'Fortnite' {'FortniteGame\Content\Paks\test.utoc'}
        }
        Reject {New-GameContentPackage @new -VerifiedCleanSource} "$game missing companion files" '*Missing*'
        if ($game -eq 'CS2') {
            FakeFile "$src\game\csgo\gameinfo.gi"
            Reject {New-GameContentPackage @new -VerifiedCleanSource} 'CS2 missing VPK directory' '*container index*'
        }
        foreach ($name in $extra) {FakeFile "$src\$name"}
        Reject {New-GameContentPackage @new -VerifiedCleanSource} "$game mislabeled executable" '*x64 Windows*'
        Write-FixtureHeader "$src\$bin"
        $result=New-GameContentPackage @new -VerifiedCleanSource
        Expect ($result.Files -eq (2+@($extra).Count) -and $result.Bytes -eq (1100128+7*@($extra).Count)) "$game runtime and archive only"
        $manifest="$ssd\$game\SHA256SUMS.txt"
        $hash=(Get-FileHash -LiteralPath $manifest).Hash
        Expect ($result.ManifestHash -ceq $hash) "$game independent manifest read-back"
        $params=@{Game=$game;ContentRoot=$ssd;ExpectedManifestHash=$hash}
        $checked=Test-GameContentPackage @params
        Expect ($checked.Bytes -eq $result.Bytes) "$game verified"
        Reject {New-GameContentPackage @new -VerifiedCleanSource} "$game duplicate package" '*No overwrite*'
        Reject {Install-GameContentPackage @read -Mount $mount -ExpectedManifestHash ('0'*64)} "$game incorrect pin" '*hash mismatch*'
        Reject {Install-GameContentPackage @params -Mount $ssd} "$game missing Windows"
        Reject {Install-GameContentPackage @params -Mount ($env:SystemRoot.Substring(0,3))} "$game online Windows" '*offline Windows*'
        $out=Install-GameContentPackage @params -Mount $mount
        Expect ($out.Destination -ceq $expected -and (Get-FileHash "$src\$asset").Hash -ceq (Get-FileHash "$expected\$asset").Hash) "$game verified offline copy"
        Reject {Install-GameContentPackage @params -Mount $mount} "$game existing installation" '*No overwrite*'
        $path="$ssd\$game\Files\$asset"
        FakeFile $path 'changed'
        Reject {Test-GameContentPackage @params} "$game changed data" '*manifest mismatch*'
        $another="$test\Another"
        foreach ($hive in 'SYSTEM','SOFTWARE') {FakeFile "$another\Windows\System32\config\$hive"}
        Reject {Install-GameContentPackage @params -Mount $another} "$game corrupt package staging" '*manifest mismatch*'
        Expect (!(Test-Path -LiteralPath "$another\$($layout.Target)")) "$game corrupt copy never published"
        FakeFile "$ssd\$game\Files\$dataRoot\extra.json"
        Reject {Test-GameContentPackage @params} "$game extra file" '*Unexpected file*'
    }
} finally {
    $actual=Get-Item -LiteralPath $test -Force
    if ($actual.FullName -cne [IO.Path]::Combine($temp,$leaf) -or $actual.Name -cnotmatch '^game-fixture-[0-9a-f]{32}\z' -or
        ($actual.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected fixture location. Cleanup skipped.'}
    Remove-Item -LiteralPath $actual.FullName -Recurse -Force
}
