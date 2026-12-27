#Requires -Version 5.1
# One writer per protected automatic capture folder. The caller owns the source
# pipe and the worker lifetime. A dedicated thread drains stdout even when the
# PowerShell worker is waiting for PresentMon or processing a stop request.
function Start-FrameStream4([IO.Stream]$Source,[string]$Root) {
    if (!('StationDesk.FrameStream4' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace StationDesk {
    public static class FrameStream4 {
        const int ChunkBytes=64*1024*1024, MaxHeader=4096, MaxRow=16384, Block=32768;

        static bool CheckFile(string path) {
            FileAttributes attr;
            try { attr=File.GetAttributes(path); }
            catch (FileNotFoundException) { return false; }
            if ((attr & (FileAttributes.Directory | FileAttributes.ReparsePoint))!=0)
                throw new IOException("Unexpected automatic capture file.");
            return true;
        }

        static FileStream Rotate(string root) {
            for (var dir=new DirectoryInfo(root); dir!=null; dir=dir.Parent) {
                if (!dir.Exists || (dir.Attributes & FileAttributes.ReparsePoint)!=0)
                    throw new IOException("Unexpected automatic capture directory.");
            }
            string current=Path.Combine(root,"Current.csv"), previous=Path.Combine(root,"Previous.csv");
            // File.Replace fails with a live reader. Retire only the older
            // chunk, then rename Current. Readers grant FileShare.Delete.
            bool old=CheckFile(previous);
            if (CheckFile(current)) {
                if (old) File.Delete(previous);
                File.Move(current,previous);
            }
            return new FileStream(current,FileMode.CreateNew,FileAccess.Write,FileShare.Read,Block);
        }

        static int CheckHeader(byte[] header) {
            string[] names=Encoding.UTF8.GetString(header).TrimStart('\ufeff').TrimEnd('\r','\n').Split(',');
            for (int i=0; i<names.Length; i++) names[i]=names[i].Trim('"');
            if (Array.IndexOf(names,"Application")<0 || Array.IndexOf(names,"ProcessID")<0 ||
                Array.IndexOf(names,"SwapChainAddress")<0 || Array.IndexOf(names,"CPUStartQPC")<0 ||
                (Array.IndexOf(names,"MsBetweenPresents")<0 && Array.IndexOf(names,"MsBetweenAppStart")<0 &&
                 Array.IndexOf(names,"FrameTime")<0)) throw new InvalidDataException("Invalid PresentMon header.");
            return names.Length-1;
        }

        static void Forward(Stream source, string root) {
            byte[] data=new byte[Block+MaxRow], header=null;
            int extra=0, expected=0, size=0;
            FileStream file=null;
            try {
                for (;;) {
                    int read=source.Read(data,extra,Block);
                    if (read==0) break; // A final incomplete record never reaches a reader.
                    int end=extra+read, start=0, nl;
                    while ((nl=Array.IndexOf(data,(byte)10,start,end-start))>=0) {
                        int offset=start, length=nl+1-offset;
                        start=nl+1;
                        if (length>(header==null ? MaxHeader : MaxRow))
                            throw new InvalidDataException("Oversized PresentMon record.");
                        if (length==1 || (length==2 && data[offset]==13)) continue;
                        int commas=0;
                        for (int i=offset; i<nl; i++) {
                            if (data[i]==44) commas++;
                            if (data[i]<32 && !(data[i]==13 && i==nl-1))
                                throw new InvalidDataException("Unexpected control byte in PresentMon output.");
                        }
                        if (header==null) {
                            header=new byte[length];
                            Buffer.BlockCopy(data,offset,header,0,length);
                            expected=CheckHeader(header);
                            continue;
                        }
                        if (commas!=expected) continue;
                        // Wait for a complete row before rotating the last good capture.
                        if (file==null || size+length>ChunkBytes) {
                            if (file!=null) file.Dispose();
                            file=Rotate(root);
                            file.Write(header,0,header.Length);
                            size=header.Length;
                        }
                        file.Write(data,offset,length);
                        size+=length;
                    }
                    if (file!=null) file.Flush();
                    extra=end-start;
                    if (extra>=(header==null ? MaxHeader : MaxRow))
                        throw new InvalidDataException("Unterminated PresentMon record.");
                    if (extra>0) Buffer.BlockCopy(data,start,data,0,extra);
                }
            } finally { if (file!=null) file.Dispose(); }
        }

        public static Task Start(Stream source, string root) {
            if (source==null || !source.CanRead || String.IsNullOrEmpty(root) || root.Length<4 ||
                root[1]!=':' || root[2]!='\\' || root.IndexOf(':',2)>=0 ||
                !String.Equals(Path.GetFullPath(root),root,StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Expected a readable stream and an absolute local capture directory.");
            return Task.Factory.StartNew(delegate { Forward(source,root); },
                CancellationToken.None,TaskCreationOptions.LongRunning,TaskScheduler.Default);
        }
    }
}
'@
    }
    return [StationDesk.FrameStream4]::Start($Source,$Root)
}
