#requires -Version 5.1
# Run only from trusted media in an isolated full copy of the stage 13 checkpoint.
[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [Parameter(Mandatory)][string]$ReferenceUuid,
    [Parameter(Mandatory)][string]$ReferenceMac,
    [Parameter(Mandatory)][string]$CloneUuid,
    [Parameter(Mandatory)][string]$CloneMac,
    [switch]$Apply
)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'

# Compare host inventory to the Windows guest without trusting either MAC or UUID alone.
function Test-CloneIdentity {
    param([string]$ReferenceUuid,[string]$ReferenceMac,[string]$CloneUuid,[string]$CloneMac,
          [string]$GuestUuid,[string]$GuestMac)
    foreach ($id in $ReferenceUuid,$CloneUuid,$GuestUuid) {
        if ($id -notmatch '^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z' -or
            $id -in '00000000-0000-0000-0000-000000000000','ffffffff-ffff-ffff-ffff-ffffffffffff') {
            return $false
        }
    }
    if ($ReferenceMac -notmatch '^080027[0-9a-f]{6}\z' -or $CloneMac -notmatch '^080027[0-9a-f]{6}\z' -or
        $GuestMac -notmatch '^(?:[0-9a-f]{12}|[0-9a-f]{2}([:-])(?:[0-9a-f]{2}\1){4}[0-9a-f]{2})\z' -or
        $ReferenceMac -eq $CloneMac -or ($GuestMac -replace '[-:]','') -ne $CloneMac) {
        return $false
    }
    # SMBIOS can expose the first three UUID fields in the opposite byte order.
    $clone = [guid]$CloneUuid
    $swapped = [guid]::ParseExact([BitConverter]::ToString($clone.ToByteArray()).Replace('-',''), 'N')
    $allowed = @($clone,$swapped)
    return ([guid]$ReferenceUuid -notin $allowed -and [guid]$GuestUuid -in $allowed)
}

$base='C:\Program Files\Station Maintenance'
$win='C:\Windows'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$state=Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' ImageState
$computer=Get-CimInstance Win32_ComputerSystem
$uuid=(Get-CimInstance Win32_ComputerSystemProduct).UUID
$interfaces=@(Get-NetAdapter)
$service=Get-Service -Name sshd
if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess -or
    $computer.Model -notlike '*VirtualBox*' -or $computer.PartOfDomain -or
    !$identity.User.Value.EndsWith('-500') -or
    ![Security.Principal.WindowsPrincipal]::new($identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or
    $env:USERPROFILE -ne 'C:\Users\Administrator' -or $env:SystemRoot -ne $win -or
    $state -ne 'IMAGE_STATE_SPECIALIZE_RESEAL_TO_AUDIT' -or
    $interfaces.Count -ne 1 -or $interfaces[0].Status -ne 'Disconnected' -or
    !(Test-CloneIdentity $ReferenceUuid $ReferenceMac $CloneUuid $CloneMac $uuid $interfaces[0].MacAddress) -or
    $service.StartType -ne 'Disabled' -or $service.Status -ne 'Stopped' -or
    !(Test-Path -LiteralPath "$base\UserPolicy-Before.json" -PathType Leaf) -or
    (Test-Path -LiteralPath "$base\ManagementState.json")){
    throw 'Expected an isolated, unenrolled full clone of stage 13 in Audit Mode. Check clone identity and network.'
}
if(Get-Process -Name sysprep -ErrorAction SilentlyContinue){throw 'Cancel the existing Sysprep dialog first.'}
$user=Get-LocalUser -Name User
if(!$user.Enabled -or (Get-CimInstance Win32_UserProfile | Where-Object {$_.SID -eq $user.SID.Value -and $_.Loaded})){
    throw 'The standard player must be enabled and signed out.'
}
if ((Get-FileHash -LiteralPath "$base\12-Management.ps1").Hash -ne 'CA16E2A8909401D7F4DD07C898EA4389B1A8FC4EFAC7CC3062A1E3B1470396F8'){
    throw 'Unexpected maintenance revision.'
}
if ((Get-Item 'HKLM:\SYSTEM\Setup').GetValueNames() -contains 'UnattendFile' -or
    (Test-Path -LiteralPath "$win\Setup\StationProvision.xml")){
    throw 'Unexpected setup override or prior provisioning file.'
}
# Both files cache the original installer answer with Reseal/Mode set to Audit.
$cache=[ordered]@{
    'C:\Windows\Panther\unattend.xml'='4C5B67E84E703D405D8DC843C19D5B18C178043A1F5999197E7EA2084F12922E'
    'C:\Windows\Panther\unattend-original.xml'='02E7D80EE02B396F2AE9B4817836122EF2B230B1B830000FE9B9BA83CEC9FA30'
}
function Assert-CachedAnswer([string]$Path) {
    $file=Get-Item -LiteralPath $Path -Force
    if($file.PSIsContainer -or $file.FullName -ne $Path -or
       ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid cached answer path.'}
    for($dir=$file.Directory; $dir; $dir=$dir.Parent){
        if($dir.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in cached answer directory.'}
    }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -ne $cache[$Path]){
        throw "Changed Windows Setup cache. Stop and review $Path."
    }
}
foreach ($dir in 'C:\',"$win\Panther","$win\Panther\Unattend","$win\System32\Sysprep"){
    foreach ($name in 'Unattend.xml','Autounattend.xml'){
        $path=Join-Path $dir $name
        if (!$cache.Contains($path) -and (Test-Path -LiteralPath $path)){throw "Unexpected answer at $path."}
    }
}
foreach ($path in $cache.Keys){Assert-CachedAnswer $path}
$exe="$win\System32\Sysprep\Sysprep.exe"
if (!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Missing Windows Sysprep executable.'}
"Checked Stage 13 clone $CloneMac. Two verified Audit Mode answers will be removed."
if(!$Apply){'Preview only. Use -Apply on this disposable clone to generalize and shut down.'; return}
if(!$PSCmdlet.ShouldProcess("Offline VirtualBox clone $CloneMac",'Remove both verified cached answers and run Sysprep /generalize /oobe /shutdown')){return}
foreach ($path in $cache.Keys){
    Assert-CachedAnswer $path
    Remove-Item -LiteralPath $path -Force -Confirm:$false
    if(Test-Path -LiteralPath $path){throw 'Cached answer removal failed.'}
}
'Starting Sysprep. Wait for automatic shutdown. Do not boot this disk afterwards.'
$process=Start-Process -FilePath $exe -ArgumentList '/generalize /oobe /shutdown' -Wait -PassThru
if($process.ExitCode -ne 0){
    throw "Sysprep returned $($process.ExitCode). Review System32\Sysprep\Panther on this copy."
}
