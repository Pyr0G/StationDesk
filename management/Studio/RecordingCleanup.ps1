# Cleanup runs only in the enrolled Client's automatic sensor worker. No
# user-supplied paths. Validate the folder ACL before even listing candidates.
function Get-RecordingFolder4 {
    Initialize-HwInfoFolder4
    return 'C:\ProgramData\StationDesk\Sensors'
}
function Test-HwInfoRunning4 {
    # Query all sessions, including an elevated Sensors-only instance.
    return (@(Get-Process -ErrorAction Stop | Where-Object {$_.ProcessName -in 'HWiNFO64','HWiNFO32','HWiNFO'}).Count -gt 0)
}
function Initialize-RecordingCleanup4 {
    if ('StationDesk.RecordingCleanup4' -as [type]){return}
    # Check and dispose the same exclusively opened file. Closing a probe and
    # then deleting by name would race a new writer reusing that name.
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace StationDesk {
    public static class RecordingCleanup4 {
        [StructLayout(LayoutKind.Sequential)]
        struct FileInfo {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Creation,Access,Write;
            public uint Volume,LengthHigh,LengthLow,Links,IndexHigh,IndexLow;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
        static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr security,uint mode,uint flags,IntPtr template);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle h,out FileInfo info);
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool SetFileInformationByHandle(SafeFileHandle h,int cls,ref int disposition,uint size);
        static long Ticks(System.Runtime.InteropServices.ComTypes.FILETIME time) {
            return ((long)time.dwHighDateTime<<32)|(uint)time.dwLowDateTime;
        }
        public static bool RemoveExpired(string path,long cutoff) {
            // GENERIC_READ | DELETE, no sharing, OPEN_EXISTING, OPEN_REPARSE_POINT.
            using (var h=CreateFileW(path,0x80010000,0,IntPtr.Zero,3,0x00200000,IntPtr.Zero)) {
                if (h.IsInvalid) return false;
                FileInfo info;
                const FileAttributes skip=FileAttributes.ReadOnly|FileAttributes.ReparsePoint|
                    FileAttributes.Directory|FileAttributes.System|FileAttributes.Hidden|FileAttributes.Offline;
                if (!GetFileInformationByHandle(h,out info) || info.Links!=1 ||
                    ((FileAttributes)info.Attributes & skip)!=0 || Ticks(info.Write)<=0 ||
                    Ticks(info.Write)>=cutoff || Ticks(info.Creation)>=cutoff) return false;
                using (var file=new FileStream(h,FileAccess.Read)) {
                    byte[] data=new byte[65536];
                    int size=file.Read(data,0,data.Length);
                    int end=Array.IndexOf(data,(byte)10,0,size);
                    if (end<1) return false;
                    int rowEnd=Array.IndexOf(data,(byte)10,end+1,size-end-1);
                    if (rowEnd<=end+1) return false;
                    string header=Encoding.UTF8.GetString(data,0,end).TrimStart('\ufeff').Replace("\"","");
                    if (!(header.StartsWith("Date,Time,",StringComparison.Ordinal) ||
                          header.StartsWith("Date;Time;",StringComparison.Ordinal))) return false;
                    if (!Regex.IsMatch(header,@"[,;|]CPU (?:Package|\(Tctl/Tdie\)|\(Tdie\)|Die \(average\)) \[.?C\](?:[,;]|\r?$)")) return false;
                    string sample=Encoding.UTF8.GetString(data,end+1,rowEnd-end-1).Replace("\"","");
                    if (!Regex.IsMatch(sample,@"^\d{1,4}[./-]\d{1,2}[./-]\d{1,4}([,;])\d{1,2}:\d{1,2}:\d{1,2}(?:[.,]\d{1,7})?\1[^\r\n]*[0-9]")) return false;
                    int delete=1;
                    return SetFileInformationByHandle(h,4,ref delete,4); // FileDispositionInfo
                }
            }
        }
    }
}
'@ -ErrorAction Stop
}
function Invoke-RecordingCleanup4 {
    $ErrorActionPreference='Stop'
    $folder=Get-RecordingFolder4
    $cutoff=[datetime]::UtcNow.AddDays(-7)
    $removed=0
    $preserved=0
    # Never recurse or sweep arbitrary CSV files. Accept only the standard
    # file, numbered copies and dated HWiNFO exports in this directory.
    foreach ($f in [IO.DirectoryInfo]::new($folder).EnumerateFiles('HWiNFO*.csv')){
        if ($f.Name -notmatch '^HWiNFO(?:64)?(?: \([1-9][0-9]{0,4}\)|[ _-]20[0-9]{2}-?[0-9]{2}-?[0-9]{2}(?:[ _-][0-9]{2}-?[0-9]{2}-?[0-9]{2})?)?\.csv\z' -or
            ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.LastWriteTimeUtc -ge $cutoff -or $f.CreationTimeUtc -ge $cutoff){continue}
        try {
            if ($f.Name -in 'HWiNFO.csv','HWiNFO64.csv' -and (Test-HwInfoRunning4)){$preserved++;continue}
            Assert-StudioGamePath $f.FullName
            Initialize-RecordingCleanup4
            if ([StationDesk.RecordingCleanup4]::RemoveExpired($f.FullName,$cutoff.ToFileTimeUtc())){$removed++}
            else {$preserved++}
        } catch {$preserved++}
    }
    return @{Removed=$removed;Preserved=$preserved}
}
function Update-RecordingCleanup4([string]$Folder) {
    # A missing log folder or a locked CSV must never stop frame capture.
    $status=@{At=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds();Ok=$false;Removed=0;Preserved=0}
    try {
        $summary=Invoke-RecordingCleanup4
        $status.Removed=$summary.Removed
        $status.Preserved=$summary.Preserved
        $status.Ok=$true
    } catch {}
    try {
        $path="$Folder\hwinfo-cleanup.json"
        Write-StudioGameBytes $path ([Text.Encoding]::ASCII.GetBytes(($status|ConvertTo-Json -Compress))) -Replace:([IO.File]::Exists($path))
    } catch {}
}
