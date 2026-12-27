#Requires -Version 5.1
# Synthetic adapters and provider responses only. No CIM, vendor tools or native GPU access.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\GpuTelemetry.ps1"
function Expect-Gpu([bool]$Condition,[string]$Label) {
    if (!$Condition) {throw "FAIL $Label"}
    "PASS $Label"
}
function New-TestGpu([string]$Name,[string]$Id,[int]$ErrorCode=0) {
    [pscustomobject]@{Name=$Name;PNPDeviceID="PCI\$Id&SUBSYS_00000000\4";ConfigManagerErrorCode=$ErrorCode}
}

$intel=New-TestGpu 'Intel(R) UHD Graphics' 'VEN_8086&DEV_4680'
$arc=New-TestGpu 'Intel(R) Arc(TM) B570 Graphics' 'VEN_8086&DEV_E20C'
$nv=New-TestGpu 'NVIDIA GeForce RTX 4070 Laptop GPU' 'VEN_10de&DEV_2860'
$amd=New-TestGpu 'AMD Radeon RX 7900' 'VEN_1002&DEV_744C'
$disabled=New-TestGpu 'NVIDIA' 'VEN_10DE&DEV_2684' 22
$unknown=[pscustomobject]@{Name='Unknown';ConfigManagerErrorCode=0}
Expect-Gpu ((Select-StudioGpuCard @($intel,$nv) $intel) -eq $nv) 'Prefer NVIDIA on a hybrid laptop'
Expect-Gpu ((Select-StudioGpuCard @($intel,$arc,$disabled) $intel) -eq $arc) 'Intel Arc B570 with Intel integrated display and disabled NVIDIA'
Expect-Gpu ((Select-StudioGpuCard @($intel,$amd) $intel) -eq $amd) 'Prefer discrete Radeon RX'
Expect-Gpu ((Select-StudioGpuCard @($unknown) $unknown) -eq $unknown) 'Display information survives unavailable PCI identity'
Expect-Gpu ((Get-StudioGpuId $nv) -ceq '286010DE') 'PCI vendor and device in SMI order'

