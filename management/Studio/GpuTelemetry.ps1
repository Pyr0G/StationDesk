#Requires -Version 5.1
# Read-only, local GPU measurements. Keep the display controller for refresh checks
# even when a different PCI adapter is the preferred renderer on a hybrid system.
function Get-StudioGpuId($Card) {
    if ($Card -and $Card.PSObject.Properties['PNPDeviceID'] -and
        $Card.PNPDeviceID -match '^PCI\\VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})(?:&|\\|$)') {
        # nvidia-smi's pci.device_id packs the device in the high word.
        return ($Matches[2]+$Matches[1]).ToUpperInvariant()
    }
}

function Select-StudioGpuCard($Cards,$Display) {
    $available=@($Cards | Where-Object {!$_.ConfigManagerErrorCode -and (Get-StudioGpuId $_)})
    $preferred=@($available | Where-Object {(Get-StudioGpuId $_).EndsWith('10DE')})
    if (!$preferred.Count) {
        # "Intel Arc Graphics" can also be integrated. Prefer a discrete model only.
        $preferred=@($available | Where-Object {$_.Name -match '\bArc\b.*\b[AB][0-9]{3}|\bRadeon\b.*\bRX\s*[0-9]'})
    }
    if ($preferred.Count -eq 1) {return $preferred[0]}
    if (!$preferred.Count) {$preferred=$available}
    if (!$preferred.Count -or $Display -in $preferred) {return $Display}
    return $preferred[0]
}

function Get-StudioNvidiaTool {
    # Never resolve an executable via PATH, a user profile or the working directory.
    foreach ($path in ([IO.Path]::Combine([Environment]::SystemDirectory,'nvidia-smi.exe')),
            'C:\Program Files\NVIDIA Corporation\NVSMI\nvidia-smi.exe') {
        try {
            if (!(Test-StudioSensorPath $path)) {continue}
            $info=[Diagnostics.FileVersionInfo]::GetVersionInfo($path)
            if ($info.CompanyName -ine 'NVIDIA Corporation' -or
                "$($info.ProductName) $($info.FileDescription)" -notmatch '\bNVIDIA-SMI\b') {continue}
            $sig=Get-AuthenticodeSignature -LiteralPath $path -ErrorAction Stop
            if ($sig.Status -eq 'Valid' -and $sig.SignerCertificate -and
                $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -in
                'NVIDIA Corporation','Microsoft Windows Hardware Compatibility Publisher') {return $path}
        } catch {}
    }
}

function Read-StudioNvidiaSmi {
    $exe=Get-StudioNvidiaTool
    if (!$exe) {return}
    $p=[Diagnostics.Process]::new()
    try {
        $p.StartInfo.FileName=$exe
        $p.StartInfo.WorkingDirectory=[IO.Path]::GetDirectoryName($exe)
        $p.StartInfo.Arguments='--query-gpu=pci.device_id,utilization.gpu,temperature.gpu --format=csv,noheader,nounits'
        $p.StartInfo.UseShellExecute=$false
        $p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true
        $p.StartInfo.RedirectStandardError=$true
        if (!$p.Start()) {return}
        $data=$p.StandardOutput.ReadToEndAsync()
        $null=$p.StandardError.ReadToEndAsync()
        if (!$p.WaitForExit(1500)) {$p.Kill();return}
        if ($p.ExitCode -eq 0 -and $data.Wait(100) -and $data.Result.Length -le 4096) {return $data.Result}
    } finally {$p.Dispose()}
}

