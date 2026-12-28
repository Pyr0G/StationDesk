using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace StationNet {
    internal sealed class Sender {
        readonly List<Link> peers = new List<Link>();
        readonly HashSet<string> expected = new HashSet<string>();
        // A successful preflight is advisory. Only the second handshake, after
        // local consent, holds a place during disk preparation.
        sealed class Reservation {
            internal IPAddress Address;
            internal readonly Stopwatch Age = Stopwatch.StartNew();
        }
        readonly Dictionary<string, Reservation> reserved = new Dictionary<string, Reservation>();
        Multicast udp;
        Pacer pacer;
        bool incomplete;
        bool sampling;

        // A separate one-seat lobby. It cannot reserve a disk, start a
        // deployment, or accept an image path. Use the actual UDP block path.
        internal int Sample(IPAddress local, string name) {
            sampling = true;
            pacer = new Pacer(0);
            expected.Add(name);
            try {
                udp = new Multicast(local, 0);
                Console.WriteLine("RAM-only multicast test, no image. Uncapped, 2048 MiB.");
                Lobby(local);
                Link peer = peers.Single();
                Wire.Require(peer.Multi, "Multicast probe did not qualify.");
                var transfer = Wire.Random(32);
                peer.Timeout(60000);
                peer.Send(Op.Start, transfer);
                bool passed = Trial(peer, transfer, 0, Wire.SampleBlocks) &&
                              Trial(peer, transfer, Wire.SampleBlocks, Wire.SustainedBlocks);
                peer.Send(Op.SampleResult, BitConverter.GetBytes(passed ? Wire.SustainedSample : 0));
                peer.Expect(Op.Ack, 0);
                Wire.Require(passed, "Sustained multicast test failed.");
                Console.WriteLine("PASS RAM multicast uncapped. No image sent.");
                return 0;
            } finally {
                if (udp != null) udp.Dispose();
                foreach (var link in peers) link.Dispose();
            }
        }

        bool Trial(Link peer, byte[] transfer, int first, int blocks) {
            peer.Repairs = peer.Retries = 0;
            var sample = Wire.Random(Wire.Block);
            peer.Send(Op.SampleRate, Wire.Join(BitConverter.GetBytes(Wire.SustainedSample), BitConverter.GetBytes(blocks)));
            var timer = Stopwatch.StartNew();
            SendBlocks(transfer, first, blocks, n => sample, peer.SampleProgress(blocks, timer));
            return peer.SamplePassed(blocks, timer.Elapsed.TotalSeconds);
        }

        internal int Run(string image, IPAddress local, string seats, bool auto, int? mbps) {
            // Only Studio's explicit uncapped choice passes null. Never interpret a typed 0 as permission.
            Wire.Require(mbps != 0, "Choose 20 to 900 Mbps.");
            pacer = new Pacer(mbps.GetValueOrDefault());
            foreach (string name in seats.Split(',')) Wire.Require(expected.Add(Wire.Seat(name)), "Duplicate requested seat.");
            using (var file = new FileStream(image, FileMode.Open, FileAccess.Read, FileShare.Read,
                                             1024 * 1024, FileOptions.SequentialScan)) {
                Wire.Require(Wire.Verify(file, "Source image"), "Source length or SHA-256 differs from release. Nothing sent.");
                Console.WriteLine("PASS verified source. Keep the drive connected.");
                try {
                    if (auto) {
                        try { udp = new Multicast(local, 0); }
                        catch (SocketException) { DisableUdp(); }
                    }
                    Lobby(local);
                    StreamImage(file);
                    CheckResults();
                    return incomplete ? 2 : 0;
                } finally {
                    if (udp != null) udp.Dispose();
                    foreach (var link in peers) link.Dispose();
                }
            }
        }
        void DisableUdp() {
            Console.WriteLine("UDP unavailable. Automatic TCP unicast for all seats.");
            if (udp != null) udp.Dispose();
            udp = null;
        }
        void Lobby(IPAddress local) {
            var listener = new TcpListener(local, Wire.Port);
            listener.Start(20);
            try {
                Console.WriteLine("READY {0}:{1} | {2} | waiting for {3}", local, Wire.Port,
                    udp == null ? "TCP only" : "Auto", string.Join(", ", expected));
                if (!sampling) Console.WriteLine(Console.IsInputRedirected
                    ? "Starts when all selected seats join."
                    : "Starts when all seats join. Press S to start with just the connected receivers.");
                var age = Stopwatch.StartNew();
                var next = Stopwatch.StartNew();
                while (true) {
                    if (sampling && age.Elapsed.TotalMinutes >= 20) throw new TimeoutException("RAM test timed out.");
                    foreach (var name in reserved.Where(r => r.Value.Age.Elapsed.TotalMinutes >= 10).Select(r => r.Key).ToArray()) {
                        Console.WriteLine("{0} reservation expired.", name);
                        reserved.Remove(name);
                    }
                    bool early = !sampling && peers.Count > 0 && !Console.IsInputRedirected && Console.KeyAvailable &&
                                 Console.ReadKey(true).Key == ConsoleKey.S;
                    if (early && reserved.Count > 0) {
                        Console.WriteLine("Waiting for reserved seats: {0}", string.Join(", ", reserved.Keys));
                        early = false;
                    }
                    if (peers.Count == expected.Count || early) {
                        Heartbeat();
                        if (peers.Count == expected.Count || (early && peers.Count > 0)) break;
                    }
                    if (next.ElapsedMilliseconds >= 1000) {
                        if (udp != null) {
                            try { udp.Announce(); }
                            catch (SocketException) { DisableUdp(); }
                        }
                        Heartbeat();
                        next.Restart();
                    }
                    if (listener.Pending()) Accept(listener.AcceptTcpClient());
                    else Thread.Sleep(20);
                }
                if (peers.Count < expected.Count) {
                    incomplete = true;
                    Console.WriteLine("Missing seats: {0}", string.Join(", ", expected.Except(peers.Select(p => p.Name))));
                }
            } finally { listener.Stop(); }
        }
        void Heartbeat() {
            foreach (var peer in peers.ToArray()) {
                try { peer.Send(Op.Hold); peer.Expect(Op.Ack, 0); }
                catch (Exception ex) {
                    Console.WriteLine("{0} left the queue: {1}", peer.Name, ex.Message);
                    peers.Remove(peer);
                    peer.Dispose();
                }
            }
        }
        void Accept(TcpClient client) {
            bool keep = false;
            try {
                var link = new Link(client, true);
                byte[] hello = link.Expect(Op.Hello, 7);
                link.Name = Wire.Seat(Encoding.ASCII.GetString(hello, 0, 5));
                Wire.Require(hello[5] <= (byte)Request.MulticastTest && hello[6] <= 1, "Invalid request.");
                Request request = (Request)hello[5];
                var address = ((IPEndPoint)client.Client.RemoteEndPoint).Address;
                Reservation claim;
                bool held = reserved.TryGetValue(link.Name, out claim);
                bool join = request == Request.Join;
                if (sampling != (request == Request.MulticastTest) ||
                    !expected.Contains(link.Name) || peers.Any(p => p.Name == link.Name) ||
                    (join ? !held || !claim.Address.Equals(address) : held)) {
                    link.Send(Op.Deny);
                    return;
                }
                bool probe = udp != null && hello[6] == 1;
                byte[] token = Wire.Random(8);
                link.Send(Op.Probe, Wire.Join(token, new byte[] { (byte)(probe ? 1 : 0) }));
                if (probe) {
                    try { udp.Test(token); }
                    catch (SocketException) { DisableUdp(); }
                }
                int hits = link.Expect(Op.Quality, 1)[0];
                link.Multi = udp != null && probe && hits >= 10 && hits <= Multicast.Samples;
                if (request == Request.Reserve) reserved.Add(link.Name, new Reservation { Address = address });
                link.Send(Op.Ready, (byte)(link.Multi ? 1 : 0));
                if (join || sampling) {
                    reserved.Remove(link.Name);
                    peers.Add(link);
                    keep = true;
                }
                Console.WriteLine("{0} {1} {2} via {3} ({4}/{5} joined)", link.Name,
                    client.Client.RemoteEndPoint, sampling ? "RAM TEST" : keep ? "JOINED" : request == Request.Reserve ? "RESERVED" : "link check only",
                    link.Multi ? "multicast" : "TCP", peers.Count, expected.Count);
            } catch (Exception ex) {
                Console.Error.WriteLine("Connection rejected: " + ex.Message);
            } finally { if (!keep) client.Close(); }
        }

        void Each(Action<Link> action) {
            foreach (var p in peers.ToArray()) {
                try { action(p); }
                catch (Exception ex) {
                    Console.Error.WriteLine("FAIL {0}: {1}", p.Name, ex.Message);
                    p.Dispose();
                    peers.Remove(p);
                    incomplete = true;
                }
            }
            Wire.Require(peers.Count != 0, "All receivers disconnected.");
        }
        void StreamImage(FileStream file) {
            var transfer = Wire.Random(32);
            Each(p => { p.Timeout(60000); p.Send(Op.Start, transfer); });
            int blocks = checked((int)((Release.Size + Wire.Block - 1) / Wire.Block));
            var meter = new TransferMeter();
            SendBlocks(transfer, 0, blocks, n => Wire.Read(file, Wire.Plain((long)n * Wire.Block)),
                length => meter.Acknowledge(length, peers));
        }

        // Measure useful image bytes once per block, even with multiple recipients.
        // Reads and transmission can be several blocks ahead of the last acknowledgment.
        sealed class TransferMeter {
            readonly Stopwatch timer = Stopwatch.StartNew();
            readonly Stopwatch total = Stopwatch.StartNew();
            int progress = -1;
            long acknowledged, previous;
            double bytesPerSecond;

            internal void Acknowledge(int length, List<Link> peers) {
                acknowledged += length;
                int percent = (int)(acknowledged * 100 / Release.Size);
                double seconds = timer.Elapsed.TotalSeconds;
                if (percent == progress && seconds < 2) return;
                if (percent == 100) {
                    bytesPerSecond = acknowledged / Math.Max(total.Elapsed.TotalSeconds, .000001);
                } else if (seconds >= 2) {
                    // Smooth about eight seconds of samples, accounting for variable ACK intervals.
                    double rate = (acknowledged - previous) / Math.Max(seconds, .000001);
                    bytesPerSecond = bytesPerSecond == 0 ? rate :
                        bytesPerSecond + (rate - bytesPerSecond) * (1 - Math.Exp(-seconds / 8));
                    previous = acknowledged;
                    timer.Restart();
                }
                progress = percent;
                string metrics = "";
                if (bytesPerSecond > 0) {
                    long left = (long)Math.Ceiling((Release.Size - acknowledged) / bytesPerSecond);
                    metrics = string.Format(CultureInfo.InvariantCulture, " | {0:F1} Mbps | ETA {1:00}:{2:00}:{3:00}",
                        bytesPerSecond * 8 / 1000000, left / 3600, left / 60 % 60, left % 60);
                }
                Console.WriteLine(string.Format(CultureInfo.InvariantCulture, "{0:HH:mm:ss} {1}% acknowledged | {2}{3}",
                    DateTime.Now, percent, string.Join("  ", peers.Select(p =>
                        p.Name + (p.Multi ? " UDP" : " TCP") + " repairs=" + p.Repairs + " retries=" + p.Retries)), metrics));
            }
        }

        sealed class PreparedBlock {
            internal readonly int Number, Length;
            internal readonly byte[] IV, Cipher, Tag;
            internal readonly long PrepTicks;
            // Keep the original route per seat. An earlier block can retire a seat
            // from multicast while several later UDP blocks are still outstanding.
            internal readonly HashSet<Link> MulticastSeats = new HashSet<Link>();
            internal readonly HashSet<Link> DeferredSeats = new HashSet<Link>();

            internal PreparedBlock(byte[] transfer, int number, byte[] data) {
                long start = Stopwatch.GetTimestamp();
                Number = number;
                Length = data.Length;
                IV = Wire.Random(16);
                Cipher = Wire.Crypt(transfer, IV, data, true);
                Tag = Wire.Tag(transfer, number, IV, Cipher);
                PrepTicks = Stopwatch.GetTimestamp() - start;
            }
        }

        // A single producer reads the file sequentially. The network thread owns
        // all link and pacer state. Only committed blocks advance the progress meter.
        void SendBlocks(byte[] transfer, int first, int count, Func<int, byte[]> read, Action<int> onAck) {
            var flight = new Queue<PreparedBlock>(Wire.Flight);
            Func<int, PreparedBlock> prepare = n => new PreparedBlock(transfer, n, read(n));
            var block = prepare(first);
            long prep = 0, stall = block.PrepTicks, send = 0, feedback = 0, ack = 0;
            int peak = 0;
            for (int number = first; number < first + count; ++number) {
                int next = number + 1;
                var pending = next < first + count ? Task.Run(() => prepare(next)) : null;
                try {
                    prep += block.PrepTicks;
                    long start = Stopwatch.GetTimestamp();
                    long payload = Transmit(block);
                    send += payload;
                    feedback += Stopwatch.GetTimestamp() - start - payload;
                    flight.Enqueue(block);
                    peak = Math.Max(peak, flight.Count);
                    if (flight.Count == Wire.Flight) ack += Commit(flight.Dequeue(), onAck);
                } finally {
                    // Drain any in-flight read before the caller can dispose the source.
                    if (pending != null) {
                        long start = Stopwatch.GetTimestamp();
                        block = pending.GetAwaiter().GetResult();
                        stall += Stopwatch.GetTimestamp() - start;
                    }
                }
            }
            while (flight.Count != 0) ack += Commit(flight.Dequeue(), onAck);
            if (sampling && count == Wire.SustainedBlocks) {
                var peer = peers.Single();
                byte[] stats = peer.Expect(Op.Profile, 20);
                Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
                    "Profile sender ms/block | peak {0} in flight | prepare {1:F2} | prep wait {2:F2} | payload {3:F2} | control+repair {4:F2} | commit {5:F2}",
                    peak, Wire.MeanMs(prep, count), Wire.MeanMs(stall, count), Wire.MeanMs(send, count),
                    Wire.MeanMs(feedback, count), Wire.MeanMs(ack, count)));
                Wire.ShowReceiverProfile(peer.Name, stats);
            }
        }

        // The sender receives Deferred immediately, up to three windows before
        // the ordered full-block retry. Slow the next UDP send at that point.
        // Leave the uncapped RAM benchmark and all TCP-only sends untouched.
        static readonly int[] StartRates = { 200, 400, 600, 800 };
        int recovery = -1;
        void PaceImage(int number) {
            int target = 0;
            if (recovery >= 0) {
                int step = recovery / Wire.Flight;
                if (step <= StartRates.Length) target = step == 0 ? 120 : StartRates[step - 1];
                else {
                    recovery = -1;
                    Console.WriteLine("Multicast recovery finished. Returning to the selected rate.");
                }
            } else if (number < StartRates.Length) target = StartRates[number];
            int actual = pacer.LimitMulticast(target);
            if (recovery == 0)
                Console.WriteLine("Multicast recovery at block {0}. Pacing UDP at {1} Mbps.", number, actual);
        }

        long Transmit(PreparedBlock block) {
            long payload = 0;
            Each(p => {
                p.Multi &= udp != null;
                if (p.Multi) block.MulticastSeats.Add(p);
                p.Send(Op.Block, Wire.Join(new byte[] { (byte)(p.Multi ? 1 : 0) },
                    BitConverter.GetBytes(block.Number), block.IV, block.Tag));
            });
            if (peers.Any(p => p.Multi)) {
                if (!sampling) PaceImage(block.Number);
                Each(p => { if (p.Multi) p.Expect(Op.WindowReady, 0); });
                long start = Stopwatch.GetTimestamp();
                try { udp.Send(block.IV, block.Cipher, pacer); }
                catch (SocketException ex) {
                    Console.Error.WriteLine("UDP send failed: {0}", ex.SocketErrorCode);
                    if (sampling) throw;
                    DisableUdp();
                }
                payload += Stopwatch.GetTimestamp() - start;
                Each(p => { if (p.Multi) p.Send(Op.WindowEnd); });
            }
            // Finish fragment repairs now, before another header can share the
            // TCP stream. Verification and decryption continue in the background.
            Each(p => {
                if (!p.Multi) {
                    long start = Stopwatch.GetTimestamp();
                    pacer.Write(p.IO, block.Cipher, 0, block.Cipher.Length);
                    payload += Stopwatch.GetTimestamp() - start;
                    return;
                }
                byte[] gaps;
                Op reply = p.Read(out gaps);
                if (reply == Op.Deferred && gaps.Length == 0) {
                    block.DeferredSeats.Add(p);
                    return;
                }
                int count = Wire.Count(block.Cipher.Length);
                Wire.Require(reply == Op.Gaps && gaps.Length == (count + 7) / 8, "Invalid repair map.");
                for (int i = 0; i < count; ++i) {
                    if (!Wire.Missing(gaps, i)) continue;
                    pacer.Write(p.IO, block.Cipher, i * Wire.Payload, Wire.Piece(block.Cipher.Length, i));
                    p.Repairs++;
                }
            });
            if (!sampling && block.MulticastSeats.Count != 0) {
                if (block.DeferredSeats.Count != 0) recovery = 0;
                else if (recovery >= 0) ++recovery;
            }
            return payload;
        }

        long Commit(PreparedBlock block, Action<int> onAck) {
            long start = Stopwatch.GetTimestamp();
            Each(p => {
                byte[] message;
                Op reply = p.Read(out message);
                if (reply == Op.Retry) {
                    Wire.Require(block.MulticastSeats.Contains(p) && message.Length == 13 &&
                        BitConverter.ToInt32(message, 0) == block.Number, "Invalid block retry.");
                    var reason = (RetryReason)message[4];
                    int missing = BitConverter.ToInt32(message, 5), count = Wire.Count(block.Cipher.Length);
                    Wire.Require(missing >= 0 && missing <= count &&
                        (block.DeferredSeats.Contains(p) ? reason == RetryReason.Loss || reason == RetryReason.Socket
                                                         : reason == RetryReason.Integrity), "Invalid retry reason.");
                    Console.WriteLine("{0} block {1} retry: {2}, missing {3}/{4}, socket error {5}.",
                        p.Name, block.Number, reason, missing, count, BitConverter.ToInt32(message, 9));
                    p.Retries++;
                    if (sampling) return; // A rejected diagnostic block fails qualification.
                    if (p.Multi) {
                        p.Multi = p.ContinueMulticast(block.Number, reason, missing == count);
                        Console.WriteLine(p.Multi ? "{0} repairing this block over TCP. Multicast remains active."
                            : "{0} falling back to TCP unicast at the current block.", p.Name);
                    } else Console.WriteLine("{0} repairing a queued block over TCP.", p.Name);
                    pacer.Write(p.IO, block.Cipher, 0, block.Cipher.Length);
                    reply = p.Read(out message);
                } else Wire.Require(!block.DeferredSeats.Contains(p), "Missing deferred retry.");
                Wire.Require(reply == Op.BlockAck && message.Length == 4 &&
                    BitConverter.ToInt32(message, 0) == block.Number, "Out-of-order block acknowledgment.");
            });
            if (onAck != null && (!sampling || peers[0].Retries == 0)) onAck(block.Length);
            return Stopwatch.GetTimestamp() - start;
        }
        void CheckResults() {
            Console.WriteLine("All bytes sent. Waiting for each PC's local image readback.");
            Parallel.ForEach(peers, p => {
                try {
                    p.Timeout(60 * 60 * 1000);
                    p.Expect(Op.Verified, 0);
                    Console.WriteLine("PASS {0} verified image | {1} | repairs={2} | retries={3}", p.Name, p.Multi ? "multicast" : "TCP", p.Repairs, p.Retries);
                } catch (Exception ex) {
                    Console.Error.WriteLine("FAIL {0} unconfirmed readback: {1}", p.Name, ex.Message);
                    incomplete = true;
                }
            });
            Console.WriteLine("Check DISM, installation verification and Accounts locally at each PC.");
        }
    }
}
