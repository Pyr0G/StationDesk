#Requires -Version 5.1
# Stage 18 specialize, after Windows assigns the computer SID. Never run on player sign-in.
function Get-PlayerPictureSid4 {
    $account=Get-LocalUser -Name User -ErrorAction Stop
    $admin=Get-LocalUser -Name Administrator -ErrorAction Stop
    $sid=$account.SID.Value
    if ($account.Name -cne 'User' -or $sid -cnotmatch '^(S-1-5-21-\d+-\d+-\d+)-([1-9]\d{3,9})\z' -or
        $admin.SID.Value -cne ($Matches[1]+'-500') -or
        $sid -in @(Get-LocalGroupMember -SID 'S-1-5-32-544' -ErrorAction Stop | ForEach-Object {$_.SID.Value})) {
        throw 'Expected the standard local User and the built-in Administrator.'
    }
    return $sid
}

function Get-PlayerPictureImages4([string]$Logo) {
    if ([IO.File]::GetAttributes($Logo) -band [IO.FileAttributes]::ReparsePoint -or
        [IO.FileInfo]::new($Logo).Length -ne 4085) {throw 'Unexpected logo file.'}
    $bytes=[IO.File]::ReadAllBytes($Logo)
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$digest=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}
    finally {$sha.Dispose()}
    if ($digest -cne 'B58A65AFDC1108598E72754574458F2CC260A2101912AB394F1E4D027E7A2641') {
        throw 'The packaged StationDesk icon failed verification.'
    }
    Add-Type -AssemblyName System.Drawing
    $images=[ordered]@{}
    $inputStream=[IO.MemoryStream]::new($bytes,$false)
    try {
        $source=[Drawing.Image]::FromStream($inputStream,$false,$true)
        try {
            # Keep the mark inside the circular account crop on a dark background.
            foreach ($size in 32,40,48,64,96,192,200,240,448,1080) {
                $image=[Drawing.Bitmap]::new($size,$size)
                $stream=[IO.MemoryStream]::new()
                try {
                    $g=[Drawing.Graphics]::FromImage($image)
                    try {
                        $g.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
                        $g.PixelOffsetMode=[Drawing.Drawing2D.PixelOffsetMode]::HighQuality
                        $g.Clear([Drawing.Color]::FromArgb(27,17,26))
                        $pad=[int][Math]::Round($size * 0.16)
                        $side=$size - 2*$pad
                        $g.DrawImage($source,$pad,$pad,$side,$side)
                    } finally {$g.Dispose()}
                    $image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
                    $images["Image$size"]=$stream.ToArray()
                } finally {$stream.Dispose();$image.Dispose()}
            }
        } finally {$source.Dispose()}
    } finally {$inputStream.Dispose()}
    return $images
}

function Set-PlayerPicture4($Machine,[string]$Public,[string]$Logo) {
    $ErrorActionPreference='Stop'
    $sid=Get-PlayerPictureSid4
    $images=Get-PlayerPictureImages4 $Logo
    $dir="$Public\AccountPictures\$sid"
    foreach ($path in $Public,"$Public\AccountPictures",$dir) {
        if (![IO.Directory]::Exists($path)) {$null=[IO.Directory]::CreateDirectory($path)}
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected picture folder link.'}
    }
    # Keep Windows defaults and all other SID folders and keys intact.
    $keyPath="SOFTWARE\Microsoft\Windows\CurrentVersion\AccountPicture\Users\$sid"
    $destinations=[ordered]@{}
    foreach ($name in $images.Keys) {
        $path="$dir\StationDesk-$name.png"
        if (![IO.File]::Exists($path)) {
            $file=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try {$file.Write($images[$name],0,$images[$name].Length)} finally {$file.Dispose()}
        }
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint -or
            [IO.FileInfo]::new($path).Length -ne $images[$name].Length -or
            [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) -cne [Convert]::ToBase64String($images[$name])) {
            throw 'Unexpected account picture content.'
        }
        $destinations[$name]=$path
    }
    $key=$Machine.CreateSubKey($keyPath)
    $changed=[ordered]@{}
    try {
        foreach ($name in $destinations.Keys) {
            $old=$key.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $old -and $key.GetValueKind($name) -ne 'String') {throw 'Unrecognized account picture value.'}
            if ($old -ceq $destinations[$name]) {continue}
            $changed[$name]=$old
            $key.SetValue($name,$destinations[$name],[Microsoft.Win32.RegistryValueKind]::String)
            if ($key.GetValue($name) -cne $destinations[$name]) {throw 'Account picture registration failed.'}
        }
    } catch {
        foreach ($name in $changed.Keys) {
            if ($null -eq $changed[$name]) {$key.DeleteValue($name,$false)}
            else {$key.SetValue($name,$changed[$name],[Microsoft.Win32.RegistryValueKind]::String)}
        }
        throw
    } finally {$key.Dispose()}
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference='Stop'
    if ($PSScriptRoot -ine 'C:\Program Files\StationDesk\Studio' -or ![Environment]::Is64BitProcess -or
        ![Security.Principal.WindowsIdentity]::GetCurrent().IsSystem -or
        (Get-ItemPropertyValue -LiteralPath 'HKLM:\SYSTEM\Setup' -Name SystemSetupInProgress) -ne 1) {
        throw 'Run this helper only during Windows setup on the deployed station.'
    }
    foreach ($path in 'C:\Users','C:\Users\Public','C:\Program Files','C:\Program Files\StationDesk',$PSScriptRoot) {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) {throw 'Unexpected setup link.'}
    }
    Set-PlayerPicture4 ([Microsoft.Win32.Registry]::LocalMachine) 'C:\Users\Public' "$PSScriptRoot\Mark.png"
}
