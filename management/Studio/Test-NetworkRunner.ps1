#Requires -Version 5.1
# Synthetic files and wired addresses only. Never starts a process or opens a socket.
$ErrorActionPreference='Stop'
$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$work=Join-Path $temp ('StationDesk.Sender.'+[guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $work) {throw 'Temporary folder collision.'}
$batch="$work\Test batch & spaces"
$kit="$batch\StationNet"
$studio="$work\NetworkServer\Server\Studio"
$source="$work\Event path"
function Expect-SenderRefusal4([scriptblock]$Test,[string]$Label) {
    try {$null=& $Test} catch {return}
    throw "Accepted $Label"
}
function Write-TestKit4([string[]]$Rows) {
    [IO.File]::WriteAllLines("$kit\Kit.sha256",$Rows,[Text.Encoding]::ASCII)
    [IO.File]::WriteAllText("$batch\Kit.pin",(Get-NetworkDigest4 "$kit\Kit.sha256"))
}
try {
    foreach ($path in $kit,$studio,$source) {$null=[IO.Directory]::CreateDirectory($path)}
    [IO.File]::Copy("$PSScriptRoot\NetworkRunner.ps1","$studio\NetworkRunner.ps1")
    . "$studio\NetworkRunner.ps1"
    function Get-NetworkStoreRoot4 {"$work\UserData"}
    function Get-NetworkWired4 {[pscustomobject]@{Name='Test';Address='192.0.2.10'}}
    function Assert-StationSenderPort4([string]$LocalIP) {if ($busy) {throw 'Port busy.'}}
    $busy=$false
    $ui=@{Server=$true;Demo=$false}
    [IO.File]::WriteAllText("$studio\StationNet.exe",'Test data only')
    [IO.File]::WriteAllText("$work\NetworkServer\Server\SHA256SUMS.txt",((Get-NetworkDigest4 "$studio\StationNet.exe")+'  Studio\StationNet.exe'))
    $ui.Build=Get-NetworkDigest4 "$work\NetworkServer\Server\SHA256SUMS.txt"
    $files='10-Accounts.ps1','Deploy-Network.ps1','GameFiles.sha256','Load.cmd','Menu.ps1',
           'Reference.sha256','session.key','StationNet.exe','Target.ps1','Test-StationBoot.ps1'
    $rows=foreach ($name in $files) {
        $body=if ($name -ceq 'Deploy-Network.ps1') {
            '# StationNet-Media-v1 65536 '+('A'*64)+' '+('B'*64)
        } elseif ($name -eq 'Menu.ps1') {'# StationNet receiver | multicast-2g-v4'} else {'Z'*32}
        [IO.File]::WriteAllText("$kit\$name",$body)
        (Get-NetworkDigest4 "$kit\$name")+'  '+$name
    }
    Write-TestKit4 $rows
    $path="$kit\Deploy-Network.ps1"
    $binding=[IO.File]::ReadAllText($path)
    foreach ($bad in 'legacy kit',($binding+[Environment]::NewLine+$binding),$binding.Replace('65536','-1'),
        $binding.Replace('65536','4503599625273345'),$binding.Replace('65536','065536'),($binding+' trailing')) {
        [IO.File]::WriteAllText($path,$bad)
        Expect-SenderRefusal4 {Read-NetworkMedia4 $path (Get-NetworkDigest4 $path)} 'invalid media metadata'
    }
    [IO.File]::WriteAllText($path,$binding)
    Expect-SenderRefusal4 {Read-NetworkMedia4 $path ('0'*64)} 'changed deployment helper'
    $data=Get-NetworkKit4 $batch
    if ($data.Media.Bytes -ne 65536 -or $data.Media.ImageHash -cne ('A'*64) -or $data.Media.BootHash -cne ('B'*64)) {
        throw 'Media binding mismatch.'
    }
    if (Get-ActiveNetworkKit4) {throw 'Automatically loaded an unrelated batch.'}
    if (Get-RegisteredNetworkKit4 $work) {throw 'Automatically loaded an unregistered batch.'}
    [IO.File]::WriteAllLines("$work\ActiveKit.txt",[string[]]@($data.Pin,$batch))
    if ((Get-RegisteredNetworkKit4 $work).Pin -cne $data.Pin) {throw 'Missed registered kit.'}
    [IO.File]::WriteAllLines("$work\ActiveKit.txt",[string[]]@(('0'*64),$batch))
    Expect-SenderRefusal4 {Get-RegisteredNetworkKit4 $work} 'changed registered kit'
    [IO.File]::WriteAllLines("$work\ActiveKit.txt",[string[]]@($data.Pin,'\\server\share'))
    Expect-SenderRefusal4 {Get-RegisteredNetworkKit4 $work} 'remote registered kit'
    $active="$work\NetworkDeployment\Active"
    $null=[IO.Directory]::CreateDirectory($active)
    Copy-Item -LiteralPath "$batch\Kit.pin",$kit -Destination $active -Recurse
    if ((Get-ActiveNetworkKit4).Pin -cne $data.Pin) {throw 'Missed valid portable active kit.'}
    [IO.File]::WriteAllText("$active\StationNet\session.key",('X'*32))
    Expect-SenderRefusal4 {Get-ActiveNetworkKit4} 'tampered active kit'
    $ui.Demo=$true
    if (Get-ActiveNetworkKit4) {throw 'Accessed a private kit in preview.'}
    $ui.Demo=$false
    $params=@{Batch=$batch;Pin=$data.Pin;LocalIP='192.0.2.10';Seats='PC-01';Mode='Sample';Mbps=0;Uncapped=$true;Event='missing'}
    $plan=New-StationSenderPlan4 @params
    $info=New-StationSenderStartInfo4 $plan
    if ($plan.Event -or $info.FileName -cne "$studio\StationNet.exe" -or $info.WorkingDirectory -cne $studio -or
        $info.Arguments -cne ('sample 192.0.2.10 PC-01 uncapped-2g 65536 {2} "{0}\session.key" {1}' -f $kit,$data.KeyHash,('A'*64)) -or
        $info.UseShellExecute -or !$info.CreateNoWindow -or !$info.RedirectStandardInput -or
        !$info.RedirectStandardOutput -or !$info.RedirectStandardError) {throw 'Wrong sample invocation.'}
    foreach ($pair in @(@('Mode','Unknown'),@('LocalIP','192.0.2.11'),@('Seats','pc-01'),@('Seats','PC-01,PC-02'),
        @('Seats','PC-16'),@('Seats','PC-01 --other'),@('Seats',''),@('Uncapped',$false),@('Mbps',600),@('Mbps',19),@('Mbps',225),@('Mbps',901),
        @('Pin',('0'*64)),@('Batch',"$batch\..\Test batch & spaces"),@('Batch','\\server\share'),
        @('Batch','C:\path:stream'),@('Batch','C:\quote" added'))) {
        $invalid=$params.Clone()
        $invalid[$pair[0]]=$pair[1]
        Expect-SenderRefusal4 {New-StationSenderPlan4 @invalid} $pair[0]
    }
    $capped=$params.Clone()
    $capped.Uncapped=$false
    $capped.Mbps=600
    Expect-SenderRefusal4 {New-StationSenderPlan4 @capped} 'capped RAM test'
    foreach ($invalidLimit in 'tcp-2g','uncapped','600') {
        $trial=New-StationSenderPlan4 @params
        $trial.Arguments=$trial.Arguments.Replace('uncapped-2g',$invalidLimit)
        Expect-SenderRefusal4 {New-StationSenderStartInfo4 $trial} 'modified diagnostic mode'
    }
    $ui.Demo=$true
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'preview sender'
    $ui.Demo=$false
    $ui.Server=$false
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'client sender'
    $ui.Server=$true
    $busy=$true
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'new port conflict'
    $busy=$false
    $startupBuild=$ui.Build
    $ui.Build='0'*64
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'changed Server manifest'
    $ui.Build=$startupBuild
    $plan.Executable="$kit\StationNet.exe"
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'external executable'
    $plan=New-StationSenderPlan4 @params
    $plan.Arguments+=' extra'
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'altered arguments'
    [IO.File]::WriteAllText("$studio\StationNet.exe",'Changed')
    Expect-SenderRefusal4 {New-StationSenderStartInfo4 (New-StationSenderPlan4 @params)} 'changed sender'
    [IO.File]::WriteAllText("$studio\StationNet.exe",'Test data only')
    $params.Remove('Uncapped')
    $params.Mbps=250
    $params.Mode='Auto'
    $params.Event=$source
    [IO.File]::WriteAllText("$source\Windows18.wim",'Too small')
    Expect-SenderRefusal4 {New-StationSenderPlan4 @params} 'wrong image length'
    # Stub only the image length check. Never allocate or open a real image.
    $checkFile=(Get-Command Assert-NetworkFile4).ScriptBlock
    function Assert-NetworkFile4([string]$Path,[long]$Maximum,[long]$Minimum=1) {
        if ($Path -ceq "$source\Windows18.wim" -and $Maximum -eq 65536L -and $Minimum -eq $Maximum) {return}
        & $checkFile $Path $Maximum $Minimum
    }
    $params.Seats='PC-01,PC-01'
    Expect-SenderRefusal4 {New-StationSenderPlan4 @params} 'duplicate deployment seats'
    $params.Seats='PC-01, PC-15'
    $params.Mbps=250
    foreach ($mode in 'Auto','TCP') {
        $params.Mode=$mode
        $info=New-StationSenderStartInfo4 (New-StationSenderPlan4 @params)
        if ($info.Arguments -cne ('serve "{0}\Windows18.wim" 192.0.2.10 PC-01,PC-15 {1} 250 65536 {4} "{2}\session.key" {3}' -f
            $source,$mode.ToLowerInvariant(),$kit,$data.KeyHash,('A'*64))) {throw 'Incorrect deployment parameters.'}
        Expect-SenderRefusal4 {New-StationSenderPlan4 @params -Uncapped} 'ambiguous cap'
        $noLimit=$params.Clone()
        $noLimit.Mbps=0
        Expect-SenderRefusal4 {New-StationSenderPlan4 @noLimit} 'implicit zero cap'
        $plan=New-StationSenderPlan4 @noLimit -Uncapped
        $info=New-StationSenderStartInfo4 $plan
        if ($info.Arguments -cne ('serve "{0}\Windows18.wim" 192.0.2.10 PC-01,PC-15 {1} uncapped 65536 {4} "{2}\session.key" {3}' -f
            $source,$mode.ToLowerInvariant(),$kit,$data.KeyHash,('A'*64))) {throw 'Incorrect uncapped parameters.'}
        $plan.Uncapped=$false
        Expect-SenderRefusal4 {New-StationSenderStartInfo4 $plan} 'changed rate after review'
    }
    [IO.File]::WriteAllText("$batch\Kit.pin",('0'*64))
    Expect-SenderRefusal4 {Get-NetworkKit4 $batch} 'mismatched Kit.pin'
    Write-TestKit4 ($rows[0..8]+$rows[0])
    Expect-SenderRefusal4 {Get-NetworkKit4 $batch} 'duplicate entry'
    Write-TestKit4 ($rows[0..8]+(('0'*64)+'  ..\escape'))
    Expect-SenderRefusal4 {Get-NetworkKit4 $batch} 'manifest traversal'
    Write-TestKit4 $rows
    [IO.File]::WriteAllText("$kit\session.key",('X'*32))
    Expect-SenderRefusal4 {Get-NetworkKit4 $batch} 'changed session key'
    [IO.File]::WriteAllText("$kit\session.key",('X'*33))
    $rows[6]=(Get-NetworkDigest4 "$kit\session.key")+'  session.key'
    Write-TestKit4 $rows
    Expect-SenderRefusal4 {Get-NetworkKit4 $batch} 'wrong session key length'
    [IO.File]::WriteAllText("$kit\Menu.ps1",'# StationNet receiver | multicast-2g-v3')
    $rows[4]=(Get-NetworkDigest4 "$kit\Menu.ps1")+'  Menu.ps1'
    [IO.File]::WriteAllText("$kit\session.key",('Z'*32))
    $rows[6]=(Get-NetworkDigest4 "$kit\session.key")+'  session.key'
    Write-TestKit4 $rows
    Expect-SenderRefusal4 {Get-NetworkKit4 $batch} 'incompatible menu in valid older kit'
    $store=Get-NetworkStoreRoot4
    $null=[IO.Directory]::CreateDirectory($store)
    $prior=[IO.File]::ReadAllText("$batch\Kit.pin")
    [IO.File]::WriteAllLines("$store\ActiveKit.txt",[string[]]@($prior,$batch))
    $rejected=$false
    try {$null=Get-ActiveNetworkKit4} catch {
        if ($_.Exception.Message -notlike '*v4*Create kit*Export to USB*Choose Kit.pin*') {throw}
        $rejected=$true
    }
    if (!$rejected) {throw 'Accepted a registered v3 receiver.'}
    'PASS Server-only sender entrypoint, pinned kit, wired and seat selection, RAM isolation, WIM size, Auto and TCP plans.'
} finally {
    $target=(Resolve-Path -LiteralPath $work).Path
    if ($target -ine $work -or [IO.Path]::GetDirectoryName($target) -ine $temp -or
        [IO.Path]::GetFileName($target) -cnotmatch '^StationDesk\.Sender\.[0-9a-f]{32}\z' -or
        ((Get-Item -LiteralPath $target -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        @(Get-ChildItem -LiteralPath $target -Recurse -Force -Attributes ReparsePoint).Count) {throw 'Unexpected sender test folder.'}
    Remove-Item -LiteralPath $target -Recurse -Force
}
