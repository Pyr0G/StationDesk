using System;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Threading;

namespace StationNet {
    internal sealed class Multicast : IDisposable {
        readonly Socket socket;
        readonly EndPoint data = new IPEndPoint(Wire.Group, Wire.Port);
        const int Datagram = Wire.Payload + 12, MaxBatch = 8;
        // UDP_SEND_MSG_SIZE in ws2ipdef.h. .NET Framework has no named constant.
        const SocketOptionName UdpSendMessageSize = (SocketOptionName)2;
        readonly byte[] packet;
        bool? batching;
        readonly IPAddress local;
#if LOOPBACK_TEST
        int windows;
#endif
        internal const int Samples = 12;

        internal Multicast(IPAddress ip, int port) {
            local = ip;
            packet = new byte[port == 0 ? Datagram * MaxBatch : Datagram];
            socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
            try {
                if (port == 0) {
                    socket.Bind(new IPEndPoint(ip, 0));
                    socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastInterface, ip.GetAddressBytes());
#if LOOPBACK_TEST
                    socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastTimeToLive, 0);
#else
                    socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.MulticastTimeToLive, 1);
#endif
                    socket.SendTimeout = 3000;
                } else {
                    socket.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
                    socket.ReceiveBufferSize = 8 * 1024 * 1024;
                    socket.Bind(new IPEndPoint(IPAddress.Any, port));
                    socket.SetSocketOption(SocketOptionLevel.IP, SocketOptionName.AddMembership, new MulticastOption(Wire.Group, ip));
                }
            } catch { socket.Close(); throw; }
        }
        public void Dispose() { socket.Close(); }

        internal void Announce() {
            byte[] address = local.GetAddressBytes();
            socket.SendTo(Wire.Join(address, Wire.Derive("discovery", address)), new IPEndPoint(Wire.Group, Wire.Beacon));
        }
        internal static string Discover(IPAddress local) {
            using (var udp = new Multicast(local, Wire.Beacon)) {
                var timer = Stopwatch.StartNew();
                byte[] bytes = new byte[2048];
                EndPoint src = new IPEndPoint(IPAddress.Any, 0);
                while (timer.ElapsedMilliseconds < 3500) {
                    if (!udp.socket.Poll(100000, SelectMode.SelectRead)) continue;
                    int count = udp.socket.ReceiveFrom(bytes, ref src);
                    byte[] address = ((IPEndPoint)src).Address.GetAddressBytes();
                    if (count != 36) continue;
                    byte[] beacon = new byte[count];
                    Buffer.BlockCopy(bytes, 0, beacon, 0, count);
                    if (Wire.Same(beacon, Wire.Join(address, Wire.Derive("discovery", address))))
                        return Wire.Address(((IPEndPoint)src).Address.ToString()).ToString();
                }
            }
            throw new TimeoutException("No authenticated beacon. Enter the laptop IPv4 manually.");
        }

        // Probe datagrams have a fresh token unique to this TCP handshake.
        internal void Test(byte[] token) {
            for (int i = 0; i < Samples; ++i) {
                socket.SendTo(Wire.Join(token, BitConverter.GetBytes(i)), data);
                Thread.Sleep(2);
            }
        }
        internal int Measure(IPAddress server, byte[] token) {
#if LOOPBACK_TEST
            if (Environment.GetEnvironmentVariable("TEST_LOSS") == "probe") { Thread.Sleep(800); return 0; }
#endif
            bool[] seen = new bool[Samples];
            int hits = 0;
            var timer = Stopwatch.StartNew();
            while (timer.ElapsedMilliseconds < 800 && hits < Samples) {
                if (Receive(server, token) != 12) continue;
                int index = BitConverter.ToInt32(packet, 8);
                if (index >= 0 && index < Samples && !seen[index]) { seen[index] = true; hits++; }
            }
            return hits;
        }
        int Receive(IPAddress server, byte[] token) {
            // Reserve -1 for a full quiet poll. A discarded datagram returns 0.
            if (!socket.Poll(20000, SelectMode.SelectRead)) return -1;
            EndPoint src = new IPEndPoint(IPAddress.Any, 0);
            int length;
            try { length = socket.ReceiveFrom(packet, ref src); }
            catch (SocketException e) {
                if (e.SocketErrorCode == SocketError.MessageSize) return 0;
                throw;
            }
            if (length < 12 || !((IPEndPoint)src).Address.Equals(server)) return 0;
            for (int j = 0; j < 8; ++j) if (token[j] != packet[j]) return 0;
            return length;
        }

        // Set the option only after discovery and probing. Windows must split the
        // buffer into ordinary StationNet packets, including a short last piece.
        bool SendBatch(int bytes) {
            try {
                if (!batching.HasValue) {
#if LOOPBACK_TEST
                    if (Environment.GetEnvironmentVariable("TEST_BATCH") == "off")
                        throw new SocketException((int)SocketError.ProtocolOption);
#endif
                    socket.SetSocketOption(SocketOptionLevel.Udp, UdpSendMessageSize, Datagram);
                    if ((int)socket.GetSocketOption(SocketOptionLevel.Udp, UdpSendMessageSize) != Datagram)
                        throw new SocketException((int)SocketError.ProtocolOption);
#if LOOPBACK_TEST
                    if (Environment.GetEnvironmentVariable("TEST_BATCH") == "fail")
                        throw new SocketException((int)SocketError.MessageSize);
#endif
                }
                if (socket.SendTo(packet, 0, bytes, SocketFlags.None, data) != bytes)
                    throw new SocketException((int)SocketError.MessageSize);
                if (!batching.HasValue) Console.WriteLine("UDP batching enabled.");
                batching = true;
                return true;
            } catch (SocketException) {
                batching = false;
                try { socket.SetSocketOption(SocketOptionLevel.Udp, UdpSendMessageSize, 0); }
                catch (SocketException) { } // Single sends never exceed one segment.
                Console.WriteLine("UDP batching unavailable. Sending individual datagrams.");
                return false;
            }
        }

        internal void Send(byte[] iv, byte[] cipher, Pacer pacer) {
            int batch = batching == false ? 1 : pacer.BatchSize(Datagram, MaxBatch);
            int pieces = Wire.Count(cipher.Length);
            for (int first = 0; first < pieces;) {
                int end = Math.Min(first + batch, pieces), bytes = 0;
                for (int i = first; i < end; i++) {
                    int n = Wire.Piece(cipher.Length, i);
                    Buffer.BlockCopy(iv, 0, packet, bytes, 8);
                    // Same little-endian index as BitConverter, without an allocation per packet.
                    packet[bytes + 8] = (byte)i;
                    packet[bytes + 9] = (byte)(i >> 8);
                    packet[bytes + 10] = (byte)(i >> 16);
                    packet[bytes + 11] = (byte)(i >> 24);
                    Buffer.BlockCopy(cipher, i * Wire.Payload, packet, bytes + 12, n);
                    bytes += 12 + n;
                }
                pacer.Charge(bytes, true);
                if (bytes <= Datagram) {
                    socket.SendTo(packet, 0, bytes, SocketFlags.None, data);
                } else if (!SendBatch(bytes)) {
                    // Retry at the same index. A genuine socket failure on a
                    // single datagram still triggers the sender's TCP fallback.
                    batch = 1;
                    continue;
                }
                first = end;
            }
        }

        // The sender waits for every multicast receiver, including a cold WinPE
        // process opening its staging file. Only a quiet interval AFTER the
        // sender's TCP end marker can finish a partial block early.
        internal int Collect(Link link, IPAddress server, byte[] iv, byte[] cipher, out byte[] gaps) {
            int pieces = Wire.Count(cipher.Length), left = pieces;
            gaps = new byte[(pieces + 7) / 8];
            for (int i = 0; i < pieces; ++i) gaps[i / 8] |= (byte)(1 << (i % 8));
            link.Send(Op.WindowReady);
            bool endPending = false, quiet = false;
            int ignored = 0;
            byte[] token = iv;
#if LOOPBACK_TEST
            ++windows;
            string loss = Environment.GetEnvironmentVariable("TEST_LOSS");
            int drop = 0;
            if (loss == "startup" || loss == "sustained") {
                if (windows <= 4) drop = new[] { 814, 815, 742, 818 }[windows - 1];
                else if (loss == "sustained") drop = pieces / 2;
            }
            // Queue the end marker before reading one datagram with the wrong
            // token. The remaining valid datagrams must still be collected.
            if (loss == "stale" && windows == 1) {
                if (!SpinWait.SpinUntil(() => link.IO.DataAvailable, 3000))
                    throw new TimeoutException("Test window did not finish.");
                token = (byte[])iv.Clone();
                token[0] ^= 1;
            }
#endif
            var timer = Stopwatch.StartNew();
            // Other seats may still be retiring the oldest block when we are
            // ready. Start the data budget on the first valid fragment. A TCP
            // end marker still ends an empty window after a quiet interval.
            while (left > 0 && timer.ElapsedMilliseconds < (left == pieces ? 60000 : 3500)) {
                int size = Receive(server, token);
#if LOOPBACK_TEST
                token = iv;
#endif
                if (size <= 12) {
                    // A poll that started before the end marker was pending
                    // cannot prove silence after it. The caller authenticates
                    // WindowEnd even if all fragments arrived successfully.
                    if (size < 0 && endPending) { quiet = true; break; }
                    if (size >= 0) ignored++;
                    if (!endPending) endPending = link.IO.DataAvailable;
                    continue;
                }
                int i = BitConverter.ToInt32(packet, 8);
                if (i < 0 || i >= pieces || size != Wire.Piece(cipher.Length, i) + 12 || !Wire.Missing(gaps, i)) {
                    ignored++;
                    continue;
                }
#if LOOPBACK_TEST
                if (i < drop || loss == "all" || (loss == "one" && pieces > 10 && i == 1) ||
                    (loss == "first" && windows == 1 && i < 300)) continue;
                if ((loss == "corrupt" || (loss == "late" && windows == 6)) && i == 0) packet[12] ^= 1;
#endif
                if (left == pieces) timer.Restart();
                Buffer.BlockCopy(packet, 12, cipher, i * Wire.Payload, size - 12);
                gaps[i / 8] ^= (byte)(1 << (i % 8));
                left--;
            }
            if (left * 10 > pieces) {
                int first = -1, last = -1, runs = 0;
                for (int i = 0; i < pieces; ++i) {
                    if (Wire.Missing(gaps, i)) {
                        if (i == 0 || !Wire.Missing(gaps, i - 1)) runs++;
                    } else {
                        if (first < 0) first = i;
                        last = i;
                    }
                }
                Console.WriteLine("UDP window | missing {0}/{1} | first {2} last {3} | gap runs {4} | ignored {5} | {6} ms | {7}",
                    left, pieces, first, last, runs, ignored, timer.ElapsedMilliseconds, quiet ? "quiet after end" : "time limit");
            }
            return left;
        }
    }

    // One aggregate budget for the multicast stream, TCP-only clients and repairs.
    internal sealed class Pacer {
        readonly Stopwatch timer = Stopwatch.StartNew();
        readonly double ticksPerByte;
        readonly int rate;
        int multicastRate;
        double multicastTicks;
        double due;
        static double Cost(int mbps) {
            return mbps == 0 ? 0 : 8.0 * Stopwatch.Frequency / (mbps * 1000000.0);
        }
        internal Pacer(int mbps) {
            Wire.Require(mbps == 0 || (mbps >= 20 && mbps <= 900), "Choose 20 to 900 Mbps or uncapped.");
            rate = mbps;
            ticksPerByte = Cost(rate);
            LimitMulticast(0);
        }
        // Keep the aggregate deadline, including debts from earlier packets.
        // An adaptive UDP rate must never raise the operator's configured cap.
        internal int LimitMulticast(int limit) {
            multicastRate = limit == 0 ? rate : rate == 0 ? limit : Math.Min(limit, rate);
            multicastTicks = Cost(multicastRate);
            return multicastRate;
        }
        internal int BatchSize(int bytes, int maximum) {
            // Budget at most half a millisecond of traffic per send at low caps.
            return multicastRate == 0 ? maximum : Math.Min(maximum, Math.Max(1, multicastRate * 500 / (8 * bytes)));
        }
        internal void Charge(int bytes, bool datagram = false) {
            double cost = datagram ? multicastTicks : ticksPerByte;
            if (cost == 0) return;
            long now = timer.ElapsedTicks;
            // Avoid a burst of packets after thread preemption or a GC pause.
            double slack = datagram ? bytes * cost : Stopwatch.Frequency / 500;
            if (now - due > slack) due = now;
            while (timer.ElapsedTicks < due) Thread.SpinWait(32);
            due += bytes * cost;
        }
        internal void Write(System.IO.Stream io, byte[] data, int offset, int count) {
            while (count > 0) {
                int size = Math.Min(32768, count);
                Charge(size);
                io.Write(data, offset, size);
                count -= size;
                offset += size;
            }
        }
    }
}