function Convert-StudioNvidiaSmi([string]$Text,[string]$DeviceId) {
    if (!$Text -or $Text.Length -gt 4096 -or $DeviceId -notmatch '^[0-9A-F]{4}10DE\z') {return}
    $rows=@($Text.Trim() -split '\r?\n' | Where-Object {$_ -match "^\s*0x$DeviceId\s*,"})
    if ($rows.Count -ne 1) {return}
    $fields=$rows[0].Split(',')
    if ($fields.Count -ne 3) {return}
    $r=[pscustomobject]@{Gpu=$null;TempC=$null}
    # New drivers can report fractional temperatures. N/A in either column
    # should leave the other measurement intact, including a genuine 0% load.
    foreach ($index in 1,2) {
        $field=$fields[$index].Trim()
        if ($field -notmatch '^[0-9]{1,3}(?:\.[0-9]{1,6})?\z') {continue}
        $value=[double]::Parse($field,[Globalization.CultureInfo]::InvariantCulture)
        if ($index -eq 1 -and $value -le 100) {$r.Gpu=[math]::Round($value,1)}
        if ($index -eq 2 -and $value -ge 1 -and $value -le 150) {$r.TempC=[math]::Round($value,1)}
    }
    return $r
}

function Initialize-StudioWddm {
    if ('StationDesk.GpuProbe' -as [type]) {return}
    # x64 D3DKMT structures from the Windows SDK d3dkmthk.h. No process queries,
    # performance counter localization, external driver or vendor DLL required.
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

namespace StationDesk {
    public static class GpuProbe {
        [StructLayout(LayoutKind.Sequential)] struct Adapter { public uint Handle, Low, High, Sources, Precise; }
        [StructLayout(LayoutKind.Sequential)] struct Enumeration { public uint Count; public IntPtr Entries; }
        [StructLayout(LayoutKind.Sequential)] struct Query { public uint Handle, Type; public IntPtr Data; public uint Size; }

        // D3DKMT_QUERYSTATISTICS, x64 only. Result is a union at offset 24.
        // QueryNode.NodeId follows it at 0x320. hProcess is always null.
        [StructLayout(LayoutKind.Explicit, Size=0x328)] struct Stats {
            [FieldOffset(0)] public uint Type;
            [FieldOffset(4)] public uint Low;
            [FieldOffset(8)] public uint High;
            [FieldOffset(24)] public long RunningTime;
            [FieldOffset(28)] public uint NodeCount;
            [FieldOffset(0x320)] public uint NodeId;
        }
        [DllImport("gdi32.dll")] static extern int D3DKMTEnumAdapters2(ref Enumeration list);
        [DllImport("gdi32.dll")] static extern int D3DKMTQueryAdapterInfo(ref Query query);
        [DllImport("gdi32.dll")] static extern int D3DKMTCloseAdapter(ref uint handle);
        [DllImport("gdi32.dll")] static extern int D3DKMTQueryStatistics(ref Stats query);

        const uint PhysicalCount=30, PhysicalIds=31, AdapterPerfData=62, NodeStats=5;

        static bool Read(uint handle, uint type, uint[] data) {
            var pin=GCHandle.Alloc(data, GCHandleType.Pinned);
            try {
                var query=new Query { Handle=handle, Type=type, Data=pin.AddrOfPinnedObject(), Size=(uint)data.Length*4 };
                return D3DKMTQueryAdapterInfo(ref query)==0;
            } finally { pin.Free(); }
        }

        static long[] Snapshot(Adapter a, uint count) {
            var times=new long[count];
            for (uint node=0; node<count; node++) {
                var s=new Stats { Type=NodeStats, Low=a.Low, High=a.High, NodeId=node };
                if (D3DKMTQueryStatistics(ref s)!=0 || s.RunningTime<0) return null;
                times[node]=s.RunningTime;
            }
            return times;
        }

        static double? Load(Adapter a) {
            var s=new Stats { Low=a.Low, High=a.High };
            if (D3DKMTQueryStatistics(ref s)!=0 || s.NodeCount==0 || s.NodeCount>128) return null;
            var first=Snapshot(a,s.NodeCount);
            if (first==null) return null;
            var watch=Stopwatch.StartNew();
            Thread.Sleep(250);
            var last=Snapshot(a,s.NodeCount);
            long elapsed=watch.Elapsed.Ticks;
            if (last==null || elapsed<=0) return null;
            // Each global node timer uses 100 ns ticks. Take the busiest engine,
            // since multiple engines can be working in parallel.
            long busiest=0;
            for (int i=0; i<first.Length; i++) {
                if (last[i]<first[i]) return null;
                busiest=Math.Max(busiest,last[i]-first[i]);
            }
            return Math.Round(Math.Min(100.0,busiest*100.0/elapsed),1);
        }

        public sealed class Reading { public double? Gpu; public double? TempC; }
        public static Reading Sample(uint deviceId, bool needLoad) {
            if (IntPtr.Size!=8) return null;
            var list=new Adapter[16];
            var pin=GCHandle.Alloc(list, GCHandleType.Pinned);
            try {
                var e=new Enumeration { Count=(uint)list.Length, Entries=pin.AddrOfPinnedObject() };
                if (D3DKMTEnumAdapters2(ref e)!=0) return null;
                try {
                    var selected=new Adapter();
                    for (int i=0; i<e.Count; i++) {
                        var adapter=list[i];
                        var count=new uint[1];
                        var ids=new uint[7]; // PhysicalAdapterIndex=0, VendorID, DeviceID, ...
                        if (!Read(adapter.Handle,PhysicalCount,count) || count[0]!=1 ||
                            !Read(adapter.Handle,PhysicalIds,ids) || ids[1]!=(deviceId & 0xffff) || ids[2]!=(deviceId>>16)) continue;
                        if (selected.Handle!=0) return null;
                        selected=adapter;
                    }
                    if (selected.Handle==0) return null;
                    var r=new Reading();
                    var perf=new uint[16]; // D3DKMT_ADAPTER_PERFDATA.Temperature at byte 56, in tenths of a degree C.
                    if (Read(selected.Handle,AdapterPerfData,perf) && perf[14]>=10 && perf[14]<=1500)
                        r.TempC=perf[14]/10.0;
                    if (needLoad) r.Gpu=Load(selected);
                    return r;
                } finally {
                    foreach (var adapter in list) {
                        uint h=adapter.Handle;
                        if (h!=0) D3DKMTCloseAdapter(ref h);
                    }
                }
            } finally { pin.Free(); }
        }
    }
}
'@
}

