# Windows PowerShell 5.1. Run in the interactive account that needs the pictures.
[CmdletBinding()]
param([switch]$Logon)
$ErrorActionPreference='Stop'
function Invoke-StationImages {
    $desktop = Join-Path $PSScriptRoot 'Active\Desktop.bmp'
    $locks = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Active') -File -Filter 'Lock-*.png')
    if ($locks.Count -ne 1 -or !(Test-Path -LiteralPath $desktop -PathType Leaf)) { throw 'Active picture pair incomplete.' }
    $lock = $locks[0].FullName
    $cdm='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    if (!(Test-Path $cdm)){ $null=New-Item $cdm -Force }
    foreach ($n in 'RotatingLockScreenEnabled','RotatingLockScreenOverlayEnabled'){
        $null=New-ItemProperty $cdm -Name $n -PropertyType DWord -Value 0 -Force
    }
    if (!('BoothDesktop' -as [type])) {
        Add-Type -TypeDefinition 'using System.Runtime.InteropServices;
        public static class BoothDesktop {
          [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
          public static extern bool SystemParametersInfo(uint action,uint arg,string image,uint flags);
        }'
    }
    $key='HKCU:\Control Panel\Desktop'
    Set-ItemProperty $key -Name WallpaperStyle -Value '10'
    Set-ItemProperty $key -Name TileWallpaper -Value '0'
    $ok=[BoothDesktop]::SystemParametersInfo(20,0,$desktop,3)
    if (!$ok) {
        $err=[Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if((Get-ItemPropertyValue $key -Name Wallpaper) -ne $desktop){throw "Windows wallpaper refresh failed ($err)."}
        Write-Output 'Desktop controlled by user policy.'
    }
    Write-Output ("Wallpaper set to {0}" -f (Get-ItemPropertyValue $key -Name Wallpaper))
    $configured=Get-ItemPropertyValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP' -Name LockScreenImagePath -ErrorAction SilentlyContinue
    $jpg=Join-Path $env:SystemRoot ('Web\Screen\Station08-'+$locks[0].BaseName+'.jpg')
    if(($configured -eq $jpg -and [IO.File]::Exists($jpg)) -or $configured -eq $lock){
        Write-Output 'Device lock picture configured. Check the preview.'
        return
    }
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        $null=[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
        $null=[Windows.System.UserProfile.LockScreen,Windows.System.UserProfile,ContentType=WindowsRuntime]
        $convert=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -like 'IAsyncOperation*'
        } | Select-Object -First 1
        $op=[Windows.Storage.StorageFile]::GetFileFromPathAsync($lock)
        $ft=$convert.MakeGenericMethod([Windows.Storage.StorageFile]).Invoke($null,@($op))
        if(!$ft.Wait(8000)){throw 'Image read timed out.'}
        $file=$ft.GetAwaiter().GetResult()
        $wait=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and !$_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'
        } | Select-Object -First 1
        try {
            $null=[Windows.System.UserProfile.UserProfilePersonalizationSettings,Windows.System.UserProfile,ContentType=WindowsRuntime]
            $manager=[Windows.System.UserProfile.UserProfilePersonalizationSettings]::Current
            $request=$manager.TrySetLockScreenImageAsync($file)
            $task=$convert.MakeGenericMethod([bool]).Invoke($null,@($request))
            if(!$task.Wait(8500)){throw 'Personalization request timed out.'}
            if(!$task.GetAwaiter().GetResult()){throw 'Picture not accepted.'}
        } catch {
            Write-Output ('Trying Windows lock screen stream. '+$_.Exception.GetBaseException().Message)
            $null=[Windows.Storage.Streams.IRandomAccessStreamWithContentType,Windows.Storage.Streams,ContentType=WindowsRuntime]
            $open=$file.OpenReadAsync()
            $read=$convert.MakeGenericMethod([Windows.Storage.Streams.IRandomAccessStreamWithContentType]).Invoke($null,@($open))
            if(!$read.Wait(6000)){throw 'Lock screen read timed out.'}
            $stream=$read.GetAwaiter().GetResult()
            try {
                $pending=[Windows.System.UserProfile.LockScreen]::SetImageStreamAsync($stream)
                $apply=$wait.Invoke($null,@($pending))
                if(!$apply.Wait(10000)){throw 'Lock screen stream timed out.'}
                $null=$apply.GetAwaiter().GetResult()
            } finally { if($stream -is [IDisposable]){$stream.Dispose()} }
        }
        $record=[Windows.System.UserProfile.LockScreen]::OriginalImageFile
        Write-Output ("Windows lock image set. {0}" -f $record.LocalPath)
    } catch {
        $e=$_.Exception.GetBaseException()
        Write-Output ("LOCK PENDING. Line {0}, 0x{1:X8}. {2}" -f $_.InvocationInfo.ScriptLineNumber,$e.HResult,$e.Message)
    }
}
if ($Logon) {
    $log=Join-Path $env:LOCALAPPDATA 'StationBranding.log'
    try {
        $result=Invoke-StationImages
        @((Get-Date -Format s))+$result | Set-Content -LiteralPath $log -Encoding UTF8
    } catch {
        @((Get-Date -Format s),$_.Exception.Message) | Set-Content -LiteralPath $log -Encoding UTF8
        exit 1
    }
    return
}
Invoke-StationImages