$original=[Threading.Thread]::CurrentThread.CurrentCulture
try {
    foreach ($loc in 'pl-PL','en-US') {
        [Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo($loc)
        $sample=Convert-StudioNvidiaSmi "0x268410DE, 91, 63.14$([Environment]::NewLine)0x286010de, 24, 44.54" '286010DE'
        Expect-Gpu ($sample.Gpu -eq 24 -and $sample.TempC -eq 44.5) "Select by PCI ID and parse decimal temperature on $loc"
    }
} finally {[Threading.Thread]::CurrentThread.CurrentCulture=$original}
$sample=Convert-StudioNvidiaSmi '0x286010DE, 0, N/A' '286010DE'
Expect-Gpu ($sample.Gpu -eq 0 -and $null -eq $sample.TempC) 'Idle load with no temperature'
$sample=Convert-StudioNvidiaSmi '0x286010DE, N/A, 42' '286010DE'
Expect-Gpu ($null -eq $sample.Gpu -and $sample.TempC -eq 42) 'Temperature with missing load'
foreach ($bad in '100.1, 150.1','-1, 0','NaN, Infinity','N/A, [N/A]') {
    $sample=Convert-StudioNvidiaSmi "0x286010DE, $bad" '286010DE'
    Expect-Gpu ($null -eq $sample.Gpu -and $null -eq $sample.TempC) "Reject malformed or out-of-range values $bad"
}
foreach ($bad in '0x16811002, 33, 63','0x286010DE, 24, 45, 99','0x286010DE, 22',
        ("0x286010DE, 0, 40"+[Environment]::NewLine+'0x286010DE, 90, 80'),('1'*4097)) {
    if ($null -ne (Convert-StudioNvidiaSmi $bad '286010DE')) {throw 'Accepted mismatched, duplicate or invalid NVIDIA data.'}
}
'PASS Reject mismatched, duplicate, malformed and oversized NVIDIA rows'

$stub=@{Smi='0x286010DE, 28, 44.54';NvCalls=0;WinCalls=0;Id=$null;NeedLoad=$null;Fail=$false}
function Read-StudioNvidiaSmi {
    $stub.NvCalls++
    if ($stub.Fail) {throw 'private failure'}
    $stub.Smi
}
function Get-StudioWddmReading([string]$DeviceId,[bool]$NeedLoad) {
    $stub.WinCalls++
    $stub.Id=$DeviceId
    $stub.NeedLoad=$NeedLoad
    if ($stub.Fail) {throw 'private failure'}
    [pscustomobject]@{Gpu=0.0;TempC=51.2;Detail='private value'}
}
$sample=Get-StudioGpuTelemetry $nv @($nv,$intel)
Expect-Gpu ($sample.Gpu -eq 28 -and $sample.TempC -eq 44.5 -and $sample.GpuSource -ceq 'NVIDIA SMI' -and
    $sample.TempSource -ceq 'NVIDIA SMI' -and $stub.WinCalls -eq 0) 'Complete NVIDIA result skips WDDM'
$stub.Smi='0x286010DE, 0, N/A'
$sample=Get-StudioGpuTelemetry $nv @($nv,$intel)
Expect-Gpu ($sample.Gpu -eq 0 -and $sample.TempC -eq 51.2 -and $sample.GpuSource -ceq 'NVIDIA SMI' -and
    $sample.TempSource -ceq 'Windows WDDM' -and $stub.Id -ceq '286010DE' -and $stub.NeedLoad -eq $false) 'Only request the missing temperature for that GPU'
$stub.Smi='0x286010DE, N/A, 48'
$sample=Get-StudioGpuTelemetry $nv @($intel,$nv)
Expect-Gpu ($sample.Gpu -eq 0 -and $sample.TempC -eq 48 -and $sample.GpuSource -ceq 'Windows GPU Engine' -and
    $sample.TempSource -ceq 'NVIDIA SMI' -and $stub.NeedLoad) 'Only fill the missing NVIDIA load'
$stub.Smi=$null
$sample=Get-StudioGpuTelemetry $nv @($intel,$nv)
Expect-Gpu ($sample.Gpu -eq 0 -and $sample.TempC -eq 51.2 -and $sample.GpuSource -ceq 'Windows GPU Engine' -and
    $sample.TempSource -ceq 'Windows WDDM') 'Missing SMI uses Windows for both metrics'
$sample=Get-StudioGpuTelemetry $arc @($intel,$arc)
Expect-Gpu ($stub.NvCalls -eq 4 -and $stub.Id -ceq 'E20C8086' -and $stub.NeedLoad -and
    $sample.Gpu -eq 0 -and $sample.TempC -eq 51.2) 'Pass only Arc adapter identity to Windows and skip SMI'
Expect-Gpu (($sample.PSObject.Properties.Name -join ',') -ceq 'Gpu,TempC,GpuSource,TempSource') 'No provider or process details in public result'
$sample=Get-StudioGpuTelemetry $nv @($intel,$nv,$nv)
Expect-Gpu ($null -eq $sample.Gpu -and $null -eq $sample.TempC) 'Reject ambiguous same-model PCI cards'
$null=Get-StudioGpuTelemetry $disabled @($disabled)
$null=Get-StudioGpuTelemetry $unknown @($unknown)
$null=Get-StudioGpuTelemetry $null @()
Expect-Gpu ($stub.NvCalls -eq 4 -and $stub.WinCalls -eq 4) 'Do not query disabled, ambiguous or unidentified adapters'
$stub.Fail=$true
$sample=Get-StudioGpuTelemetry $nv @($nv)
Expect-Gpu ($null -eq $sample.Gpu -and $null -eq $sample.TempC -and $null -eq $sample.GpuSource -and
    $null -eq $sample.TempSource) 'Provider failures produce unknowns and no diagnostics leakage'
Initialize-StudioWddm
Initialize-StudioWddm
Expect-Gpu ($null -ne ('StationDesk.GpuProbe' -as [type])) 'Compile the native bridge once per process'
