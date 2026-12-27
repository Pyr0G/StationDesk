#Requires -Version 5.1
# HWiNFO Shared Memory Interface v2, dwVersion 2 (7.33+).
# https://hwinfo.com/forum/threads/shared-memory-interface-v2.1032/
# Observe an existing export only. Never start, configure or renew the provider.

function Read-StudioHWiNFOMap4([IO.MemoryMappedFiles.MemoryMappedFile]$Map,[long]$Now) {
    $read=[IO.MemoryMappedFiles.MemoryMappedFileAccess]::Read
    $header=[byte[]]::new(48)
    $view=$Map.CreateViewStream(0,$header.Length,$read)
    try {
        if ($view.Read($header,0,$header.Length) -ne $header.Length) {return}
    } finally {$view.Dispose()}

    # Packed little-endian header. Check counts and strides before arithmetic
    # or allocation. The mapping can be much larger than its populated region.
    if ([BitConverter]::ToUInt32($header,0) -ne 0x53695748 -or [BitConverter]::ToUInt32($header,4) -ne 2) {return}
    $poll=[BitConverter]::ToInt64($header,12)
    if ($poll -lt ($Now-15) -or $poll -gt ($Now+2)) {return}
    $sensorStart=[BitConverter]::ToUInt32($header,20)
    $sensorSize=[BitConverter]::ToUInt32($header,24)
    $sensorCount=[BitConverter]::ToUInt32($header,28)
    $start=[BitConverter]::ToUInt32($header,32)
    $size=[BitConverter]::ToUInt32($header,36)
    $count=[BitConverter]::ToUInt32($header,40)
    if ($sensorStart -lt 48 -or $sensorStart -gt 4MB -or $sensorSize -lt 392 -or $sensorSize -gt 1024 -or
        $sensorCount -lt 1 -or $sensorCount -gt 512 -or $start -lt ($sensorStart+$sensorCount*$sensorSize) -or
        $start -gt 4MB -or $size -lt 460 -or $size -gt 1024 -or $count -lt 1 -or $count -gt 8192) {return}
    $length=$start+$count*$size
    if ($length -gt 4MB) {return}

    # Require two identical copies and an unchanged header. Discard a sample
    # that crosses a provider update without taking a lock on the writer.
    $buffer=[byte[]]::new($length)
    $again=[byte[]]::new($length)
    $view=$Map.CreateViewStream(0,$length,$read)
    try {
        if ($view.Read($buffer,0,$length) -ne $length) {return}
        $view.Position=0
        if ($view.Read($again,0,$length) -ne $length) {return}
    } finally {$view.Dispose()}
    if (![Linq.Enumerable]::SequenceEqual($buffer,$again)) {return}
    for ($i=0;$i -lt $header.Length;$i++) {if ($header[$i] -ne $buffer[$i]) {return}}

    # Use original group and reading labels. User labels can be renamed.
    $cpuGroups=@{}
    $gpuGroups=@()
    for ($i=0;$i -lt $sensorCount;$i++) {
        $name=[Text.Encoding]::ASCII.GetString($buffer,($sensorStart+$i*$sensorSize+8),128).Split([char]0)[0]
        if ($name -match '^CPU \[#\d+\]:\s+(Intel|AMD)\b') {$cpuGroups[$i]=$true}
        if ($name -match '^GPU \[#\d+\]:') {$gpuGroups+=$i}
    }
    $cpu=$null
    $temp=$null
    $load=$null
    $gpuTemps=0
    $gpuLoads=0
    for ($i=0;$i -lt $count;$i++) {
        $pos=$start+$i*$size
        $type=[BitConverter]::ToUInt32($buffer,$pos)
        if ($type -ne 1 -and $type -ne 7) {continue}
        $index=[BitConverter]::ToUInt32($buffer,($pos+4))
        if ($index -ge $sensorCount) {return}
        $isCpu=$cpuGroups.ContainsKey([int]$index)
        if (!$isCpu -and ($gpuGroups.Count -ne 1 -or $index -ne $gpuGroups[0])) {continue}
        $label=[Text.Encoding]::ASCII.GetString($buffer,($pos+12),128).Split([char]0)[0]
        # Count labels even if one of two matching readings has no value.
        $isTemp=!$isCpu -and $type -eq 1 -and $label -match '^GPU (Global )?Temperature\z'
        $isLoad=!$isCpu -and $type -eq 7 -and $label -eq 'GPU Core Load'
        if ($isTemp) {$gpuTemps++}
        elseif ($isLoad) {$gpuLoads++}
        elseif (!$isCpu -or $type -ne 1 -or $label -notmatch '^CPU (Package|Die \(average\)|\(Tctl/Tdie\)|\(Tdie\))\z') {continue}
        $value=[BitConverter]::ToDouble($buffer,($pos+284))
        if ([double]::IsNaN($value) -or [double]::IsInfinity($value)) {continue}
        $unit=[Text.Encoding]::UTF8.GetString($buffer,($pos+444),16).Split([char]0)[0]
        if (!$unit) {$unit=[Text.Encoding]::GetEncoding(28591).GetString($buffer,($pos+268),16).Split([char]0)[0]}
        if ($isLoad) {
            if ($unit -ceq '%' -and $value -ge 0 -and $value -le 100) {$load=$value}
        } elseif ($unit -cmatch '^(?:\u00B0?C|\u2103)\z' -and $value -ge 1) {
            if ($isCpu -and $value -le 130 -and ($null -eq $cpu -or $value -gt $cpu)) {$cpu=$value}
            if ($isTemp -and $value -le 150) {$temp=$value}
        }
    }
    if ($gpuTemps -ne 1) {$temp=$null}
    if ($gpuLoads -ne 1) {$load=$null}
    if ($null -eq $cpu -and $null -eq $temp -and $null -eq $load) {return}
    $result=[pscustomobject]@{CpuTempC=$null;TempC=$null;Gpu=$null}
    if ($null -ne $cpu) {$result.CpuTempC=[math]::Round($cpu,1)}
    if ($null -ne $temp) {$result.TempC=[math]::Round($temp,1)}
    if ($null -ne $load) {$result.Gpu=[math]::Round($load,1)}
    return $result
}

function Get-StudioHWiNFOMemory {
    $map=$null
    try {
        $map=[IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting('Global\HWiNFO_SENS_SM2',
            [IO.MemoryMappedFiles.MemoryMappedFileRights]::Read)
        Read-StudioHWiNFOMap4 $map ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
    } catch {
        # Absent, expired, inaccessible and incomplete exports are unavailable.
        return
    } finally {if ($null -ne $map) {$map.Dispose()}}
}
