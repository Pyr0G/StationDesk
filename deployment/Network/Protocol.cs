// Windows PowerShell WinPE includes .NET Framework. Keep the receiver dependency-free.
using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace StationNet {
    internal static class Wire {
        // Both ends retire the oldest block at this depth and drain at each stage boundary.
        internal const int Flight = 4;
        internal const int Block = 2 * 1024 * 1024, Payload = 1360;
        internal const int Port = 47831, Beacon = Port + 1;
        // The only diagnostic is a 12 MiB warm-up followed by 2 GiB of uncapped multicast.
        // A zero result means qualification failed.
        internal const int SampleBlocks = 6, SustainedBlocks = 1024, SustainedSample = -2;
        internal static readonly IPAddress Group = IPAddress.Parse("239.192.18.15");
        internal static readonly RandomNumberGenerator Rng = RandomNumberGenerator.Create();
        internal static byte[] Key;

        internal static void Require(bool ok, string error) {
            if (!ok) throw new InvalidDataException(error);
        }
        internal static IPAddress Address(string input) {
            IPAddress ip = IPAddress.Parse(input);
            Require(ip.AddressFamily == AddressFamily.InterNetwork && ip.ToString() == input &&
                ip.GetAddressBytes()[0] > 0 && ip.GetAddressBytes()[0] < 224, "Expected a host IPv4 address.");
#if LOOPBACK_TEST
            Require(IPAddress.IsLoopback(ip), "Loopback tests only.");
#else
            Require(!IPAddress.IsLoopback(ip), "Choose a wired IPv4 address.");
#endif
            return ip;
        }
        internal static string Seat(string name) {
            Require(Regex.IsMatch(name, @"\APC-(0[1-9]|1[0-5])\z"), "Use PC-01 through PC-15.");
            return name;
        }
        internal static bool Auto(string mode) {
            Require(mode == "auto" || mode == "tcp", "Transport must be auto or tcp.");
            return mode == "auto";
        }
        internal static byte[] Random(int size) {
            byte[] data = new byte[size]; Rng.GetBytes(data); return data;
        }
        internal static byte[] Join(params byte[][] arrays) {
            using (var stream = new MemoryStream()) {
                foreach (var a in arrays) stream.Write(a, 0, a.Length);
                return stream.ToArray();
            }
        }
        internal static byte[] Mac(byte[] key, byte[] bytes) {
            using (var hash = new HMACSHA256(key)) return hash.ComputeHash(bytes);
        }
        internal static byte[] Derive(string purpose, byte[] context) {
            return Mac(Key, Join(Encoding.ASCII.GetBytes("StationNet/1/" + purpose + "/"), context));
        }
        internal static bool Same(byte[] a, byte[] b) {
            if (a.Length != b.Length) return false;
            int diff = 0;
            for (int i = 0; i < a.Length; ++i) diff |= a[i] ^ b[i];
            return diff == 0;
        }
        internal static byte[] Read(Stream stream, int count) {
            byte[] result = new byte[count];
            for (int at = 0; at < count;) {
                int n = stream.Read(result, at, count - at);
                if (n == 0) throw new EndOfStreamException("Connection closed.");
                at += n;
            }
            return result;
        }
        // Every block has a fresh IV. A separate HMAC authenticates the IV,
        // ordered ciphertext and block number before any decryption.
        internal static byte[] Crypt(byte[] transfer, byte[] iv, byte[] data, bool encrypt) {
            using (var aes = Aes.Create()) {
                aes.Mode = CipherMode.CBC;
                aes.Padding = PaddingMode.PKCS7;
                aes.Key = Derive("encryption", transfer);
                aes.IV = iv;
                using (var op = encrypt ? aes.CreateEncryptor() : aes.CreateDecryptor())
                    return op.TransformFinalBlock(data, 0, data.Length);
            }
        }
        internal static byte[] Tag(byte[] transfer, int number, byte[] iv, byte[] data) {
            byte[] key = Derive("integrity", Join(transfer, BitConverter.GetBytes(number), iv));
            return Mac(key, data);
        }
        internal static double MeanMs(long ticks, int blocks) {
            return ticks * 1000.0 / Stopwatch.Frequency / blocks;
        }

        // Exactly five integer microsecond averages, never untrusted text on the Server.
        internal static byte[] ReceiverProfile(int blocks, long receive, long repair, long verify, long decrypt, long wait) {
            return Join(Usec(receive, blocks), Usec(repair, blocks), Usec(verify, blocks),
                        Usec(decrypt, blocks), Usec(wait, blocks));
        }
        static byte[] Usec(long ticks, int blocks) {
            return BitConverter.GetBytes(checked((int)Math.Round(MeanMs(ticks, blocks) * 1000)));
        }
        internal static void ShowReceiverProfile(string seat, byte[] values) {
            var ms = new double[5];
            for (int i = 0; i < ms.Length; i++) {
                int us = BitConverter.ToInt32(values, i * 4);
                Require(us >= 0, "Invalid profile timing.");
                ms[i] = us / 1000.0;
            }
            Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
                "Profile {0} ms/block | receive {1:F2} | end+repair {2:F2} | verify {3:F2} | decrypt {4:F2} | worker wait {5:F2}",
                seat, ms[0], ms[1], ms[2], ms[3], ms[4]));
        }
        internal static int Count(int length) { return (length + Payload - 1) / Payload; }
        internal static int Plain(long offset) { return (int)Math.Min(Block, Release.Size - offset); }
        internal static int Piece(int length, int i) { return Math.Min(Payload, length - i * Payload); }
        internal static bool Missing(byte[] mask, int i) { return (mask[i / 8] & (1 << (i % 8))) != 0; }

        internal static bool Verify(FileStream file, string label) {
            if (file.Length != Release.Size) return false;
            file.Position = 0;
            using (var sha = SHA256.Create()) {
                var buffer = new byte[4 * 1024 * 1024];
                int n, shown = -1;
                while ((n = file.Read(buffer, 0, buffer.Length)) != 0) {
                    sha.TransformBlock(buffer, 0, n, buffer, 0);
                    int percent = (int)(file.Position * 100 / file.Length);
                    if (percent / 5 != shown) {
                        shown = percent / 5;
                        Console.WriteLine("{0} SHA-256 {1}%", label, percent);
                    }
                }
                sha.TransformFinalBlock(buffer, 0, 0);
                file.Position = 0;
                return BitConverter.ToString(sha.Hash).Replace("-", "") == Release.Sha;
            }
        }
    }

    // TCP carries only a small, authenticated state machine plus encrypted
    // image bytes. Paths, scripts and passwords are never accepted from a peer.
    internal enum Op : byte { Hello = 1, Probe, Quality, Deny, Ready, Hold, Ack, Start, Block, Gaps, Retry, Verified,
                              WindowReady, WindowEnd, SampleRate, SampleResult, Deferred, BlockAck, Profile }
    internal enum Request : byte { Check = 0, Join = 1, Reserve = 2, MulticastTest = 3 }
    internal enum RetryReason : byte { Loss = 1, Socket, Integrity }

    internal sealed class Link : IDisposable {
        internal readonly NetworkStream IO;
        readonly TcpClient socket;
        readonly byte[] sendKey, readKey;
        int sent, received;
        internal string Name;
        internal bool Multi;
        internal long Repairs;
        internal int Retries;
        const int LossHorizon = 128;
        int lossStart = -LossHorizon, lastEmpty = -LossHorizon;

        // Both endpoints make the same decision in commit order. When the first
        // reject is committed, up to Flight-1 more UDP windows are already on
        // the wire. Give a partial-loss burst one bounded chance to recover.
        // Never slide the start on each loss or persistent loss could run forever.
        internal bool ContinueMulticast(int block, RetryReason reason, bool empty) {
            if (reason != RetryReason.Loss) return false;
            if (empty) {
                if (block - lastEmpty < LossHorizon) return false;
                lastEmpty = block;
            }
            if (block - lossStart >= LossHorizon) lossStart = block;
            return block - lossStart < Wire.Flight;
        }

        internal Action<int> SampleProgress(int blocks, Stopwatch clock) {
            if (blocks != Wire.SustainedBlocks) return null;
            const long MiB = 1024L * 1024, interval = 128 * MiB;
            long completed = 0, total = (long)blocks * Wire.Block;
            double previous = 0;
            return length => {
                completed += length;
                if (completed % interval != 0) return;
                double seconds = clock.Elapsed.TotalSeconds;
                Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
                    "RAM {0}/{1} MiB | {2:F1} Mbps interval | {3:F1} Mbps average | repairs {4} | rejected {5}",
                    completed / MiB, total / MiB, interval * 8.0 / 1000000 / Math.Max(seconds - previous, .001),
                    completed * 8.0 / 1000000 / Math.Max(seconds, .001), Repairs, Retries));
                previous = seconds;
            };
        }
        internal bool SamplePassed(int blocks, double seconds) {
            long bytes = (long)blocks * Wire.Block;
            double effective = (blocks - Retries) * (double)Wire.Block * 8.0 / 1000000 / Math.Max(seconds, .001);
            long total = (long)blocks * Wire.Count(Wire.Block + 16);
            bool pass = Multi && Retries == 0 && Repairs * 1000 <= total;
            Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
                "Uncapped | {0} MiB | {1:F1} Mbps effective | repairs {2}/{3} | rejected {4} | {5}",
                bytes / (1024 * 1024), effective,
                Repairs, total, Retries, pass ? "OK" : "FAIL"));
            return pass;
        }

        internal Link(TcpClient client, bool sender) {
            socket = client;
            client.NoDelay = true;
            IO = client.GetStream();
            // In a 15-seat lobby, earlier peers can each need a full UDP probe timeout.
            Timeout(sender ? 8000 : 60000);
            byte[] first, second;
            if (sender) {
                first = Wire.Random(32); IO.Write(first, 0, 32);
                second = Wire.Read(IO, 32);
            } else {
                first = Wire.Read(IO, 32);
                second = Wire.Random(32); IO.Write(second, 0, 32);
            }
            // Reject older protocols before preflight or reservation. Both sides must agree on ACK order.
            // Reject mixed media before link checks, seat reservation or disk preparation.
            var context = Wire.Join(Encoding.ASCII.GetBytes("StationNet/4/flight-" + Wire.Flight.ToString(CultureInfo.InvariantCulture)),
                BitConverter.GetBytes(Release.Size), Encoding.ASCII.GetBytes(Release.Sha), first, second);
            sendKey = Wire.Derive(sender ? "server" : "client", context);
            readKey = Wire.Derive(sender ? "client" : "server", context);
        }
        internal void Timeout(int ms) { IO.ReadTimeout = IO.WriteTimeout = ms; }
        internal void Send(Op command, params byte[] body) {
            byte[] data = Wire.Join(BitConverter.GetBytes(sent++), new byte[] { (byte)command },
                                    BitConverter.GetBytes(body.Length), body);
            var frame = Wire.Join(data, Wire.Mac(sendKey, data));
            IO.Write(frame, 0, frame.Length);
        }
        internal Op Read(out byte[] data) {
            byte[] header = Wire.Read(IO, 9);
            int length = BitConverter.ToInt32(header, 5);
            Wire.Require(length >= 0 && length <= 512, "Invalid frame size.");
            data = Wire.Read(IO, length);
            var tag = Wire.Read(IO, 32);
            Wire.Require(Wire.Same(tag, Wire.Mac(readKey, Wire.Join(header, data))) &&
                         BitConverter.ToInt32(header, 0) == received++, "Session key or message authentication failed.");
            var op = (Op)header[4];
            Wire.Require(op != Op.Deny, "Seat unavailable. Check the sender list and duplicate seats.");
            return op;
        }
        internal byte[] Expect(Op command, int length) {
            byte[] data;
            Wire.Require(Read(out data) == command && data.Length == length, "Unexpected transfer state.");
            return data;
        }
        public void Dispose() { socket.Close(); }
    }
}