function Get-StudioWddmReading([string]$DeviceId,[bool]$NeedLoad) {
    if (![Environment]::Is64BitProcess) {return}
    Initialize-StudioWddm
    return [StationDesk.GpuProbe]::Sample([Convert]::ToUInt32($DeviceId,16),$NeedLoad)
}

function Get-StudioGpuTelemetry($Card,$Cards) {
    $r=[pscustomobject]@{Gpu=$null;TempC=$null;GpuSource=$null;TempSource=$null}
    $id=Get-StudioGpuId $Card
    # Identical devices cannot be distinguished reliably using PCI model IDs.
    if (!$id -or $Card.ConfigManagerErrorCode -or @($Cards | Where-Object {(Get-StudioGpuId $_) -eq $id}).Count -ne 1) {return $r}
    if ($id.EndsWith('10DE')) {
        try {
            $smi=Convert-StudioNvidiaSmi (Read-StudioNvidiaSmi) $id
            if ($smi -and $null -ne $smi.Gpu) {$r.Gpu=$smi.Gpu;$r.GpuSource='NVIDIA SMI'}
            if ($smi -and $null -ne $smi.TempC) {$r.TempC=$smi.TempC;$r.TempSource='NVIDIA SMI'}
        } catch {}
    }
    if ($null -eq $r.Gpu -or $null -eq $r.TempC) {
        try {
            $sample=Get-StudioWddmReading $id ($null -eq $r.Gpu)
            if ($sample -and $null -ne $sample.Gpu -and $null -eq $r.Gpu) {
                $r.Gpu=$sample.Gpu;$r.GpuSource='Windows GPU Engine'
            }
            if ($sample -and $null -ne $sample.TempC -and $null -eq $r.TempC) {
                $r.TempC=$sample.TempC;$r.TempSource='Windows WDDM'
            }
        } catch {}
    }
    return $r
}
