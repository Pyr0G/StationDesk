// StationDesk Server packages only the sender. The operator's WinPE kit
// supplies pinned media metadata and key material as data only.
using System;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace StationNet {
    // The launcher extracts these values from a manifest-verified kit. The
    // WinPE receiver compiles its own copy of both values at kit creation.
    internal static class Release {
        internal static long Size { get; private set; }
        internal static string Sha { get; private set; }

        internal static void Bind(string length, string hash) {
            long bytes;
            if (!Regex.IsMatch(length, @"\A[1-9][0-9]{0,15}\z") ||
                !long.TryParse(length, NumberStyles.None, CultureInfo.InvariantCulture, out bytes) ||
                bytes > (long)int.MaxValue * Wire.Block || !Regex.IsMatch(hash, @"\A[0-9A-F]{64}\z"))
                throw new InvalidDataException("Invalid kit image identity.");
            Size = bytes;
            Sha = hash;
        }
    }

    internal static class StudioSender {
        static void CheckFile(string path, string name) {
            Wire.Require(Regex.IsMatch(path, @"\A[A-Za-z]:\\[^:]+\z") && Path.GetFullPath(path) == path &&
                String.Equals(Path.GetFileName(path), name, StringComparison.OrdinalIgnoreCase),
                "Choose the absolute local path to " + name + ".");
            var drive = new DriveInfo(Path.GetPathRoot(path));
            Wire.Require(drive.DriveType == DriveType.Fixed || drive.DriveType == DriveType.Removable,
                "Choose a local disk.");
            var file = new FileInfo(path);
            for (var dir = file.Directory; dir != null; dir = dir.Parent)
                Wire.Require((dir.Attributes & FileAttributes.ReparsePoint) == 0, "Linked paths are not supported.");
            Wire.Require(file.Exists && (file.Attributes & FileAttributes.ReparsePoint) == 0, "Check the selected " + name + ".");
        }

        static byte[] ReadKey(string path, string pin) {
            Wire.Require(Regex.IsMatch(pin, @"\A[0-9A-F]{64}\z"), "Invalid key digest.");
            CheckFile(path, "session.key");
            Wire.Require(String.Equals(Path.GetFileName(Path.GetDirectoryName(path)), "StationNet",
                StringComparison.OrdinalIgnoreCase), "Choose a StationNet kit.");
            using (var file = File.OpenRead(path))
            using (var sha = SHA256.Create()) {
                Wire.Require(file.Length == 32, "Invalid kit key.");
                byte[] key = Wire.Read(file, 32);
                Wire.Require(BitConverter.ToString(sha.ComputeHash(key)).Replace("-", "") == pin, "Kit key changed.");
                return key;
            }
        }

        static int Main(string[] args) {
            try {
                Wire.Require(BitConverter.IsLittleEndian && Environment.Is64BitProcess, "Use x64 Windows.");
                bool sample = args.Length == 8 && args[0] == "sample";
                Wire.Require(sample || (args.Length == 10 && args[0] == "serve"), "Start the sender from StationDesk Server.");
                Release.Bind(args[args.Length - 4], args[args.Length - 3]);
                string limit = args[args.Length - 5];
                Wire.Require(!sample || limit == "uncapped-2g", "Select the uncapped 2 GiB multicast test.");
                Wire.Key = ReadKey(args[args.Length - 2], args[args.Length - 1]);
                if (sample) return new Sender().Sample(Wire.Address(args[1]), Wire.Seat(args[2]));
                int? rate = limit == "uncapped" ? (int?)null
                    : int.Parse(limit, NumberStyles.None, CultureInfo.InvariantCulture);
                CheckFile(args[1], "Windows18.wim");
                return new Sender().Run(args[1], Wire.Address(args[2]), args[3], Wire.Auto(args[4]), rate);
            } catch (Exception ex) {
                Console.Error.WriteLine("STOP: " + ex.Message);
                return 1;
            }
        }
    }
}
