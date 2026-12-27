#Requires -Version 5.1
# Synthetic files only. No DISM operations or game processes.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Add-ImageGames18.ps1"
function Write-FixtureHeader([string]$Path) {
    # Non-runnable DOS / x64 PE header for the game layout check.
    $header=[byte[]]::new(128)
    $header[0]=0x4D; $header[1]=0x5A; $header[60]=64
    $header[64]=0x50; $header[65]=0x45; $header[68]=0x64; $header[69]=0x86
    $header[88]=0x0B; $header[89]=0x02
    [IO.File]::WriteAllBytes($Path,$header)
}
function Expect([bool]$Valid,[string]$Label) {
    if (!$Valid) {throw "Image game test failed for $Label"}
    "PASS $Label"
}
function Reject([scriptblock]$Action,[string]$Label,[string]$Pattern) {
    try {$null=& $Action} catch {
        if ($_.Exception.Message -notlike $Pattern) {throw}
        "PASS rejected $Label"
        return
    }
    throw "Accepted unexpected $Label"
}
function Write-Sample([string]$Path,[string]$Value='game') {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    [IO.File]::WriteAllText($Path,$Value)
}
function New-ImageFixture([string]$Root) {
    foreach ($file in 'SYSTEM','SOFTWARE') {Write-Sample "$Root\Windows\System32\config\$file"}
}
function New-AssetFixture([string]$Base) {
    $paths=[ordered]@{
        CS2=@(
            'game\csgo\panorama\fonts\stratum2.uifont'
            'game\thirdpartylegalnotices.txt'
            foreach ($map in 'de_eldorado','de_debris','de_poseidon') {
                $last=if ($map -eq 'de_debris') {5} else {4}
                foreach ($i in 0..$last) {"game\csgo_community_addons\$map\$($map)_$($i.ToString('000')).vpk"}
                "game\csgo_community_addons\$map\$($map)_dir.vpk"
            }
        )
        VALORANT=@(
            'Engine\Programs\CrashReportClient\Content\Paks\CrashReportClient.pak'
            'Engine\Binaries\ThirdParty\CEF3\Win64\icudtl.dat'
            'Engine\Binaries\ThirdParty\CEF3\Win64\Resources\icudtl.dat'
            'Engine\Binaries\ThirdParty\CEF3\Win64\v8_context_snapshot.bin'
            'Engine\Binaries\ThirdParty\CEF3\Win64\snapshot_blob.bin'
        )
        Fortnite=@(
            'FortniteGame\Content\Paks\global.umeta'
            'Engine\Programs\CrashReportClient\Content\Paks\CrashReportClient.pak'
            'Engine\Content\Renderer\TessellationTable.bin'
            'FortniteGame\Content\Legal\FortniteThirdPartySoftware.txt'
            'FortniteGame\Binaries\Win64\configrules.bin'
            'NOTICES.txt'
            foreach ($i in 0..44) {"FortniteGame\Content\Paks\pakchunk$($i)ondemand-epic-WindowsClient.uondemandtoc"}
        )
    }
    $digests=@{}
    foreach ($title in $paths.Keys) {
        $entries=@("StationDesk GameAssets 1 $title")
        foreach ($name in ($paths[$title] | Sort-Object)) {
            $filename="$Base\$title\Files\$name"
            Write-Sample $filename 'more'
            $entries+=((Get-GameHash18 $filename)+"  4  $name")
        }
        $manifest="$Base\$title\SHA256SUMS.txt"
        [IO.File]::WriteAllLines($manifest,$entries,[Text.UTF8Encoding]::new($false))
        $digests[$title]=Get-GameHash18 $manifest
    }
    return $digests
}
$leaf='img18-'+[guid]::NewGuid().ToString('N')
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$root=[IO.Path]::Combine($temp,$leaf)
$null=New-Item -Path $root -ItemType Directory
try {
    $ssd="$root\G"
    [void][IO.Directory]::CreateDirectory($ssd)
    $files=[ordered]@{
        CS2=@('game\bin\win64\cs2.exe','game\csgo\pak01_000.vpk','game\csgo\pak01_dir.vpk','game\csgo\gameinfo.gi')
        VALORANT=@('ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe','ShooterGame\Content\Paks\test.pak','VALORANT.exe')
        Fortnite=@('FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe','FortniteGame\Content\Paks\test.ucas','FortniteGame\Content\Paks\test.utoc')
    }
    $pins=[ordered]@{}
    foreach ($game in $files.Keys) {
        $layout=Get-GameLayout18 $game
        $dir="$root\S\$($layout.Source)"
        foreach ($name in $files[$game]) {Write-Sample "$dir\$name"}
        Write-FixtureHeader "$dir\$($layout.Binary)"
        Write-Sample "$dir\.egstore\Cache\foreign.exe"
        Write-Sample "$dir\game\csgo\cfg\autoexec.cfg"
        $record=New-GameContentPackage -Game $game -Source $dir -ContentRoot $ssd -VerifiedCleanSource
        Expect ($record.Files -eq $files[$game].Count) "$game runtime content without loose settings"
        $pins[$game]=$record.ManifestHash
    }
    $mount="$root\M"
    New-ImageFixture $mount
    $params=@{Mount=$mount;ContentRoot=$ssd;ManifestHashes=$pins}
    Reject {Add-ImageGames18 -Mount $mount -ContentRoot $ssd -ManifestHashes @{}} 'incomplete game set' '*exactly three*'
    $pins.Other='0'*64
    Reject {Add-ImageGames18 @params} 'extra game' '*exactly three*'
    $pins.Remove('Other')
    $last=$pins.Fortnite
    $pins.Fortnite='0'*64
    Reject {Add-ImageGames18 @params} 'wrong final game pin' '*manifest hash mismatch*'
    Expect ([IO.Directory]::GetFileSystemEntries($mount).Count -eq 1) 'pin failure writes nothing'
    $pins.Fortnite=$last
    $blocked="$root\B"
    New-ImageFixture $blocked
    $existing="$blocked\Users\User\Epic Games\Fortnite\old.txt"
    Write-Sample $existing 'original'
    Reject {Add-ImageGames18 -Mount $blocked -ContentRoot $ssd -ManifestHashes $pins} 'existing final game' '*No overwrite*'
    Expect (![IO.Directory]::Exists("$blocked\Riot Games") -and [IO.File]::ReadAllText($existing) -ceq 'original') 'no change on destination conflict'
    $damaged="$ssd\Fortnite\Files\$($files.Fortnite[1])"
    Write-Sample $damaged 'same'
    $bad="$root\D"
    New-ImageFixture $bad
    Reject {Add-ImageGames18 -Mount $bad -ContentRoot $ssd -ManifestHashes $pins} 'same-length corruption' '*Discard this disposable mount*'
    foreach ($game in $files.Keys) {
        Expect (![IO.Directory]::Exists("$bad\$((Get-GameLayout18 $game).Target)")) "$game unpublished after failed transaction"
    }
    Write-Sample $damaged
    $added=@(Add-ImageGames18 @params)
    Expect ($added.Count -eq 3 -and ($added.Game -join ',') -ceq 'CS2,VALORANT,Fortnite') 'exact three-game image'
    Reject {Add-ImageGames18 @params} 'overwrite' '*No overwrite*'
    Write-Sample $damaged 'external packages no longer needed for verification'
    $verified=@(Test-ImageGames18 @params)
    Expect ($verified.Count -eq 3 -and ($verified | Measure-Object Bytes -Sum).Sum -eq 412) 'verify ten game files from image and trusted manifests'
    Write-Sample "$mount\$((Get-GameLayout18 VALORANT).Target)\VALORANT.exe" 'fake'
    Reject {Test-ImageGames18 @params} 'image payload changed' '*manifest mismatch*'

    Write-Sample $damaged
    $assets="$root\A"
    $extraPins=New-AssetFixture $assets
    $all=@{ContentRoot=$ssd;ManifestHashes=$pins;AssetRoot=$assets;AssetHashes=$extraPins}
    $merged="$root\W"
    New-ImageFixture $merged
    Reject {Add-ImageGames18 @params -AssetRoot $assets} 'no asset pins' '*both AssetRoot*'
    Reject {Add-ImageGames18 @params -AssetHashes $extraPins} 'no asset root' '*both AssetRoot*'
    Reject {Add-ImageGames18 @params -AssetRoot $ssd -AssetHashes $extraPins} 'overlapping roots' '*Overlapping*'
    $pin=$extraPins.Fortnite
    $extraPins.Fortnite=$pins.Fortnite
    Reject {Add-ImageGames18 @all -Mount $merged} 'wrong supplementary pin' '*manifest hash mismatch*'
    Expect ([IO.Directory]::GetFileSystemEntries($merged).Count -eq 1) 'last asset pin verified before writing'
    $extraPins.Fortnite=$pin
    $inventory="$assets\Fortnite\SHA256SUMS.txt"
    $original=[IO.File]::ReadAllText($inventory)
    foreach ($invalid in '..\loginusers.vdf','profiles\untrusted.uondemandtoc','configrules.bin','PERSO~1.uondemandtoc','pakchunk1ondemand-epic-WindowsClient.uondemandtoc') {
        Write-Sample $inventory ($original.Replace('pakchunk0ondemand-epic-WindowsClient.uondemandtoc',$invalid))
        $extraPins.Fortnite=Get-GameHash18 $inventory
        Reject {Test-ImageGameSources18 @all} "repinned invalid asset $invalid" '*asset*'
    }
    Write-Sample $inventory $original
    $extraPins.Fortnite=$pin
    $sourceAsset="$assets\Fortnite\Files\NOTICES.txt"
    Write-Sample $sourceAsset 'fake'
    Reject {Test-ImageGameSources18 @all} 'same-length supplementary source corruption' '*manifest mismatch*'
    Write-Sample $sourceAsset 'more'
    $ready=@(Test-ImageGameSources18 @all)
    Expect (($ready | Measure-Object Files -Sum).Sum -eq 87 -and ($ready | Measure-Object Bytes -Sum).Sum -eq 720) 'preflight combined sizes without a mount'
    Expect ($ready[2].AssetHash -ceq $pin -and $ready[2].ManifestHash -ceq $last) 'two independent pins per game'
    $build='C:\Users\Administrator\SD24-325D\w\mounted'
    $sample=[pscustomobject]@{Source='C:\example\test.bin';Path='a'*167+'.bin'}
    $pathTest=[pscustomobject]@{Layout=(Get-GameLayout18 Fortnite);Rows=@($sample)}
    Assert-ImageGameLengths18 $build @($pathTest)
    $pathTest.Layout=Get-GameLayout18 CS2
    Reject {Assert-ImageGameLengths18 $build @($pathTest)} 'overlong final game path' '*path limit*'
    $sample.Path='a'*95+'.vpk'
    Assert-ImageGameLengths18 $build @($pathTest)
    $studio="$root\Kit"
    $defaultRoot="$studio\Studio\Defaults"
    Write-Sample "$defaultRoot\autoexec.cfg" 'exec event'
    Write-Sample "$defaultRoot\event.cfg" 'echo preset'
    $cfgPins=@{
        'autoexec.cfg'=(Get-GameHash18 "$defaultRoot\autoexec.cfg")
        'event.cfg'=(Get-GameHash18 "$defaultRoot\event.cfg")
    }
    # Isolate the Studio helper, whose own manifest checks are tested separately.
    function Get-StudioPresetHashes18([string]$StudioRoot,[string]$StudioManifestSha256) {
        if ($StudioRoot -cne $studio -or $StudioManifestSha256 -cne ('F'*64)) {throw 'Expected pinned Studio kit.'}
        return $cfgPins
    }
    $release=Get-ImageGameOptions18 ($all+@{StudioRoot=$studio;StudioManifestSha256='F'*64})
    Reject {Get-ImageGameOptions18 ($all+@{StudioRoot=$studio})} 'Studio without its pin' '*both StudioRoot*'
    Reject {Test-ImageGameSources18 @all -PresetRoot $defaultRoot} 'defaults without pins' '*two PresetHashes*'
    Write-Sample "$defaultRoot\autoexec.cfg" 'exec other'
    Reject {Test-ImageGameSources18 @release} 'changed preset source' '*hash mismatch*'
    Write-Sample "$defaultRoot\autoexec.cfg" 'exec event'
    $sourceWithCfg=@(Test-ImageGameSources18 @release)
    Expect (($sourceWithCfg | Measure-Object Files -Sum).Sum -eq 89 -and ($sourceWithCfg | Measure-Object Bytes -Sum).Sum -eq 741) 'combined preflight with two pinned defaults'
    $configured="$root\C"
    New-ImageFixture $configured
    $null=Add-ImageGames18 @release -Mount $configured
    $cfgPath="$configured\$((Get-GameLayout18 CS2).Target)\game\csgo\cfg"
    $proof=[Collections.Generic.List[string]]::new()
    $results=@(Test-ImageGames18 @release -Mount $configured -VerifiedFiles $proof)
    if ($proof.Count -ne ($results |Measure-Object Files -Sum).Sum -or
        @($proof|Where-Object {$_ -cmatch '^[0-9A-F]{64}  [0-9]+  Program Files \(x86\)\\Steam\\steamapps\\common\\Counter-Strike Global Offensive\\game\\csgo\\cfg\\(event|autoexec)\.cfg$'}).Count -ne 2){
        throw 'Verification records must cover every installed file and both defaults.'
    }
    $receiptRoot=Split-Path -Parent $configured
    $pin=Save-VerifiedGames18 $receiptRoot $proof
    if ($pin -cne (Save-VerifiedGames18 $receiptRoot $proof)){throw 'Game evidence changed.'}
    [IO.File]::AppendAllText("$receiptRoot\GameFiles.sha256",'tamper')
    Reject {Save-VerifiedGames18 $receiptRoot $proof} 'changed installed game evidence' '*changed game*'
    Reject {Test-ImageGames18 @release -Mount $configured -VerifiedFiles $proof} 'nonempty verification records' '*empty list*'
    'PASS full WinPE game manifest, repeat verification and tamper refusal'
    Expect ($results[0].Files -eq 27 -and [IO.Directory]::GetFiles($cfgPath).Length -eq 2) 'installed defaults verified in CS2 cfg'
    Reject {Test-ImageGames18 @all -Mount $configured} 'defaults without Studio on remount' '*Unexpected file*'
    Write-Sample "$cfgPath\event.cfg" 'echo change'
    Reject {Test-ImageGames18 @release -Mount $configured} 'same-length altered defaults on remount' '*manifest mismatch*'
    Write-Sample "$cfgPath\event.cfg" 'echo preset'
    Write-Sample "$cfgPath\foreign.dll"
    Reject {Test-ImageGames18 @release -Mount $configured} 'extra runtime file in defaults directory' '*Unexpected file*'
    Write-Sample "$defaultRoot\third.cfg"
    Reject {Test-ImageGameSources18 @release} 'extra default in Studio' '*two approved*'
    $staged=@(Add-ImageGames18 @all -Mount $merged)
    Expect (($staged.Files -join ',') -ceq '25,8,54') 'single merged target per game'
    $installed="$merged\Users\User\Epic Games\Fortnite"
    Expect ([IO.File]::ReadAllText("$installed\NOTICES.txt") -ceq 'more') 'Epic per-user install location'
    Write-Sample $damaged 'skip source content'
    Write-Sample $sourceAsset 'skip source assets'
    $reread=@(Test-ImageGames18 @all -Mount $merged)
    Expect (($reread | Measure-Object Bytes -Sum).Sum -eq 720) 'read-back from image plus six manifests only'
    Write-Sample "$installed\NOTICES.txt" 'fake'
    Reject {Test-ImageGames18 @all -Mount $merged} 'same-length installed asset corruption' '*manifest mismatch*'
    Write-Sample "$installed\NOTICES.txt" 'more'
    Write-Sample "$installed\FortniteGame\Content\Paks\untrusted.uondemandtoc"
    Reject {Test-ImageGames18 @all -Mount $merged} 'unlisted mounted asset' '*Unexpected file*'
} finally {
    $actual=Get-Item -LiteralPath $root -Force
    if ($actual.FullName -cne [IO.Path]::Combine($temp,$leaf) -or $actual.Name -cnotmatch '^img18-[0-9a-f]{32}\z' -or
        ($actual.Attributes -band [IO.FileAttributes]::ReparsePoint)) {throw 'Unexpected fixture location. Cleanup skipped.'}
    Remove-Item -LiteralPath $actual.FullName -Recurse -Force
}
