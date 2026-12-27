#requires -Version 5.1
# Only start the interactive account step on the image just applied in this WinPE session.
$ErrorActionPreference='Stop'
$marker='X:\Windows\Temp\Stage15.applied'
if($env:SystemDrive -ne 'X:' -or !(Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -or
   !(Test-Path -LiteralPath $marker -PathType Leaf) -or
   (Get-CimInstance Win32_ComputerSystem).Model -notlike '*VirtualBox*'){
    throw 'Apply the image in this WinPE test VM first.'
}
. "$PSScriptRoot\LabIdentity.ps1"
$sealed=Read-LabSource "$PSScriptRoot\Source.ids"
$partition=Get-Partition -DriveLetter W
$id=Get-LabTargetId $sealed (Get-Disk -Number $partition.DiskNumber) $partition
$hash=(Get-Content -LiteralPath "$PSScriptRoot\Expected.sha256" -Raw).Trim()
if ($hash -notmatch '^[A-F0-9]{64}$' -or
    (Get-Content -LiteralPath $marker -Raw).Trim() -ne "$id $hash"){
    throw 'Image or partition identity changed. Stop before provisioning.'
}
& "$PSScriptRoot\10-Accounts.ps1" -WindowsDrive W:
Remove-Item -LiteralPath $marker -Force
