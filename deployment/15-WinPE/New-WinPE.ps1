#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Work,
    [Parameter(Mandatory)][string]$Output,
    [switch]$BootEx
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if(![Environment]::Is64BitProcess -or $PSVersionTable.PSEdition -ne 'Desktop'){throw 'Use x64 Windows PowerShell 5.1.'}
$Work=[IO.Path]::GetFullPath($Work)
$Output=[IO.Path]::GetFullPath($Output)
if($Work -notmatch '^[A-Za-z]:\\' -or $Output -notmatch '^[A-Za-z]:\\.+\.iso$' -or
   (Test-Path -LiteralPath $Work) -or (Test-Path -LiteralPath $Output) -or
   !(Test-Path -LiteralPath (Split-Path -Parent $Output) -PathType Container)){
    throw 'Provide a new local work directory and an unused ISO name in an existing local output directory.'
}
$kit=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits\10\Assessment and Deployment Kit'
$arch=Join-Path $kit 'Windows Preinstallation Environment\amd64'
$oc=Join-Path $arch 'WinPE_OCs'
$osc=Join-Path $kit 'Deployment Tools\amd64\Oscdimg'
$dism=Join-Path $env:SystemRoot 'System32\dism.exe'
$efi=if($BootEx){"$osc\efisys_noprompt_EX.bin"}else{"$osc\efisys_noprompt.bin"}
$packages=@(foreach($name in 'WMI','NetFX','Scripting','PowerShell','StorageWMI','DismCmdlets','SecureStartup'){
    "$oc\WinPE-$name.cab"
    "$oc\en-us\WinPE-$($name)_en-us.cab"
})
foreach($item in @($efi,"$osc\oscdimg.exe","$osc\etfsboot.com","$arch\en-us\winpe.wim",$dism)+$packages){
    if(!(Test-Path -LiteralPath $item -PathType Leaf)){throw "Missing $item"}
}
$null=New-Item -ItemType Directory -Path $Work
$mount=New-Item -ItemType Directory -Path "$Work\Mount"
$media="$Work\Media"
$wim="$media\sources\boot.wim"
function Invoke-Servicing([string[]]$Arguments){
    & $dism /English /Quiet "/LogPath:$Work\Build-Dism.log" @Arguments >> "$Work\Build.txt" 2>&1
    if($LASTEXITCODE -ne 0){throw "DISM $($Arguments[0]) failed ($LASTEXITCODE). Inspect Build-Dism.log."}
}
$mounted=$false
try {
    Copy-Item -LiteralPath "$arch\Media" -Destination $media -Recurse -Force
    if(!(Test-Path -LiteralPath "$media\sources")){$null=New-Item -ItemType Directory -Path "$media\sources"}
    [IO.File]::Copy("$arch\en-us\winpe.wim",$wim,$false)
    (Get-Item -LiteralPath $wim).IsReadOnly=$false
    'Mounting x64 PE' | Set-Content -LiteralPath "$Work\Status.txt"
    Invoke-Servicing @('/Mount-Image',"/ImageFile:$wim",'/Index:1',"/MountDir:$mount")
    $mounted=$true
    $boot=if($BootEx){"$mount\Windows\Boot\EFI_EX\bootmgfw_EX.efi"}else{"$mount\Windows\Boot\EFI\bootmgfw.efi"}
    foreach($file in 'EFI\Boot\bootx64.efi','EFI\Microsoft\Boot\bootmgfw.efi'){
        Copy-Item -LiteralPath $boot -Destination "$media\$file" -Force
    }
    foreach($package in $packages){
        "Adding $(Split-Path -Leaf $package)" | Add-Content -LiteralPath "$Work\Status.txt"
        Invoke-Servicing @("/Image:$mount",'/Add-Package',"/PackagePath:$package")
    }
    Invoke-Servicing @("/Image:$mount",'/Set-ScratchSpace:512')
    if(!(Test-Path -LiteralPath "$mount\Windows\System32\WindowsPowerShell\v1.0\powershell.exe")){throw 'PowerShell is missing.'}
    & $dism /English "/Image:$mount" /Get-Packages | Out-File "$Work\Packages.txt"
    if($LASTEXITCODE){throw 'Package inventory failed.'}
    'Committing boot.wim'|Add-Content -LiteralPath "$Work\Status.txt"
    Invoke-Servicing @('/Unmount-Image',"/MountDir:$mount",'/Commit')
    $mounted=$false
    & "$osc\oscdimg.exe" -m -o -u2 -udfver102 -lSTAGE15PE "-bootdata:2#p0,e,b$osc\etfsboot.com#pEF,e,b$efi" $media $Output
    if($LASTEXITCODE -or !(Test-Path -LiteralPath $Output)){throw 'ISO creation failed.'}
    $digest=(Get-FileHash -LiteralPath $Output -Algorithm SHA256).Hash
    "$digest  $(Split-Path -Leaf $Output)" | Set-Content -LiteralPath "$Work\ISO.sha256" -Encoding ASCII
    "SUCCESS $digest" | Add-Content -LiteralPath "$Work\Status.txt"
} catch {
    "ERROR $($_.Exception.Message)" | Add-Content -LiteralPath "$Work\Status.txt"
    throw
} finally {
    if($mounted){Invoke-Servicing @('/Unmount-Image',"/MountDir:$mount",'/Discard')}
}
