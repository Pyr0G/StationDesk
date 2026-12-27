#Requires -RunAsAdministrator
[CmdletBinding(DefaultParameterSetName='Choose')]
param(
    [Parameter(Mandatory,ParameterSetName='Files')][string]$DesktopPath,
    [Parameter(Mandatory,ParameterSetName='Files')][string]$LockPath,
    [Parameter(Mandatory,ParameterSetName='Base')][switch]$Restore
)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
function Select-StationPicture([string]$title) {
    $dialog=[Windows.Forms.OpenFileDialog]::new()
    try {
        $dialog.Title=$title
        $dialog.Filter='PNG, JPG (*.png, *.jpg, *.jpeg)|*.png;*.jpg;*.jpeg'
        $dialog.CheckFileExists=$true
        $dialog.RestoreDirectory=$true
        if($dialog.ShowDialog() -eq 'OK'){return $dialog.FileName}
    } finally { $dialog.Dispose() }
}
function Write-StationPicture([string]$source,[string]$dest,[Drawing.Imaging.ImageFormat]$format) {
    $item=Get-Item -LiteralPath $source -ErrorAction Stop
    if($item.Extension -notin '.png','.jpg','.jpeg' -or $item.Length -gt 64MB){throw 'Use a JPG or PNG up to 64 MiB.'}
    $img=[Drawing.Image]::FromFile($item.FullName,$true)
    try {
        if($img.RawFormat.Guid -notin [Drawing.Imaging.ImageFormat]::Jpeg.Guid,[Drawing.Imaging.ImageFormat]::Png.Guid){throw 'Unsupported file type.'}
        if($img.Width -gt 8192 -or $img.Height -gt 8192 -or ([long]$img.Width*$img.Height) -gt 36000000){throw 'Picture is too large.'}
        $img.Save($dest,$format)
        Write-Output ('{0}  {1} x {2}' -f $item.Name,$img.Width,$img.Height)
    } finally { $img.Dispose() }
}
function Set-StationLockPath {
    $items=@(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Active') -File -Filter 'Lock-*.png')
    if($items.Count -ne 1){throw 'Expected one active lock image.'}
    $imagePath=$items[0].FullName
    $folder=Join-Path $env:SystemRoot 'Web\Screen'
    if((Get-Item -LiteralPath $folder).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Check the screen folder.'}
    $filename='Station08-'+$items[0].BaseName+'.jpg'
    $file=Join-Path $folder $filename
    $image=[Drawing.Image]::FromFile($imagePath)
    $out=[IO.MemoryStream]::new()
    $parms=[Drawing.Imaging.EncoderParameters]::new(1)
    try{
        $codec=[Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|Where-Object {$_.MimeType -eq 'image/jpeg'}|Select-Object -First 1
        $parms.Param[0]=[Drawing.Imaging.EncoderParameter]::new([Drawing.Imaging.Encoder]::Quality,[long]97)
        $image.Save($out,$codec,$parms)
        $out.Position=0
        $hash=(Get-FileHash -InputStream $out).Hash
        if(![IO.File]::Exists($file)){
            $target=[IO.File]::Open($file,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
            try{$out.Position=0;$out.CopyTo($target)}finally{$target.Dispose()}
        }
        if((Get-FileHash -LiteralPath $file).Hash -ne $hash){throw 'Screen JPEG differs from the selected picture.'}
    } finally { $image.Dispose();$out.Dispose();$parms.Dispose() }
    $key='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'
    if(!(Test-Path $key)){$null=New-Item $key -Force}
    $state=Get-ItemProperty $key
    foreach($name in 'LockScreenImagePath','LockScreenImageUrl'){
        if($state.$name -and $state.$name -notlike "$PSScriptRoot\Active\Lock-*.png" -and $state.$name -notlike "$folder\Station08-Lock-*.jpg"){throw 'A different administrator manages the lock image.'}
    }
    foreach($name in 'LockScreenImagePath','LockScreenImageUrl'){
        $null=New-ItemProperty $key -Name $name -PropertyType String -Value $file -Force
        if((Get-ItemPropertyValue $key -Name $name) -ne $file){throw "Check $name."}
    }
    Write-Output ("Device lock path updated to "+$filename)
}
if($Restore) {
    $DesktopPath=Join-Path $PSScriptRoot 'Base\Desktop.png'
    $LockPath=Join-Path $PSScriptRoot 'Base\LockScreen.png'
} elseif(!$DesktopPath) {
    Add-Type -AssemblyName System.Windows.Forms
    $DesktopPath=Select-StationPicture '1/2 - Wybierz tapetę pulpitu'
    if(!$DesktopPath){Write-Output 'Cancelled. No changes.';return}
    $LockPath=Select-StationPicture '2/2 - Wybierz obraz ekranu blokady'
    if(!$LockPath){Write-Output 'Cancelled. No changes.';return}
}
$id=[guid]::NewGuid().ToString('N')
$tmp=Join-Path $PSScriptRoot ("New-"+$id)
$old=Join-Path $PSScriptRoot ("Previous-"+$id)
$active=Join-Path $PSScriptRoot 'Active'
$null=New-Item -Path $tmp -ItemType Directory
try {
    Write-StationPicture $DesktopPath (Join-Path $tmp 'Desktop.bmp') ([Drawing.Imaging.ImageFormat]::Bmp)
    $lock=Join-Path $tmp 'Lock.png'
    Write-StationPicture $LockPath $lock ([Drawing.Imaging.ImageFormat]::Png)
    $sha=(Get-FileHash -LiteralPath $lock).Hash.Substring(0,20)
    [IO.File]::Move($lock,(Join-Path $tmp ('Lock-'+$sha+'.png')))
    if([IO.Directory]::Exists($active)){ [IO.Directory]::Move($active,$old) }
    try {
        [IO.Directory]::Move($tmp,$active)
        Set-StationLockPath
        & (Join-Path $PSScriptRoot 'Apply-StationBranding.ps1')
    } catch {
        if([IO.Directory]::Exists($old)) {
            if([IO.Directory]::Exists($active) -and ![IO.Directory]::Exists($tmp)){[IO.Directory]::Move($active,$tmp)}
            [IO.Directory]::Move($old,$active)
            try { Set-StationLockPath; & (Join-Path $PSScriptRoot 'Apply-StationBranding.ps1') } catch {Write-Warning 'Sign in again to restore the previous pictures.'}
        }
        throw
    }
    Write-Output 'Images saved. Sign out and back in on other accounts to refresh.'
} finally {
    foreach($dir in @($tmp,$old)){
        if([IO.Directory]::Exists($dir) -and [IO.Directory]::Exists($active) -and ([IO.Path]::GetDirectoryName($dir) -eq $PSScriptRoot) -and ([IO.Path]::GetFileName($dir) -in "New-$id","Previous-$id")){
            $di=Get-Item -LiteralPath $dir
            if(!($di.Attributes -band [IO.FileAttributes]::ReparsePoint)){
                foreach($f in $di.GetFiles()){
                    if($f.Name -match '^(Desktop\.bmp|Lock(-[A-F0-9]{20})?\.png)$'){[IO.File]::Delete($f.FullName)}
                }
                if(!$di.GetFileSystemInfos().Count){[IO.Directory]::Delete($dir)}
            }
        }
    }
}
