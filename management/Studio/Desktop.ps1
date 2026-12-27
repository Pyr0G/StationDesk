# Stage 11 points User policy at a fixed local BMP. Only replace that desktop
# asset. Never invoke the branding script which also manages the lock screen.
function Read-Wallpaper4([byte[]]$Bytes) {
    if ($Bytes.Length -lt 12 -or $Bytes.Length -gt 16MB){throw 'Choose a JPEG or PNG of at most 16 MiB.'}
    Add-Type -AssemblyName PresentationCore,WindowsBase
    $stream=[IO.MemoryStream]::new($Bytes,$false)
    try{
        $decoder=[Windows.Media.Imaging.BitmapDecoder]::Create($stream,'IgnoreColorProfile','OnDemand')
        if ($decoder -isnot [Windows.Media.Imaging.JpegBitmapDecoder] -and $decoder -isnot [Windows.Media.Imaging.PngBitmapDecoder]){
            throw 'Only JPEG and PNG are supported.'
        }
        $f=$decoder.Frames[0]
        if ($decoder.Frames.Count -ne 1 -or $f.PixelWidth -gt 8192 -or $f.PixelHeight -gt 8192 -or
            [long]$f.PixelWidth*$f.PixelHeight -gt 24000000){throw 'Use a single picture up to 24 MP and 8192 pixels per side.'}
        $converted=[Windows.Media.Imaging.FormatConvertedBitmap]::new($f,[Windows.Media.PixelFormats]::Bgr24,$null,0)
        $stride=$f.PixelWidth*3;$data=[byte[]]::new($stride*$f.PixelHeight)
        $converted.CopyPixels($data,$stride,0)
        $frame=[Windows.Media.Imaging.BitmapSource]::Create($f.PixelWidth,$f.PixelHeight,96,96,[Windows.Media.PixelFormats]::Bgr24,$null,$data,$stride)
        $frame.Freeze()
        return $frame
    } finally {$stream.Dispose()}
}
function Convert-Wallpaper4([byte[]]$Bytes) {
    $frame=Read-Wallpaper4 $Bytes
    $buffer=[IO.MemoryStream]::new()
    try {
        $bmp=[Windows.Media.Imaging.BmpBitmapEncoder]::new()
        $bmp.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($frame))
        $bmp.Save($buffer)
        return ,$buffer.ToArray()
    } finally {$buffer.Dispose()}
}
function Update-PlayerDesktop4([string]$Digest) {
    $path='C:\ProgramData\Branding\Active\Desktop.bmp'
    if ((Get-FileHash -LiteralPath $path).Hash -cne $Digest -or !(Test-StudioSensorPath $path)){throw 'Wallpaper verification failed.'}
    $policy=Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System' -Name Wallpaper
    if ($policy -ine $path){throw 'Unexpected desktop policy.'}
    if (!('StationDesktop4' -as [type])){
        Add-Type -TypeDefinition 'using System.Runtime.InteropServices;
        public static class StationDesktop4 {
        [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        public static extern bool SystemParametersInfo(uint action,uint arg,string image,uint flags);
        }'
    }
    if (![StationDesktop4]::SystemParametersInfo(20,0,$path,3) -or
        (Get-ItemPropertyValue 'HKCU:\Control Panel\Desktop' -Name Wallpaper) -ine $path){throw 'Windows did not refresh the desktop.'}
    'User wallpaper refreshed.'
}
function Set-StationDesktop4([byte[]]$Bytes,[switch]$Restore,
    [string]$Path='C:\ProgramData\Branding\Active\Desktop.bmp',[string]$Root=(Get-StationData4 Desktop -Create)){
    Assert-StudioGamePath $Path
    Assert-StudioGamePath $Root -Folder
    $original="$Root\original.bmp";$checksum="$Root\original.sha256"
    $before=(Get-FileHash -LiteralPath $Path).Hash
    if (![IO.File]::Exists($original)){
        if ($Restore -or [IO.File]::Exists($checksum)){throw 'No verified original desktop.'}
        [IO.File]::Copy($Path,$original,$false)
        Write-StudioGameBytes $checksum ([Text.Encoding]::ASCII.GetBytes($before))
    }
    Assert-StudioGamePath $original
    if ((Get-FileHash -LiteralPath $original).Hash -cne [Text.Encoding]::ASCII.GetString((Read-StudioGameBytes $checksum 64))){throw 'Original desktop backup changed.'}
    if ($Restore){$bmp=Read-StudioGameBytes $original 100663296}else{$bmp=Convert-Wallpaper4 $Bytes}
    $new=Get-StudioGameHash $bmp
    $tag=[guid]::NewGuid().ToString('N')
    $temp="$Path.$tag.tmp";$prev="$Root\$tag.bmp"
    try {
        [IO.File]::WriteAllBytes($temp,$bmp)
        if ((Get-FileHash -LiteralPath $temp).Hash -cne $new -or (Get-FileHash -LiteralPath $Path).Hash -cne $before){throw 'Desktop changed during transfer.'}
        Assert-StudioGameActor
        [IO.File]::Replace($temp,$Path,$prev)
        try {
            if ((Get-FileHash -LiteralPath $Path).Hash -cne $new){throw 'Desktop checksum mismatch.'}
            $null=Invoke-PlayerSession4 Wallpaper $new
        } catch {
            if ((Get-FileHash -LiteralPath $prev).Hash -cne $before){throw 'Review the previous desktop backup locally.'}
            [IO.File]::Replace($prev,$Path,[NullString]::Value)
            try {$null=Invoke-PlayerSession4 Wallpaper $before}catch{}
            throw 'Desktop refresh failed. Previous file restored. Verify the User session.'
        }
    } finally {if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
    return "User desktop refreshed. Verified BMP $new"
}
