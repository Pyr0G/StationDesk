# The private batch is data only. Only the verified Server payload supplies code.
function Get-NetworkWired4 {
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne 'Up' -or
            $nic.NetworkInterfaceType -notin 'Ethernet','GigabitEthernet','FastEthernetT','FastEthernetFx') {continue}
        foreach ($ip in $nic.GetIPProperties().UnicastAddresses) {
            $first=$ip.Address.GetAddressBytes()[0]
            if ($ip.Address.AddressFamily -eq 'InterNetwork' -and ![Net.IPAddress]::IsLoopback($ip.Address) -and
                $first -gt 0 -and $first -lt 224) {
                [pscustomobject]@{Name=$nic.Name;Address=$ip.Address.ToString()}
            }
        }
    }
}

function Assert-NetworkFolder4([string]$Path) {
    $Path=$Path.TrimEnd('\')
    if ($Path -cnotmatch '^[A-Za-z]:\\[^:/"<>|?*\x00-\x1f]+\z' -or $Path -match '[. ](\\|\z)' -or
        [IO.Path]::GetFullPath($Path) -ine $Path -or
        [IO.DriveInfo]::new($Path.Substring(0,3)).DriveType -notin 'Fixed','Removable') {
        throw 'Choose an absolute folder on a local disk without links or redirects.'
    }
    $folder=$Path.Substring(0,3)
    foreach ($segment in $Path.Substring(3).Split('\')) {
        $folder=[IO.Path]::Combine($folder,$segment)
        $item=[IO.DirectoryInfo]::new($folder)
        if (!$item.Exists -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Folder missing or linked. Choose a local folder.'
        }
    }
    $Path
}

function Assert-NetworkFile4([string]$Path,[long]$Maximum,[long]$Minimum=1) {
    $file=[IO.FileInfo]::new($Path)
    if (!$file.Exists -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $file.Length -lt $Minimum -or $file.Length -gt $Maximum) {
        throw "Missing, linked or unexpected file size for $($file.Name)."
    }
}

function Get-NetworkDigest4([string]$Path) {
    $stream=[IO.File]::OpenRead($Path)
    try {
        $sha=[Security.Cryptography.SHA256]::Create()
        try {[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')}
        finally {$sha.Dispose()}
    } finally {$stream.Dispose()}
}

function Get-NetworkPayloadNames4 {
    '10-Accounts.ps1','Deploy-Network.ps1','GameFiles.sha256','Load.cmd','Menu.ps1',
    'Reference.sha256','session.key','StationNet.exe','Target.ps1','Test-StationBoot.ps1'
}

function Get-NetworkReceiverHashes4([string]$Kit,[string]$Pin) {
    $kit=Assert-NetworkFolder4 $Kit
    $manifest="$kit\Kit.sha256"
    Assert-NetworkFile4 $manifest 2048
    if ($Pin -cnotmatch '^[A-F0-9]{64}\z' -or (Get-NetworkDigest4 $manifest) -cne $Pin) {
        throw 'Kit.pin does not match the receiver manifest. Use the original private batch.'
    }
    $expected=Get-NetworkPayloadNames4
    $files=@([IO.Directory]::EnumerateFileSystemEntries($kit) | Select-Object -First 12)
    if ($files.Count -ne 11) {throw 'Expected exactly eleven files in the StationNet receiver folder.'}
    $hashes=@{}
    foreach ($row in [IO.File]::ReadAllLines($manifest)) {
        if ($row -cnotmatch '^([A-F0-9]{64})  ([A-Za-z0-9.-]+)\z' -or
            $Matches[2] -cnotin $expected -or $hashes.ContainsKey($Matches[2])) {
            throw 'Invalid or duplicate file in receiver manifest.'
        }
        $name=$Matches[2]
        $hashes[$name]=$Matches[1]
        if ($name -ceq 'session.key') {Assert-NetworkFile4 "$kit\$name" 32 32}
        else {Assert-NetworkFile4 "$kit\$name" 1MB}
        if ((Get-NetworkDigest4 "$kit\$name") -cne $hashes[$name]) {throw "Receiver kit changed. Check $name."}
    }
    if ($hashes.Count -ne $expected.Count -or (Get-NetworkDigest4 $manifest) -cne $pin) {
        throw 'Incomplete or changed receiver manifest.'
    }
    return $hashes
}

function Read-NetworkMedia4([string]$Path,[string]$Digest) {
    # Never dot-source kit scripts. Read a single pinned, strictly typed comment
    # from the exact bytes that passed validation, even if the file is replaced.
    Assert-NetworkFile4 $Path 1MB
    $stream=[IO.File]::OpenRead($Path)
    try {
        if ($stream.Length -gt 1MB) {throw 'Oversized deployment helper.'}
        $bytes=[byte[]]::new($stream.Length)
        $n=0
        while ($n -lt $bytes.Length) {
            $count=$stream.Read($bytes,$n,$bytes.Length-$n)
            if (!$count) {throw 'Incomplete deployment helper.'}
            $n+=$count
        }
    } finally {$stream.Dispose()}
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$actual=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}
    finally {$sha.Dispose()}
    if ($Digest -cne $actual) {throw 'Kit media description changed.'}
    $rows=@([Text.Encoding]::ASCII.GetString($bytes).Split([char]10) |
        Where-Object { $_.StartsWith('# StationNet-Media-',[StringComparison]::Ordinal) })
    if ($rows.Count -ne 1 -or $rows[0] -cnotmatch '^# StationNet-Media-v1 ([1-9][0-9]{0,15}) ([0-9A-F]{64}) ([0-9A-F]{64})\r?\z' -or
        [long]$Matches[1] -gt ([long][int]::MaxValue * 2MB)) {
        throw 'Missing or invalid media identity. Rebuild the kit using approved Stage 18 media.'
    }
    [pscustomobject]@{Bytes=[long]$Matches[1];ImageHash=$Matches[2];BootHash=$Matches[3]}
}

function Get-NetworkKit4([string]$Batch) {
    $Batch=Assert-NetworkFolder4 $Batch
    $kit="$Batch\StationNet"
    Assert-NetworkFile4 "$Batch\Kit.pin" 64 64
    $pin=[IO.File]::ReadAllText("$Batch\Kit.pin")
    $hashes=Get-NetworkReceiverHashes4 $kit $pin
    if ('# StationNet receiver | multicast-2g-v4' -cnotin [IO.File]::ReadAllLines("$kit\Menu.ps1")) {
        throw 'This Server requires a v4 WinPE kit. On an event-enabled Server, use Create kit then Export to USB. Or use Choose Kit.pin for an existing v4 kit.'
    }
    $media=Read-NetworkMedia4 "$kit\Deploy-Network.ps1" $hashes['Deploy-Network.ps1']
    [pscustomobject]@{Batch=$Batch;Pin=$pin;KeyPath="$kit\session.key";KeyHash=$hashes['session.key'];Media=$media}
}

function Get-NetworkStoreRoot4 {
    [IO.Path]::Combine([Environment]::GetFolderPath('LocalApplicationData'),'StationDesk')
}

function Get-RegisteredNetworkKit4([string]$Root) {
    $record="$Root\ActiveKit.txt"
    if (![IO.File]::Exists($record)) {return}
    $null=Assert-NetworkFolder4 $Root
    Assert-NetworkFile4 $record 4096
    $lines=[IO.File]::ReadAllLines($record)
    if ($lines.Count -ne 2 -or $lines[0] -cnotmatch '^[A-F0-9]{64}\z') {
        throw 'Invalid active kit record. Choose the verified Kit.pin manually.'
    }
    $kit=Get-NetworkKit4 $lines[1]
    if ($kit.Pin -cne $lines[0]) {throw 'The registered kit changed. Check the WinPE key before selecting a kit.'}
    return $kit
}

function Get-ActiveNetworkKit4 {
    # Never scan old batches or put a private key inside the sealed application tree.
    if (!$ui.Server -or $ui.Demo) {return}
    $registered=Get-RegisteredNetworkKit4 (Get-NetworkStoreRoot4)
    if ($registered) {return $registered}
    if ($PSScriptRoot -notlike '*\NetworkServer\Server\Studio') {return}
    $current=[IO.DirectoryInfo]::new($PSScriptRoot).Parent.Parent.Parent
    $batch=[IO.Path]::Combine($current.FullName,'NetworkDeployment','Active')
    if ([IO.File]::Exists("$batch\Kit.pin")) {Get-NetworkKit4 $batch}
}

function Assert-StationSenderPort4([string]$LocalIP) {
    foreach ($listener in [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()) {
        if ($listener.Port -eq 47831 -and $listener.Address.ToString() -in $LocalIP,'0.0.0.0','::') {
            throw 'TCP port 47831 is in use. Check for an existing sender before starting another run.'
        }
    }
}

function New-StationSenderPlan4 {
    param([string]$Batch,[string]$Pin,[string]$LocalIP,[string]$Seats,[string]$Mode,[int]$Mbps,[string]$Event,
          [switch]$Uncapped)
    if ($Mode -cnotin 'Sample','Auto','TCP' -or
        ($Uncapped -and $Mbps -ne 0) -or
        (!$Uncapped -and ($Mbps -lt 20 -or $Mbps -gt 900))) {
        throw 'Choose 20 to 900 Mbps or explicitly select uncapped sending.'
    }
    $names=@($Seats.Split(',') | ForEach-Object {$_.Trim()})
    if ($names.Count -gt 15 -or @($names -cnotmatch '^PC-(0[1-9]|1[0-5])\z').Count -or
        @($names | Sort-Object -Unique).Count -ne $names.Count) {
        throw 'Use distinct seat names PC-01 through PC-15 separated by commas.'
    }
    $Seats=$names -join ','
    if ($Mode -eq 'Sample' -and ($names.Count -ne 1 -or !$Uncapped)) {
        throw 'Choose one seat for the uncapped 2 GiB multicast RAM test.'
    }
    if ($LocalIP -cnotin @(Get-NetworkWired4 | ForEach-Object {$_.Address})) {
        throw 'Select an active wired IPv4 address on this laptop.'
    }
    Assert-StationSenderPort4 $LocalIP
    $data=Get-NetworkKit4 $Batch
    if ($Pin -cne $data.Pin) {throw 'The approved kit digest changed. Check the batch and compare it with the boot key.'}
    if ($Mode -eq 'Sample') {
        $Event=''
        $arguments="sample $LocalIP $Seats uncapped-2g"
    } else {
        $limit=if ($Uncapped) {'uncapped'} else {$Mbps}
        $Event=Assert-NetworkFolder4 $Event
        Assert-NetworkFile4 "$Event\Windows18.wim" $data.Media.Bytes $data.Media.Bytes
        # The sender holds the image open and verifies its full pinned SHA-256 before listening.
        $arguments='serve "{0}\Windows18.wim" {1} {2} {3} {4}' -f $Event,$LocalIP,$Seats,$Mode.ToLowerInvariant(),$limit
    }
    $arguments+=' {0} {1} "{2}" {3}' -f $data.Media.Bytes,$data.Media.ImageHash,$data.KeyPath,$data.KeyHash
    [pscustomobject]@{Batch=$data.Batch;Pin=$data.Pin;ImageHash=$data.Media.ImageHash;Event=$Event;LocalIP=$LocalIP;Seats=$Seats;Mode=$Mode;Mbps=$Mbps;Uncapped=[bool]$Uncapped
                      Executable="$PSScriptRoot\StationNet.exe";Arguments=$arguments}
}

function New-StationSenderStartInfo4($Plan) {
    if (!$ui.Server -or $ui.Demo) {throw 'Start the sender from the live StationDesk Server.'}
    # Revalidate after the operator reviews the plan. Never launch an arbitrary path or argument string.
    $checked=New-StationSenderPlan4 -Batch $Plan.Batch -Pin $Plan.Pin -Event $Plan.Event -LocalIP $Plan.LocalIP -Seats $Plan.Seats -Mode $Plan.Mode -Mbps $Plan.Mbps -Uncapped:$Plan.Uncapped
    if ($checked.Executable -cne $Plan.Executable -or $checked.Arguments -cne $Plan.Arguments) {throw 'Review the sender settings again.'}
    $studio=Assert-NetworkFolder4 $PSScriptRoot
    $manifest=[IO.Path]::Combine([IO.Directory]::GetParent($studio).FullName,'SHA256SUMS.txt')
    Assert-NetworkFile4 $manifest 262144
    Assert-NetworkFile4 $checked.Executable 2MB
    if ($ui.Build -cne (Get-NetworkDigest4 $manifest) -or
        ((Get-NetworkDigest4 $checked.Executable)+'  Studio\StationNet.exe') -cnotin [IO.File]::ReadAllLines($manifest)) {
        throw 'Server package verification failed. Reopen the verified StationDesk Server release.'
    }
    $info=[Diagnostics.ProcessStartInfo]::new($checked.Executable,$checked.Arguments)
    $info.WorkingDirectory=$studio
    $info.UseShellExecute=$false
    $info.CreateNoWindow=$true
    $info.WindowStyle='Hidden'
    $info.RedirectStandardInput=$true
    $info.RedirectStandardOutput=$true
    $info.RedirectStandardError=$true
    return $info
}

function Start-StationSender4($Plan) {
    [Diagnostics.Process]::Start((New-StationSenderStartInfo4 $Plan))
}
