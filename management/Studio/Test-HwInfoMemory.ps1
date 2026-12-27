#Requires -Version 5.1
# Private synthetic maps only. Never open or change a real HWiNFO export.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\HwInfoMemory.ps1"

function Assert-MemoryReading4([bool]$Pass,[string]$Label) {
    if (!$Pass) {throw "FAIL $Label"}
    "PASS $Label"
}
function Set-MemoryReading4([byte[]]$Data,[int]$Row,[int]$Index,[int]$Type,[string]$Name,[string]$Unit,[double]$Value) {
    $pos=1536+$Row*460
    [Array]::Clear($Data,$pos,460)
    [BitConverter]::GetBytes($Type).CopyTo($Data,$pos)
    [BitConverter]::GetBytes($Index).CopyTo($Data,$pos+4)
    [Text.Encoding]::ASCII.GetBytes($Name).CopyTo($Data,$pos+12)
    [Text.Encoding]::ASCII.GetBytes('CPU Package').CopyTo($Data,$pos+140)
    [Text.Encoding]::GetEncoding(28591).GetBytes($Unit).CopyTo($Data,$pos+268)
    [BitConverter]::GetBytes($Value).CopyTo($Data,$pos+284)
    [BitConverter]::GetBytes([double]119).CopyTo($Data,$pos+300)
    [Text.Encoding]::UTF8.GetBytes($Unit).CopyTo($Data,$pos+444)
}
function New-MemoryFixture4 {
    $data=[byte[]]::new(1536+460*7)
    [Text.Encoding]::ASCII.GetBytes('HWiS').CopyTo($data,0)
    [BitConverter]::GetBytes(2).CopyTo($data,4)
    [BitConverter]::GetBytes(1).CopyTo($data,8)
    [BitConverter]::GetBytes(1800000000L).CopyTo($data,12)
    $fields=48,392,3,1536,460,7,2000
    for ($i=0;$i -lt $fields.Count;$i++) {[BitConverter]::GetBytes($fields[$i]).CopyTo($data,20+4*$i)}
    [Text.Encoding]::ASCII.GetBytes('CPU [#0]: Intel Core i7: DTS').CopyTo($data,56)
    [Text.Encoding]::ASCII.GetBytes('GPU [#0]: Intel Arc B570').CopyTo($data,448)
    [Text.Encoding]::ASCII.GetBytes('Motherboard').CopyTo($data,840)
    $deg=([char]176).ToString()+'C'
    Set-MemoryReading4 $data 0 0 1 'CPU Package' $deg 63.18
    Set-MemoryReading4 $data 1 1 1 'GPU Global Temperature' $deg 47.11
    Set-MemoryReading4 $data 2 1 7 'GPU Core Load' '%' 0
    Set-MemoryReading4 $data 3 2 1 'CPU Package' $deg 100
    Set-MemoryReading4 $data 4 0 1 'Core Max' $deg 102
    Set-MemoryReading4 $data 5 1 1 'GPU Hot Spot Temperature' $deg 107
    Set-MemoryReading4 $data 6 1 7 'GPU Memory Controller Load' '%' 88
    return ,$data
}
function Read-MemoryFixture4([byte[]]$Data,[long]$Now=1800000002L) {
    $name='Local\StationDeskTest-'+[guid]::NewGuid().ToString('N')
    $map=[IO.MemoryMappedFiles.MemoryMappedFile]::CreateNew($name,$Data.Length)
    try {
        $writer=$map.CreateViewStream()
        try {$writer.Write($Data,0,$Data.Length)} finally {$writer.Dispose()}
        $reader=[IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($name,[IO.MemoryMappedFiles.MemoryMappedFileRights]::Read)
        try {Read-StudioHWiNFOMap4 $reader $Now} finally {$reader.Dispose()}
    } finally {$map.Dispose()}
}

$data=New-MemoryFixture4
$sample=Read-MemoryFixture4 $data
Assert-MemoryReading4 ($sample.CpuTempC -eq 63.2 -and $sample.TempC -eq 47.1 -and $sample.Gpu -eq 0) 'Intel package, Arc global temperature and zero load'
Assert-MemoryReading4 (($sample.PSObject.Properties.Name -join ',') -ceq 'CpuTempC,TempC,Gpu') 'no raw sensor metadata'
Assert-MemoryReading4 ($null -eq (Read-MemoryFixture4 $data 1800000016) -and $null -eq (Read-MemoryFixture4 $data 1799999997)) 'expired and future polls'
Assert-MemoryReading4 ((Read-MemoryFixture4 $data 1800000015).CpuTempC -eq 63.2) 'freshness boundary'
[Text.Encoding]::ASCII.GetBytes('CPU [#0]: AMD Ryzen: Enhanced').CopyTo($data,56)
[Text.Encoding]::ASCII.GetBytes('GPU [#0]: NVIDIA GeForce').CopyTo($data,448)
Set-MemoryReading4 $data 0 0 1 'CPU (Tctl/Tdie)' 'C' 68.2
Set-MemoryReading4 $data 1 1 1 'GPU Temperature' 'C' 45.41
Set-MemoryReading4 $data 2 1 7 'GPU Core Load' '%' 93.83
Set-MemoryReading4 $data 4 0 1 'CPU Die (average)' 'C' 65
[Array]::Clear($data,1536+444,16)
$sample=Read-MemoryFixture4 $data
Assert-MemoryReading4 ($sample.CpuTempC -eq 68.2 -and $sample.TempC -eq 45.4 -and $sample.Gpu -eq 93.8) 'AMD package, ANSI unit fallback and NVIDIA readings'
Set-MemoryReading4 $data 5 1 1 'GPU Temperature' 'C' 55
$sample=Read-MemoryFixture4 $data
Assert-MemoryReading4 ($null -eq $sample.TempC -and $sample.Gpu -eq 93.8) 'ambiguous temperature leaves valid load intact'
Set-MemoryReading4 $data 5 1 1 'GPU Temperature' 'C' ([double]::NaN)
Set-MemoryReading4 $data 6 1 7 'GPU Core Load' '%' ([double]::PositiveInfinity)
$sample=Read-MemoryFixture4 $data
Assert-MemoryReading4 ($null -eq $sample.TempC -and $null -eq $sample.Gpu) 'duplicate measurements remain ambiguous when one value is unavailable'
Set-MemoryReading4 $data 5 1 1 'GPU Hot Spot Temperature' 'C' 66
Set-MemoryReading4 $data 6 1 7 'GPU Memory Controller Load' '%' 78
[Text.Encoding]::ASCII.GetBytes('GPU [#1]: Intel UHD').CopyTo($data,840)
$sample=Read-MemoryFixture4 $data
Assert-MemoryReading4 ($sample.CpuTempC -eq 68.2 -and $null -eq $sample.TempC -and $null -eq $sample.Gpu) 'multiple adapters never supply graphics readings'

$data=New-MemoryFixture4
Set-MemoryReading4 $data 0 0 1 'CPU Package' 'F' 82
Set-MemoryReading4 $data 1 1 1 'GPU Temperature' 'C' ([double]::NaN)
Set-MemoryReading4 $data 2 1 7 'GPU Core Load' '%' 101
Assert-MemoryReading4 ($null -eq (Read-MemoryFixture4 $data)) 'wrong units, NaN, excessive load and misleading labels'
Set-MemoryReading4 $data 0 0 1 'CPU Package' 'C' 131
Set-MemoryReading4 $data 1 1 1 'GPU Temperature' 'C' 0
Set-MemoryReading4 $data 2 1 1 'GPU Core Load' '%' 45
Assert-MemoryReading4 ($null -eq (Read-MemoryFixture4 $data)) 'temperature range and measurement type'
$data=New-MemoryFixture4
foreach ($change in @(@(0,0),@(4,1),@(20,47),@(24,391),@(28,-1),@(32,256),@(36,459),@(40,-1),@(32,4194304),@(1540,3))) {
    $bad=$data.Clone()
    [BitConverter]::GetBytes([int]$change[1]).CopyTo($bad,$change[0])
    if ($null -ne (Read-MemoryFixture4 $bad)) {throw "Unexpected sample from malformed field at $($change[0])"}
}
Assert-MemoryReading4 $true 'reject invalid signatures, unsupported versions, overlapping sections, invalid counts, strides, offsets and indexes'
