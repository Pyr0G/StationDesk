using System;
using System.IO;
using System.Globalization;

namespace StationNet {
    internal static class Program {
        static int Main(string[] args) {
            try {
                Wire.Require(BitConverter.IsLittleEndian && Environment.Is64BitProcess, "Use x64 Windows.");
                Wire.Key = File.ReadAllBytes(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "session.key"));
                Wire.Require(Wire.Key.Length == 32, "Invalid kit key.");
                if (args.Length == 2 && args[0] == "verify") {
                    using (var file = new FileStream(args[1], FileMode.Open, FileAccess.Read, FileShare.Read,
                                                     1024 * 1024, FileOptions.SequentialScan)) {
                        Wire.Require(Wire.Verify(file, "Source image"), "Source length or SHA-256 differs from release.");
                        Console.WriteLine("PASS verified source. No network activity.");
                    }
                    return 0;
                }
                if (args.Length == 6 && args[0] == "serve") {
                    return new Sender().Run(args[1], Wire.Address(args[2]), args[3], Wire.Auto(args[4]),
                        int.Parse(args[5], NumberStyles.None, CultureInfo.InvariantCulture));
                }
                if (args.Length == 4 && args[0] == "sample" && args[3] == "uncapped-2g") {
                    return new Sender().Sample(Wire.Address(args[1]), Wire.Seat(args[2]));
                }
                if (args.Length == 4 && args[0] == "measure") {
                    Receiver.Run(Wire.Address(args[1]), Wire.Address(args[2]), Wire.Seat(args[3]), null, true, false, true);
                } else if (args.Length == 2 && args[0] == "discover") {
                    Console.WriteLine(Multicast.Discover(Wire.Address(args[1])));
                } else if ((args.Length == 5 && (args[0] == "probe" || args[0] == "reserve")) ||
                           (args.Length == 6 && args[0] == "receive")) {
                    Receiver.Run(Wire.Address(args[1]), Wire.Address(args[2]), Wire.Seat(args[3]),
                                 args.Length == 6 ? args[4] : null, Wire.Auto(args[args.Length - 1]), args[0] == "reserve");
                } else throw new ArgumentException("Use Send.cmd on the laptop or Load.cmd in WinPE.");
                return 0;
            } catch (Exception ex) {
                Console.Error.WriteLine("STOP: " + ex.Message);
                return 1;
            }
        }
    }
}
