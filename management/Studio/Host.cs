using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Windows.Forms;
using System.Runtime.Versioning;

[assembly: TargetFramework(".NETFramework,Version=v4.8")]
[assembly: AssemblyTitle("StationDesk")]
[assembly: AssemblyProduct("StationDesk")]
[assembly: AssemblyVersion("4.1.0.0")]
[assembly: AssemblyFileVersion("4.1.0.0")]

internal static class Host
{
#if SERVER
    static readonly string Role = "Server";
#else
    static readonly string Role = "Client";
#endif
    static string Hash(string path)
    {
        using (var stream = File.OpenRead(path))
        using (var sha = SHA256.Create())
            return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "");
    }

    static void CheckPath(string path)
    {
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("A linked file or folder cannot be used in a release.");
    }

    static void CheckRelease(string root)
    {
        for (var dir = new DirectoryInfo(root); dir != null; dir = dir.Parent)
            CheckPath(dir.FullName);
        string payload = Path.Combine(root, "Payload.sha256");
        string manifest = Path.Combine(root, "SHA256SUMS.txt");
        CheckPath(payload);
        CheckPath(manifest);
        if (new FileInfo(payload).Length > 262144 || new FileInfo(manifest).Length > 262144 ||
            Hash(payload) != Build.PayloadDigest) throw new InvalidDataException("Release manifest changed.");
        var expected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var listed = new HashSet<string>(StringComparer.Ordinal);
        foreach (string line in File.ReadAllLines(payload)) {
            string item = line.Substring(66);
            if (!expected.Add(item) || !listed.Add(line)) throw new InvalidDataException("Duplicate package entry.");
        }
        foreach (string item in new [] { "StationDesk." + Role + ".exe", "Install.exe", "Preview.exe", "Payload.sha256" })
            expected.Add(item);
        // Reject links before following any untrusted subdirectory. Only the image marker is external.
        var folders = new Queue<string>();
        var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (string item in expected)
            for (string parent = Path.GetDirectoryName(item); !String.IsNullOrEmpty(parent); parent = Path.GetDirectoryName(parent))
                paths.Add(parent);
        folders.Enqueue(root);
        while (folders.Count != 0) {
            foreach (string path in Directory.EnumerateFileSystemEntries(folders.Dequeue())) {
                CheckPath(path);
                string relative = path.Substring(root.Length);
                if (Directory.Exists(path)) {
                    if (!paths.Contains(relative)) throw new InvalidDataException("Unexpected application folder.");
                    folders.Enqueue(path);
                } else if (!expected.Contains(relative) && relative != "SHA256SUMS.txt" &&
                    !(Role == "Client" && relative == "ImageVersion.txt" && new FileInfo(path).Length <= 128))
                    throw new InvalidDataException("Unexpected file in installed release.");
            }
        }
        foreach (string line in File.ReadAllLines(manifest)) {
            if (line.Length < 67 || line.Substring(64, 2) != "  ")
                throw new InvalidDataException("Invalid package manifest.");
            string name = line.Substring(66);
            if (!expected.Remove(name) || Hash(Path.Combine(root, name)) != line.Substring(0, 64))
                throw new InvalidDataException("Check the installed release. Changed or unexpected file " + Path.GetFileName(name));
            listed.Remove(line);
        }
        if (expected.Count != 0 || listed.Count != 0) throw new InvalidDataException("Incomplete or inconsistent release.");
    }

    [STAThread]
    static int Main(string[] args)
    {
        try {
#if PREVIEW
            if (args.Length > 1 || (args.Length == 1 && args[0] != "--verify")) throw new ArgumentException("Use --verify or no arguments.");
            string option = args.Length == 0 ? "--preview" : "--verify";
#elif INSTALL
            if (args.Length > 1 || (args.Length == 1 && args[0] != "--repair" && args[0] != "--verify"))
                throw new ArgumentException("Use --verify, --repair or no arguments.");
            string option = args.Length == 0 ? "--install" : args[0];
#else
            string option = args.Length == 0 ? "" : args[0];
            if (args.Length > 1 || (option != "" && option != "--preview" && option != "--install" && option != "--verify" && option != "--repair"))
                throw new ArgumentException("Choose --preview, --verify, --install, --repair or no arguments.");
#endif
            string root = AppDomain.CurrentDomain.BaseDirectory;
            CheckRelease(root);
            if (option == "--verify") return 0;
            string engine = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            string entry = Path.Combine(root, "Studio", (option == "--install" || option == "--repair") ? "Install.ps1" : "App.ps1");
            var start = new ProcessStartInfo(engine,
                "-NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -WindowStyle Hidden -File \"" +
                entry + "\" -Role " + Role + (option == "--preview" ? " -Preview" : option == "--repair" ? " -Repair" : "")) {
                WorkingDirectory = root, UseShellExecute = false, CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden, RedirectStandardError = true
            };
            using (var child = Process.Start(start)) {
                var errors = child.StandardError.ReadToEndAsync();
                child.WaitForExit();
                if (child.ExitCode != 0) {
                    string message = errors.Result.Trim();
                    if (message.Length == 0) message = "Windows could not start StationDesk. Check release approval and Windows PowerShell availability.";
                    throw new ApplicationException(message.Substring(0, Math.Min(650, message.Length)));
                }
            }
            return 0;
        } catch (Exception ex) {
            if (args.Length == 1 && args[0] == "--verify") return 1;
            MessageBox.Show(ex.Message, "StationDesk " + Role, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
