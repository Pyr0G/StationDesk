using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading.Tasks;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;

namespace StationNet {
    internal static class Receiver {
        internal static void Run(IPAddress server, IPAddress local, string seat, string path, bool auto, bool reserve,
                                 bool sampling = false) {
            Wire.Require(!sampling || (auto && path == null && !reserve), "Invalid RAM test request.");
            Request request = sampling ? Request.MulticastTest :
                reserve ? Request.Reserve : path == null ? Request.Check : Request.Join;
            if (path != null) {
                Wire.Require(!File.Exists(path) && !Directory.Exists(path), "Output already exists.");
#if !LOOPBACK_TEST
                Wire.Require(path == @"W:\StationDesk-Transfer\Windows18.wim" &&
                    Environment.GetEnvironmentVariable("SystemDrive") == "X:" &&
                    !File.GetAttributes(Path.GetDirectoryName(path)).HasFlag(FileAttributes.ReparsePoint),
                    "Receive only into the local WinPE staging directory.");
#endif
            }
            Multicast udp = null;
            try {
                if (auto) {
                    try { udp = new Multicast(local, Wire.Port); }
                    catch (SocketException) { Console.WriteLine("No multicast membership. Using TCP."); }
                }
                using (var socket = new TcpClient(new IPEndPoint(local, 0))) {
                    var connect = socket.BeginConnect(server, Wire.Port, null, null);
                    using (var ready = connect.AsyncWaitHandle)
                        if (!ready.WaitOne(6000)) throw new TimeoutException("Sender unavailable. Check IPv4 and TCP port.");
                    socket.EndConnect(connect);
                    using (var link = new Link(socket, false)) {
                        link.Send(Op.Hello, Wire.Join(Encoding.ASCII.GetBytes(seat),
                            new byte[] { (byte)request, (byte)(udp == null ? 0 : 1) }));
                        var probe = link.Expect(Op.Probe, 9);
                        int hits = 0;
                        if (probe[8] != 0 && udp != null) {
                            try { hits = udp.Measure(server, probe); }
                            catch (SocketException) { hits = 0; }
                        }
                        link.Send(Op.Quality, (byte)hits);
                        link.Multi = link.Expect(Op.Ready, 1)[0] == 1;
                        Wire.Require(!link.Multi || udp != null, "Invalid transport.");
                        if (!link.Multi && udp != null) { udp.Dispose(); udp = null; }
                        string result = probe[8] != 0 ? "Probe " + hits + "/" + Multicast.Samples : "Multicast probe skipped";
                        Console.WriteLine("{0} authenticated. {1}. Using {2}.",
                            seat, result, link.Multi ? "multicast + TCP repair" : "TCP unicast");
                        if (reserve) Console.WriteLine("Seat reserved for this IPv4 for 10 minutes during disk preparation.");
                        if (!sampling && path == null) return;
                        if (request == Request.MulticastTest) Wire.Require(link.Multi, "No multicast available for load test.");
                        if (!sampling) Console.WriteLine("Waiting for the other PCs. Keep WinPE running.");
                        link.Timeout(120000);
                        byte[] transfer;
                        Op command;
                        while ((command = link.Read(out transfer)) == Op.Hold) link.Send(Op.Ack);
                        Wire.Require(command == Op.Start && transfer.Length == 32, "Expected transfer start.");
                        if (sampling) Measure(link, udp, server, transfer);
                        else Download(link, udp, server, transfer, path);
                    }
                }
            } finally { if (udp != null) udp.Dispose(); }
        }

        static void Measure(Link link, Multicast udp, IPAddress server, byte[] transfer) {
            bool passed = Trial(link, udp, server, transfer, 0, Wire.SampleBlocks) &&
                          Trial(link, udp, server, transfer, Wire.SampleBlocks, Wire.SustainedBlocks);
            int result = BitConverter.ToInt32(link.Expect(Op.SampleResult, 4), 0);
            Wire.Require(result == (passed ? Wire.SustainedSample : 0), "RAM test result mismatch.");
            link.Send(Op.Ack);
            Wire.Require(passed, "Sustained multicast test failed.");
            Console.WriteLine("PASS RAM multicast uncapped. No image or disk access.");
        }

