#requires -Version 5.1
# Run in the disposable capture VM only. The 48 GiB destination must be new and RAW.
[CmdletBinding()]
param([switch]$Capture,[switch]$Shutdown)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
function Assert-Condition($Valid,[string]$Message){if(!$Valid){throw $Message}}
function Invoke-ImageTool([string[]]$Arguments){
    & "$env:SystemRoot\System32\dism.exe" /English /ScratchDir:V:\Scratch /LogPath:V:\Capture\Capture.log @Arguments
    if($LASTEXITCODE -ne 0){throw "DISM failed with $LASTEXITCODE. Inspect Capture.log."}
}
Assert-Condition ($env:SystemDrive -eq 'X:' -and [Environment]::Is64BitProcess -and $PSVersionTable.PSEdition -eq 'Desktop' -and
    (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -and [Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) 'Use x64 Windows PowerShell in WinPE.'
Assert-Condition ((Get-CimInstance Win32_ComputerSystem).Model -like '*VirtualBox*') 'Capture is restricted to VirtualBox.'
. "$PSScriptRoot\LabIdentity.ps1"
$expectedSource=Read-LabSource "$PSScriptRoot\Source.ids"
Update-HostStorageCache
$disks=@(Get-Disk)
$disks|Format-Table Number,FriendlyName,PartitionStyle,Size,Guid -AutoSize
$source=@($disks | Where-Object {$_.PartitionStyle -eq 'GPT' -and $_.Size -eq 128GB -and $_.FriendlyName -like '*VBOX*'})
$store=@($disks | Where-Object {$_.PartitionStyle -eq 'RAW' -and $_.Size -eq 48GB -and $_.FriendlyName -like '*VBOX*' -and !$_.IsOffline -and !$_.IsReadOnly})
Assert-Condition ($disks.Count -eq 2 -and $source.Count -eq 1 -and $store.Count -eq 1) 'Expected the Stage 14 clone and one blank 48 GiB VirtualBox disk.'
$part=Get-Partition -DiskNumber $source[0].Number -PartitionNumber 3
Assert-LabSource $expectedSource $source[0] $part
Assert-Condition ($part.DriveLetter -match '^[A-UW-Y]$' -and
    ($part | Get-Volume).FileSystem -eq 'NTFS' -and !(Test-Path -LiteralPath 'V:\')) 'Unexpected source partition or occupied V drive.'
$windows="$($part.DriveLetter):"
foreach($file in 'Windows\System32\Sysprep\Sysprep_succeeded.tag','Windows\System32\Recovery\Winre.wim',
    'Users\User\NTUSER.DAT','Users\Administrator\NTUSER.DAT','Program Files\Station Maintenance\UserPolicy-Before.json'){
    Assert-Condition (Test-Path -LiteralPath "$windows\$file" -PathType Leaf) "Missing $file"
}
$state=@(Get-Content -LiteralPath "$windows\Windows\Setup\State\State.ini" | Where-Object {$_ -match '^\s*ImageState\s*='})
Assert-Condition ($state.Count -eq 1 -and $state[0].Trim() -eq 'ImageState=IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE') 'Source is not sealed.'
foreach($dir in "$windows\","$windows\Windows\Panther","$windows\Windows\Panther\Unattend","$windows\Windows\System32\Sysprep"){
    foreach($name in 'Unattend.xml','Autounattend.xml'){
        Assert-Condition (!(Test-Path -LiteralPath (Join-Path $dir $name))) 'Unexpected answer file.'
    }
}
foreach($file in 'Windows\Setup\StationProvision.xml','Windows\Panther\unattend-original.xml',
    'Program Files\Station Maintenance\ManagementState.json','Program Files\Station Maintenance\StationIdentity.json'){
    Assert-Condition (!(Test-Path -LiteralPath "$windows\$file")) "Unexpected $file"
}
$number=$store[0].Number
"Source $windows. Destination is the new RAW virtual disk $number."
if(!$Capture){'Preview only. Use -Capture in the isolated lab.'; return}
Assert-LabSource $expectedSource (Get-Disk -Number $source[0].Number) (Get-Partition -DriveLetter $part.DriveLetter)
$blank=Get-Disk -Number $number
Assert-Condition ($blank.PartitionStyle -eq 'RAW' -and $blank.Size -eq 48GB -and $blank.UniqueId -eq $store[0].UniqueId -and $number -ne $source[0].Number) 'Destination changed.'
Initialize-Disk -InputObject $blank -PartitionStyle GPT -Confirm:$false
$volume=New-Partition -DiskNumber $number -UseMaximumSize -DriveLetter V
$null=Format-Volume -Partition $volume -FileSystem NTFS -NewFileSystemLabel STAGE15 -Confirm:$false
Assert-Condition ((Get-Volume -DriveLetter V).FileSystemLabel -eq 'STAGE15' -and (Get-Partition -DriveLetter V).DiskNumber -eq $number) 'Destination mismatch.'
$null=New-Item -ItemType Directory -Path 'V:\Capture','V:\Scratch'
$wim='V:\Capture\Windows14.wim'
"Capture begin $(Get-Date -Format s)"
Invoke-ImageTool @('/Capture-Image',"/ImageFile:$wim","/CaptureDir:$windows\",'/Name:Windows14','/Description:Windows11-Pro-PL-Stage14','/Compress:fast','/CheckIntegrity','/Verify')
Invoke-ImageTool @('/Get-ImageInfo',"/ImageFile:$wim",'/Index:1')
'Computing SHA-256'
$digest=(Get-FileHash -LiteralPath $wim -Algorithm SHA256).Hash
Assert-Condition ($digest -match '^[A-F0-9]{64}$') 'Missing WIM digest.'
"$digest  Windows14.wim"|Set-Content -LiteralPath 'V:\Capture\SHA256.txt' -Encoding ASCII
"Capture verified $(Get-Date -Format s) $digest"
if($Shutdown){& wpeutil.exe shutdown}
