#Requires -Version 5.1
# Temporary image variants, simulated local identities and an in-memory registry only.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\PlayerPicture.ps1"
$authority='S-1-5-21-1501-2002-3003'
$playerSid="$authority-1001"
$adminSid="$authority-500"
$group=@($adminSid)
function Get-LocalUser([string]$Name) {
    if ($Name -cnotin 'User','Administrator') {throw 'Unexpected account'}
    [pscustomobject]@{Name=$Name;SID=@{Value=if($Name -ceq 'User'){$playerSid}else{$adminSid}}}
}
function Get-LocalGroupMember([string]$SID) {
    if ($SID -cne 'S-1-5-32-544') {throw 'Unexpected group'}
    foreach ($value in $group) {[pscustomobject]@{SID=@{Value=$value}}}
}
function Assert-PictureRefusal4([scriptblock]$Body,[string]$Expected) {
    try {& $Body} catch {if ($_.Exception.Message -like "*$Expected*"){return};throw}
    throw "Expected refusal for $Expected"
}
$fake=[pscustomobject]@{Values=@{};Opened=@();Writes=0;Fail=''}
$fake | Add-Member ScriptMethod CreateSubKey {param($Path) $this.Opened+=@($Path);return $this}
$fake | Add-Member ScriptMethod GetValue {param($Name) return $this.Values[$Name]}
$fake | Add-Member ScriptMethod GetValueKind {param($Name) return [Microsoft.Win32.RegistryValueKind]::String}
$fake | Add-Member ScriptMethod SetValue {
    param($Name,$Value,$Kind)
    if ($Name -ceq $this.Fail) {throw 'Simulated registration failure'}
    if ($Kind -ne 'String') {throw 'Wrong value type'}
    $this.Writes++;$this.Values[$Name]=$Value
}
$fake | Add-Member ScriptMethod DeleteValue {param($Name) $this.Values.Remove($Name)}
$fake | Add-Member ScriptMethod Dispose {}
$logo="$PSScriptRoot\Mark.png"
$temp=Join-Path ([IO.Path]::GetTempPath()) ('picture-'+[guid]::NewGuid().ToString('N'))
$public=Join-Path $temp 'Public'
$null=[IO.Directory]::CreateDirectory($public)
try {
    $playerSid=$adminSid
    Assert-PictureRefusal4 {Set-PlayerPicture4 $fake $public $logo} 'standard local'
    $playerSid='S-1-5-21-1501-2002-3004-1001'
    Assert-PictureRefusal4 {Set-PlayerPicture4 $fake $public $logo} 'standard local'
    $playerSid="$authority-1001"
    $group=@($adminSid,$playerSid)
    Assert-PictureRefusal4 {Set-PlayerPicture4 $fake $public $logo} 'standard local'
    $group=@($adminSid)
    $altered=[IO.File]::ReadAllBytes($logo)
    $altered[50]=$altered[50] -bxor 1
    [IO.File]::WriteAllBytes("$temp\bad.png",$altered)
    Assert-PictureRefusal4 {Set-PlayerPicture4 $fake $public "$temp\bad.png"} 'failed verification'
    if ($fake.Opened.Count -or [IO.Directory]::GetFileSystemEntries($public).Count) {throw 'Refusal changed profile'}

    $fake.Values.Image32='previous.png'
    $fake.Fail='Image96'
    Assert-PictureRefusal4 {Set-PlayerPicture4 $fake $public $logo} 'Simulated registration failure'
    if ($fake.Values.Count -ne 1 -or $fake.Values.Image32 -cne 'previous.png') {throw 'Restore failed'}
    $fake.Fail=''
    Set-PlayerPicture4 $fake $public $logo
    $writes=$fake.Writes
    Set-PlayerPicture4 $fake $public $logo
    if ($writes -ne $fake.Writes -or $fake.Values.Count -ne 10) {throw 'Unexpected repeat registration'}
    if (@($fake.Opened|Where-Object {$_ -cne "SOFTWARE\Microsoft\Windows\CurrentVersion\AccountPicture\Users\$playerSid"}).Count) {
        throw 'Unexpected registry target'
    }
    foreach ($size in 32,40,48,64,96,192,200,240,448,1080) {
        $file=$fake.Values["Image$size"]
        if ($file -cne "$public\AccountPictures\$playerSid\StationDesk-Image$size.png") {throw 'Wrong destination'}
        $img=[Drawing.Image]::FromFile($file)
        try {
            if ($img.Width -ne $size -or $img.Height -ne $size -or $img.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid) {
                throw 'Wrong picture dimensions or encoding'
            }
        } finally {$img.Dispose()}
    }
    [IO.File]::WriteAllText($fake.Values.Image32,'unrelated data')
    Assert-PictureRefusal4 {Set-PlayerPicture4 $fake $public $logo} 'Unexpected account picture content'
    if ([IO.File]::ReadAllText($fake.Values.Image32) -cne 'unrelated data') {throw 'Existing picture overwritten'}
    'PASS Local User only, application icon digest, ten PNG sizes, idempotence, refusal and registration rollback.'
} finally {
    $target=(Resolve-Path -LiteralPath $temp).ProviderPath
    if ($target -ceq $temp -and [IO.Path]::GetFileName($target) -cmatch '^picture-[a-f0-9]{32}\z') {
        Remove-Item -LiteralPath $target -Recurse -Force
    }
}