        static bool Trial(Link link, Multicast udp, IPAddress server, byte[] transfer, int first, int blocks) {
            byte[] info = link.Expect(Op.SampleRate, 8);
            Wire.Require(link.Multi && BitConverter.ToInt32(info, 0) == Wire.SustainedSample &&
                BitConverter.ToInt32(info, 4) == blocks, "Expected the uncapped 2 GiB multicast test.");
            link.Repairs = link.Retries = 0;
            var timer = Stopwatch.StartNew();
            new Pipeline(link, udp, server, transfer, null, link.SampleProgress(blocks, timer)).Run(first, blocks);
            return link.SamplePassed(blocks, timer.Elapsed.TotalSeconds);
        }

        // Workers only authenticate and decrypt their own buffers. The network
        // thread retains sole ownership of the socket, file and ordered replies.
        sealed class Incoming {
            internal readonly int Number, Length;
            internal readonly bool Multi;
            internal readonly byte[] IV, Tag;
            internal int Missing, Error;
            internal long VerifyTicks, DecryptTicks;
            internal Task<byte[]> Worker;

            internal Incoming(int number, int length, byte[] header) {
                Wire.Require(BitConverter.ToInt32(header, 1) == number, "Out-of-order block header.");
                Number = number;
                Length = length;
                Multi = header[0] == 1;
                IV = new byte[16];
                Tag = new byte[32];
                Buffer.BlockCopy(header, 5, IV, 0, 16);
                Buffer.BlockCopy(header, 21, Tag, 0, 32);
            }
            internal int Size { get { return (Length / 16 + 1) * 16; } }
            internal byte[] Open(byte[] transfer, byte[] cipher) {
                long start = Stopwatch.GetTimestamp();
                bool ok = Wire.Same(Tag, Wire.Tag(transfer, Number, IV, cipher));
                VerifyTicks += Stopwatch.GetTimestamp() - start;
                if (!ok) return null;
                start = Stopwatch.GetTimestamp();
                byte[] plain = Wire.Crypt(transfer, IV, cipher, false);
                DecryptTicks += Stopwatch.GetTimestamp() - start;
                Wire.Require(plain.Length == Length, "Incorrect block length.");
                return plain;
            }
        }

        sealed class Pipeline {
            readonly Link link;
            readonly Multicast udp;
            readonly IPAddress server;
            readonly byte[] transfer;
            readonly FileStream file;
            readonly Action<int> progress;
            long receive, repair, verify, decrypt, wait;
            bool Sampling { get { return file == null; } }

            internal Pipeline(Link link, Multicast udp, IPAddress server, byte[] transfer,
                              FileStream file, Action<int> progress) {
                this.link = link;
                this.udp = udp;
                this.server = server;
                this.transfer = transfer;
                this.file = file;
                this.progress = progress;
            }

            internal void Run(int first, int blocks) {
                var flight = new Queue<Incoming>(Wire.Flight);
                try {
                    for (int n = first; n < first + blocks; ++n) {
                        flight.Enqueue(Receive(n, Sampling ? Wire.Block : Wire.Plain((long)n * Wire.Block)));
                        if (flight.Count == Wire.Flight) Commit(flight.Dequeue());
                    }
                    while (flight.Count > 0) Commit(flight.Dequeue());
                } finally {
                    // A broken link must not leave verification tasks behind.
                    foreach (var b in flight) {
                        if (b.Worker == null) continue;
                        try { b.Worker.Wait(); }
                        catch (AggregateException ex) { Console.Error.WriteLine("Verification failed: " + ex.GetBaseException().Message); }
                    }
                }
                if (Sampling && blocks == Wire.SustainedBlocks) {
                    var values = Wire.ReceiverProfile(blocks, receive, repair, verify, decrypt, wait);
                    link.Send(Op.Profile, values);
                    Wire.ShowReceiverProfile("receiver", values);
                }
            }

