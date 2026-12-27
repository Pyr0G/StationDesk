#requires -Version 5.1
# No clean, delete or overwrite operation. Only one new blank virtual disk is eligible.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9A-Fa-f]{64}$')][string]$ExpectedSHA256,
    [switch]$Apply,
    [switch]$BootEx
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
function Require([bool]$Valid,[string]$Message){if(!$Valid){throw $Message}}
function Invoke-LabDiskPart([string[]]$Commands) {
    $file="X:\Windows\Temp\stage15-$([guid]::NewGuid().ToString('N')).txt"
    try {
        $Commands | Set-Content -LiteralPath $file -Encoding ASCII -ErrorAction Stop
        & diskpart.exe /s $file
        if($LASTEXITCODE){throw "DiskPart failed ($LASTEXITCODE). Stop before first boot."}
    } finally {if(Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file -Force}}
}
Require ($env:SystemDrive -eq 'X:' -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop' -and
    (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -and [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) 'Use x64 Windows PowerShell in WinPE.'
Require ((Get-CimInstance Win32_ComputerSystem).Model -like '*VirtualBox*') 'This rehearsal supports only a new VirtualBox guest.'
. "$PSScriptRoot\LabIdentity.ps1"
$sealed=Read-LabSource "$PSScriptRoot\Source.ids"
Require (!(Test-Path -LiteralPath 'X:\Windows\Temp\Stage15.applied')) 'Restart WinPE for a fresh rehearsal.'
& wpeutil.exe UpdateBootInfo
Require ((Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control' PEFirmwareType) -eq 2) 'UEFI boot required.'
Update-HostStorageCache
$disks=@(Get-Disk)
$disks|Format-Table Number,FriendlyName,PartitionStyle,Size,Guid -AutoSize
$blank=@($disks | Where-Object {$_.PartitionStyle -eq 'RAW' -and $_.Size -eq 128GB -and $_.FriendlyName -like '*VBOX*' -and !$_.IsOffline -and !$_.IsReadOnly})
$volumes=@(Get-Volume | Where-Object {$_.FileSystemLabel -eq 'STAGE15' -and $_.FileSystem -eq 'NTFS' -and $_.DriveLetter -match '^[A-Z]$'})
Require ($disks.Count -eq 2 -and $blank.Count -eq 1 -and $volumes.Count -eq 1) 'Expected one new 128 GiB RAW disk and one STAGE15 volume.'
$number=$blank[0].Number
$source=Get-Partition -DriveLetter $volumes[0].DriveLetter | Get-Disk
Require ($source.Number -ne $number -and $source.PartitionStyle -eq 'GPT' -and $source.Size -eq 48GB) 'Unexpected source configuration.'
foreach($letter in 'W','S','R'){Require (!(Test-Path -LiteralPath ($letter+':\'))) "Drive $letter is in use."}
$root="$($volumes[0].DriveLetter):\Capture"
$wim="$root\Windows14.wim"
foreach($path in $root,$wim,"$root\SHA256.txt"){
    $item=Get-Item -LiteralPath $path -Force
    Require (!($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected link on the capture volume.'
}
Require ((Get-Content -Raw -LiteralPath "$root\SHA256.txt").Trim() -eq "$ExpectedSHA256  Windows14.wim") 'Capture manifest differs from the trusted hash.'
"Verifying Windows14.wim before touching disk $number"
Require ((Get-FileHash -LiteralPath $wim -Algorithm SHA256).Hash -eq $ExpectedSHA256) 'WIM hash mismatch.'
& dism.exe /English /Get-ImageInfo "/ImageFile:$wim" /Index:1
if($LASTEXITCODE){throw 'DISM could not read image 1.'}
if(!$Apply){'Preview only. Use -Apply for the disposable blank disk.';return}
$target=Get-Disk -Number $number
Require ($target.Size -eq 128GB -and $target.PartitionStyle -eq 'RAW' -and $target.UniqueId -eq $blank[0].UniqueId -and
    ![string]::IsNullOrWhiteSpace($target.Path) -and $target.Path -eq $blank[0].Path -and $target.SerialNumber -eq $blank[0].SerialNumber -and
    $target.FriendlyName -like '*VBOX*' -and $target.Number -ne $source.Number -and !$target.IsBoot -and !$target.IsSystem) 'Target changed. No changes made.'
Invoke-LabDiskPart @(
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
$targetId=Get-LabTargetId $sealed (Get-Disk -Number $number) (Get-Partition -DriveLetter W)
$null=New-Item -ItemType Directory -Path 'W:\Stage15-Scratch'
& dism.exe /English /Apply-Image "/ImageFile:$wim" /Index:1 /ApplyDir:W:\ /Verify /CheckIntegrity /ScratchDir:W:\Stage15-Scratch /LogPath:X:\Windows\Temp\Stage15-Apply.log
if($LASTEXITCODE){throw "WIM apply failed ($LASTEXITCODE). Do not boot."}
if(!(Get-ChildItem -LiteralPath 'W:\Stage15-Scratch' -Force)){Remove-Item -LiteralPath 'W:\Stage15-Scratch'}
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
if($BootEx){$bootArgs+='/bootex'}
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
Invoke-LabDiskPart @("select disk $number",'select partition 4','set id=de94bba4-06d1-4d40-a16a-bfd50179d6ac override','gpt attributes=0x8000000000000001')
Update-HostStorageCache
Require (([string](Get-Partition -DiskNumber $number -PartitionNumber 4).GptType).Trim('{}') -eq 'de94bba4-06d1-4d40-a16a-bfd50179d6ac') 'Recovery type mismatch.'
& W:\Windows\System32\reagentc.exe /Info /Target W:\Windows
if($LASTEXITCODE){throw 'REAgentC status check failed.'}
Require ((Get-LabTargetId $sealed (Get-Disk -Number $number) (Get-Partition -DriveLetter W)) -eq $targetId) 'Target identity changed.'
"$targetId $ExpectedSHA256" | Set-Content -LiteralPath 'X:\Windows\Temp\Stage15.applied' -Encoding ASCII
'PASS Image applied, hashes matched, EFI files created and recovery path staged.'
'Remain in WinPE. Run Stage.cmd from this disc before booting.'
