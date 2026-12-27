#requires -Version 5.1
# Run from the Event16 folder of trusted Ventoy media. The default action is inspection.
[CmdletBinding()]
param([ValidateSet('Inspect','Deploy','Accounts')][string]$Mode='Inspect')
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$ExpectedSHA256='C6F41BFDA6DF5F0985D55CB29E8F9E062ED1634CEE9F6C9305D8383BFE6AFE3A'
$marker='X:\Windows\Temp\Event16.applied'
function Require([bool]$Valid,[string]$Message){if(!$Valid){throw $Message}}
function Get-MediaDisk {
    $letter=$PSScriptRoot[0]
    $partition=Get-Partition -DriveLetter $letter
    $mediaDisk=$partition | Get-Disk
    $vol=Get-Volume -DriveLetter $letter
    Require ($partition.PartitionNumber -eq 1 -and $mediaDisk.BusType -eq 'USB' -and !$mediaDisk.IsOffline -and
        $mediaDisk.HealthStatus -eq 'Healthy' -and $vol.FileSystemLabel -eq 'Ventoy' -and
        $vol.FileSystem -eq 'exFAT' -and $vol.HealthStatus -eq 'Healthy') 'Expected a healthy Ventoy exFAT USB source.'
    return $mediaDisk
}
function Test-Payload([bool]$IncludeImage) {
    $names=@('Inspect.cmd','Deploy.cmd','Accounts.cmd','Deploy-Station.ps1','Target.ps1','Test-StationBoot.ps1',
             '10-Accounts.ps1','Reference.sha256','Windows14.wim','START.txt','.ventoyignore')
    $rows=@(Get-Content -LiteralPath "$PSScriptRoot\SHA256SUMS.txt")
    Require ($rows.Count -eq $names.Count) 'Incomplete package manifest.'
    $seen=@{}
    foreach($row in $rows){
        Require ($row -cmatch '^([0-9A-F]{64})  ([A-Za-z0-9.-]+)$') 'Invalid manifest syntax.'
        $name=$Matches[2];$hash=$Matches[1]
        Require ($name -cin $names -and !$seen.ContainsKey($name)) 'Unexpected or duplicate entry.'
        $seen[$name]=$true
        $file=Get-Item -LiteralPath "$PSScriptRoot\$name" -Force
        Require (!$file.PSIsContainer -and !($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected link.'
        if($name -eq 'Windows14.wim'){
            Require ($file.Length -eq 16228333130 -and $hash -eq $ExpectedSHA256) 'Incorrect WIM release.'
            if(!$IncludeImage){continue}
            'Reading and checking the entire Windows image. This can take several minutes.'
        }
        Require ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -eq $hash) "Checksum failed for $name."
    }
}
function Invoke-StationDiskPart([string[]]$Commands) {
    $file="X:\Windows\Temp\Event16-$([guid]::NewGuid().ToString('N')).txt"
    try {
        $Commands | Set-Content -LiteralPath $file -Encoding ASCII -ErrorAction Stop
        & diskpart.exe /s $file
        if($LASTEXITCODE){throw "DiskPart failed ($LASTEXITCODE). Stop before first boot."}
    } finally {if(Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file -Force}}
}
Require ($env:SystemDrive -eq 'X:' -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop' -and
    (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -and [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) 'Use x64 Windows PowerShell in WinPE.'
Require ($PSScriptRoot -match '^[A-Z]:\\Event16$') 'Run from the root Event16 folder on the SSD.'
& wpeutil.exe UpdateBootInfo
Require ($LASTEXITCODE -eq 0 -and (Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control' PEFirmwareType) -eq 2) 'UEFI boot required.'
Update-HostStorageCache
$source=Get-MediaDisk
$disks=@(Get-Disk)
"Media is $PSScriptRoot on USB disk $($source.Number)."
$disks|Format-List Number,FriendlyName,SerialNumber,BusType,PartitionStyle,Size,HealthStatus,IsBoot,IsSystem
Test-Payload $false
. "$PSScriptRoot\Target.ps1"
$wim="$PSScriptRoot\Windows14.wim"
if($Mode -eq 'Accounts'){
    Require (Test-Path -LiteralPath $marker -PathType Leaf) 'No successful deployment in this WinPE session.'
    $record=Get-Content -LiteralPath $marker -Raw | ConvertFrom-Json
    $win=Get-Partition -DriveLetter W
    $target=$win|Get-Disk
    Require ($disks.Count -eq 2 -and $source.Number -ne $target.Number -and $target.BusType -in 'NVMe','SATA' -and
        $target.PartitionStyle -eq 'GPT' -and $win.PartitionNumber -eq 3 -and $record.Image -eq $ExpectedSHA256 -and
        $record.Media -eq $source.UniqueId -and $record.Disk -eq $target.UniqueId -and $record.Serial -ceq $target.SerialNumber -and
        $record.Partition -eq ([guid]$win.Guid).ToString() -and $record.Guid -eq $target.Guid) 'The applied disk, partition or source changed.'
    & "$PSScriptRoot\10-Accounts.ps1" -WindowsDrive W:
    Remove-Item -LiteralPath $marker -Force
    'After Staged and verified, run wpeutil shutdown. Detach the SSD before starting Windows.'
    return
}
Require (!(Test-Path -LiteralPath $marker)) 'A deployment is already pending. Do not initialize another disk.'
$target=Get-StationTarget -Disks $disks -Source $source.Number
$number=$target.Number
foreach($letter in 'W','S','R'){Require (!(Test-Path -LiteralPath ($letter+':\'))) "Drive $letter is in use."}
if($Mode -eq 'Inspect'){
    "Eligible RAW disk $number. Compare its model, size and full serial with the physical inventory."
    'Read-only inspection passed. Deploy checks the complete WIM before writing.'
    return
}
Test-Payload $true
& dism.exe /English /Get-ImageInfo "/ImageFile:$wim" /Index:1
if($LASTEXITCODE){throw 'DISM could not read image 1.'}
$target | Format-List Number,FriendlyName,SerialNumber,Size,BusType,PartitionStyle
'This will initialize and format only this RAW disk. RAW does not prove that data is disposable.'
'Stop if this machine is not approved for a fresh installation. Do not connect or disconnect drives.'
$serial=Read-Host 'Type the full target serial from your inventory, including punctuation'
$consent=Read-Host "Type DEPLOY $number to authorize this disk"
Assert-StationConsent $target $serial $consent
Update-HostStorageCache
$currentSource=Get-MediaDisk
Assert-StationIdentity $source $currentSource
$current=Get-StationTarget -Disks @(Get-Disk) -Source $currentSource.Number
Assert-StationIdentity $target $current
foreach($letter in 'W','S','R'){Require (!(Test-Path -LiteralPath ($letter+':\'))) "Drive $letter is in use."}
Invoke-StationDiskPart @(
    "select disk $number",'convert gpt',
    'create partition efi size=512','format quick fs=fat32 label=SYSTEM','assign letter=S',
    'create partition msr size=16',
    'create partition primary','shrink minimum=2048 desired=2048','format quick fs=ntfs label=Windows','assign letter=W',
    'create partition primary','format quick fs=ntfs label=Recovery','assign letter=R'
)
Update-HostStorageCache
# WinPE can omit a temporary EFI drive letter from both Storage cmdlets.
# Match its mounted volume GUID against this disk's EFI partition before writing to S:.
$parts=@(Get-Partition -DiskNumber $number | Sort-Object PartitionNumber)
Require ($parts.Count -eq 4 -and $parts[0].PartitionNumber -eq 1 -and $parts[0].Size -eq 512MB -and
    ([string]$parts[0].GptType).Trim('{}') -eq 'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' -and
    $parts[1].Size -eq 16MB -and ([string]$parts[1].GptType).Trim('{}') -eq 'e3c9e316-0b5c-4db8-817d-f92df00215ae') 'Invalid EFI or MSR partition.'
$efiPath=(& mountvol.exe S:\ /L | Out-String).Trim()
Require ($LASTEXITCODE -eq 0 -and $efiPath -match '^\\\\\?\\Volume\{[0-9A-Fa-f-]{36}\}\\$' -and
    $parts[0].AccessPaths -contains $efiPath -and (Test-Path -LiteralPath 'S:\')) 'EFI mount point mismatch.'
$efi=@(Get-Volume | Where-Object Path -eq $efiPath)
Require ($efi.Count -eq 1 -and $efi[0].FileSystem -eq 'FAT32' -and $efi[0].FileSystemLabel -eq 'SYSTEM') 'Invalid EFI volume.'
foreach($letter in 'W','R'){Require ((Get-Partition -DriveLetter $letter).DiskNumber -eq $number) 'Unexpected partition layout.'}
Require ((Get-Volume -DriveLetter R).FileSystem -eq 'NTFS' -and (Get-Volume -DriveLetter W).FileSystem -eq 'NTFS' -and
    (Get-Partition -DriveLetter R).PartitionNumber -eq 4 -and (Get-Partition -DriveLetter W).PartitionNumber -eq 3) 'Incorrect filesystem or partition layout.'
$null=New-Item -ItemType Directory -Path 'W:\Stage16-Scratch'
& dism.exe /English /Apply-Image "/ImageFile:$wim" /Index:1 /ApplyDir:W:\ /Verify /CheckIntegrity /ScratchDir:W:\Stage16-Scratch /LogPath:X:\Windows\Temp\Stage16-Apply.log
if($LASTEXITCODE){throw "WIM apply failed ($LASTEXITCODE). Do not boot."}
Assert-StationIdentity $source (Get-MediaDisk)
Assert-StationIdentity $target (Get-Partition -DriveLetter W | Get-Disk)
Require ((& mountvol.exe S:\ /L | Out-String).Trim() -eq $efiPath) 'EFI mount changed during application.'
Require ((Get-Partition -DriveLetter R).Guid -eq $parts[3].Guid) 'Recovery mount changed during application.'
Test-Payload $false
if(!(Get-ChildItem -LiteralPath 'W:\Stage16-Scratch' -Force)){Remove-Item -LiteralPath 'W:\Stage16-Scratch'}
$state=@(Get-Content 'W:\Windows\Setup\State\State.ini' | Where-Object {$_ -match '^\s*ImageState\s*='})
Require ($state.Count -eq 1 -and $state[0].Trim() -eq 'ImageState=IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE') 'Applied image is not sealed.'
foreach($name in 'Users\User\NTUSER.DAT','Users\Administrator\NTUSER.DAT','Windows\System32\Recovery\Winre.wim','Windows\System32\winload.efi'){
    Require (Test-Path -LiteralPath "W:\$name" -PathType Leaf) "Missing $name"
}
$manifest=Get-Content -LiteralPath "$PSScriptRoot\Reference.sha256"
Require ($manifest.Count -eq 8) 'Invalid reference manifest.'
foreach($row in $manifest){
    Require ($row -match '^([\w-]+\.(?:ps1|cmd))\s+([0-9a-f]{64})$') 'Unexpected manifest row.'
    $name=$Matches[1];$hash=$Matches[2]
    Require ((Get-FileHash -LiteralPath "W:\Program Files\Station Maintenance\$name").Hash -eq $hash) "Mismatch in $name"
}
$bootArgs=@('W:\Windows','/s','S:','/f','UEFI','/c')
& W:\Windows\System32\bcdboot.exe @bootArgs
if($LASTEXITCODE){throw 'BCDBoot failed. Stop.'}
foreach($name in 'S:\EFI\Microsoft\Boot\BCD','S:\EFI\Microsoft\Boot\bootmgfw.efi','S:\EFI\Boot\bootx64.efi'){
    Require (Test-Path -LiteralPath $name -PathType Leaf) "Missing $name"
}
& bcdedit.exe /store 'S:\EFI\Microsoft\Boot\BCD' /enum '{default}'
if($LASTEXITCODE){throw 'New BCD is unreadable.'}
$re='R:\Recovery\WindowsRE'
$null=New-Item -ItemType Directory -Path $re -Force
[IO.File]::Copy('W:\Windows\System32\Recovery\Winre.wim',"$re\Winre.wim",$false)
Require ((Get-FileHash -LiteralPath 'W:\Windows\System32\Recovery\Winre.wim').Hash -eq (Get-FileHash -LiteralPath "$re\Winre.wim").Hash) 'Recovery copy mismatch.'
& W:\Windows\System32\reagentc.exe /SetReImage /Path $re /Target W:\Windows
if($LASTEXITCODE){throw 'REAgentC registration failed.'}
Assert-StationIdentity $target (Get-Partition -DriveLetter R | Get-Disk)
Require ((Get-Partition -DriveLetter R).PartitionNumber -eq 4) 'Recovery partition changed.'
Invoke-StationDiskPart @("select disk $number",'select partition 4','set id=de94bba4-06d1-4d40-a16a-bfd50179d6ac override','gpt attributes=0x8000000000000001')
Update-HostStorageCache
Require (([string](Get-Partition -DiskNumber $number -PartitionNumber 4).GptType).Trim('{}') -eq 'de94bba4-06d1-4d40-a16a-bfd50179d6ac') 'Recovery type mismatch.'
& W:\Windows\System32\reagentc.exe /Info /Target W:\Windows
if($LASTEXITCODE){throw 'REAgentC status check failed.'}
$id=[guid](Get-Partition -DriveLetter W).Guid
Require ($id -ne [guid]::Empty) 'Invalid Windows partition identifier.'
$station='W:\Program Files\Station Maintenance'
foreach($dir in 'W:\Program Files',$station){
    Require (!((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected station path.'
}
[IO.File]::Copy("$PSScriptRoot\Test-StationBoot.ps1","$station\Test-StationBoot.ps1",$false)
Require ((Get-FileHash -LiteralPath "$PSScriptRoot\Test-StationBoot.ps1").Hash -eq
    (Get-FileHash -LiteralPath "$station\Test-StationBoot.ps1").Hash) 'Post-boot checker mismatch.'
$applied=Get-Partition -DriveLetter W | Get-Disk
Assert-StationIdentity $target $applied
Require ($applied.PartitionStyle -eq 'GPT' -and [guid]$applied.Guid -ne [guid]::Empty) 'Invalid applied GPT identity.'
@{Partition=$id.ToString();Disk=$applied.UniqueId;Serial=$applied.SerialNumber;Guid=$applied.Guid;
  Media=$source.UniqueId;Image=$ExpectedSHA256} | ConvertTo-Json -Compress | Out-File -LiteralPath $marker -Encoding ascii -NoClobber
'PASS Deployment verified. Keep WinPE running and run Accounts.cmd on this SSD now.'