            Incoming Receive(int number, int length) {
                long start = Stopwatch.GetTimestamp();
                byte[] header = link.Expect(Op.Block, 53);
                Wire.Require((header[0] == 0 && !Sampling) || (header[0] == 1 && link.Multi),
                    "Invalid transport change.");
                var block = new Incoming(number, length, header);
                link.Multi = block.Multi;
                byte[] cipher;
                if (block.Multi) {
                    cipher = new byte[block.Size];
                    byte[] gaps;
                    int count = Wire.Count(block.Size);
                    try { block.Missing = udp.Collect(link, server, block.IV, cipher, out gaps); }
                    catch (SocketException ex) { block.Missing = count; gaps = null; block.Error = ex.ErrorCode; }
                    receive += Stopwatch.GetTimestamp() - start;
                    start = Stopwatch.GetTimestamp();
                    link.Expect(Op.WindowEnd, 0);
                    if (block.Missing * 10 > count) {
                        // Request the whole block at commit, in original block order.
                        link.Send(Op.Deferred);
                        repair += Stopwatch.GetTimestamp() - start;
                        return block;
                    }
                    link.Send(Op.Gaps, gaps);
                    link.Repairs += block.Missing;
                    if (block.Missing != 0) {
                        for (int i = 0; i < count; ++i) {
                            if (!Wire.Missing(gaps, i)) continue;
                            int n = Wire.Piece(block.Size, i);
                            Buffer.BlockCopy(Wire.Read(link.IO, n), 0, cipher, i * Wire.Payload, n);
                        }
                    }
                    repair += Stopwatch.GetTimestamp() - start;
                } else {
                    cipher = Wire.Read(link.IO, block.Size);
                    receive += Stopwatch.GetTimestamp() - start;
                }
                block.Worker = Task.Run(() => block.Open(transfer, cipher));
                return block;
            }

            void Commit(Incoming block) {
                long start = Stopwatch.GetTimestamp();
                byte[] plain = block.Worker == null ? null : block.Worker.GetAwaiter().GetResult();
                wait += Stopwatch.GetTimestamp() - start;
                if (plain == null) {
                    Wire.Require(block.Multi, "Image block authentication failed.");
                    RetryReason reason = block.Worker != null ? RetryReason.Integrity :
                        block.Error != 0 ? RetryReason.Socket : RetryReason.Loss;
                    link.Retries++;
                    Console.WriteLine("UDP block {0}: {1}, missing {2}/{3}, socket error {4}.",
                        block.Number, reason, block.Missing, Wire.Count(block.Size), block.Error);
                    link.Send(Op.Retry, Wire.Join(BitConverter.GetBytes(block.Number), new byte[] { (byte)reason },
                        BitConverter.GetBytes(block.Missing), BitConverter.GetBytes(block.Error)));
                    if (!Sampling) {
                        if (link.Multi) {
                            link.Multi = link.ContinueMulticast(block.Number, reason, block.Missing == Wire.Count(block.Size));
                            if (!link.Multi) udp.Dispose();
                            Console.WriteLine(link.Multi ? "Repairing this block via TCP. Multicast remains active."
                                : "Switching to TCP unicast for this seat.");
                        } else Console.WriteLine("Repairing a queued block via TCP.");
                        plain = block.Open(transfer, Wire.Read(link.IO, block.Size));
                        Wire.Require(plain != null, "Image block authentication failed.");
                    }
                }
                verify += block.VerifyTicks;
                decrypt += block.DecryptTicks;
                if (plain != null) {
                    if (!Sampling) file.Write(plain, 0, plain.Length);
                    int ack = block.Number;
#if LOOPBACK_TEST
                    if (Environment.GetEnvironmentVariable("TEST_LOSS") == "wrong-ack" && ack == 0) ack++;
#endif
                    link.Send(Op.BlockAck, BitConverter.GetBytes(ack));
                }
                if (progress != null && (!Sampling || link.Retries == 0)) progress(block.Length);
            }
        }

        static void Download(Link link, Multicast udp, IPAddress server, byte[] transfer, string path) {
            string partial = path + ".partial";
            using (var file = new FileStream(partial, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.None,
                                             1024 * 1024, FileOptions.SequentialScan)) {
                int shown = -1;
                int blocks = checked((int)((Release.Size + Wire.Block - 1) / Wire.Block));
                new Pipeline(link, udp, server, transfer, file, length => {
                    int progress = (int)(file.Position * 100 / Release.Size);
                    if (progress != shown) Console.WriteLine("Received {0}% via {1}", shown = progress, link.Multi ? "multicast" : "TCP");
                }).Run(0, blocks);
#if LOOPBACK_TEST
                if (Environment.GetEnvironmentVariable("TEST_LOSS") == "disk") file.SetLength(file.Length - 1);
#endif
                file.Flush(true);
                Wire.Require(Wire.Verify(file, "Staged image"), "Local image SHA-256 mismatch. Stop.");
            }
            File.Move(partial, path);
            link.Send(Op.Verified);
            Console.WriteLine("PASS verified image.");
        }
    }
}
