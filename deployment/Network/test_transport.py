"""Run RAM-only samples and disposable image transfers over loopback only."""
import os
from pathlib import Path
import re
import secrets
import subprocess as sp
import tempfile
import threading
import time
import argparse
from unittest.mock import patch

import build

LOCAL = "127.0.0.1"
WRONG = "PC-15"


def check(ok, msg):
    if not ok:
        raise AssertionError(msg)


def run_tests(work, full=False, studio_only=False, benchmark=False):
    # End on a short, non-aligned block. The longer fixture lets the rate
    # estimator stabilize at 20 Mbps during the optional full suite.
    block = 2 * 1024 * 1024
    data = secrets.token_bytes((9 if full else 2) * block + 1419)
    image = work / "fixture.bin"
    key = work / "session.key"
    key.write_bytes(secrets.token_bytes(32))
    build.compile_tool(work, fixture=data)
    tool = work / "StationNet.exe"
    processes = []
    log = []

    def launch(*args, loss="", batch="", executable=tool):
        env = dict(os.environ, TEST_LOSS=loss, TEST_BATCH=batch)
        child = sp.Popen([executable, *args], cwd=work, text=True, stdin=sp.DEVNULL,
                         stdout=sp.PIPE, stderr=sp.STDOUT, env=env)
        processes.append(child)
        return child

    def finish(proc, expected=True, timeout=30):
        out = proc.communicate(timeout=timeout)[0]
        check((proc.returncode == 0) == expected, out)
        return out

    def wait_ready(sender):
        ready = threading.Event()

        def consume():
            for line in sender.stdout:
                log.append(line)
                if line.startswith("READY "):
                    ready.set()

        thread = threading.Thread(target=consume, daemon=True)
        thread.start()
        check(ready.wait(8), "".join(log))
        return sender, thread

    def start(names, mode="auto"):
        return wait_ready(launch("serve", image, LOCAL, names, mode, "120"))

    def settle(sender, thread, expected=True, timeout=30):
        sender.wait(timeout=timeout)
        thread.join(3)
        check((sender.returncode == 0) == expected, "".join(log))
        return "".join(log)

    def recv(seat, name, mode="auto", loss=""):
        return launch("receive", LOCAL, LOCAL, seat, work / name, mode, loss=loss)

    def denied(proc):
        out = finish(proc, False)
        check("Seat unavailable" in out, out)

    def check_progress(report, live=False):
        rows = [line for line in report.splitlines() if "% acknowledged |" in line]
        # Reading the next block must never advance the acknowledged position.
        expected = [n * 100 // len(data) for n in range(block, len(data), block)] + [100]
        check([int(row.split()[1][:-1]) for row in rows] == expected, report)
        metrics = re.compile(r"\| (\d+\.\d) Mbps \| ETA (\d{2,}:[0-5]\d:[0-5]\d)$")
        final = metrics.search(rows[-1])
        check(final and float(final[1]) > 0 and final[2] == "00:00:00", report)
        if live:
            samples = [metrics.search(row) for row in rows[:-1]]
            check(any(m and 0 < float(m[1]) <= 21 and m[2] != "00:00:00" for m in samples), report)

    def check_readback(report, seat, transport, retries):
        rows = [line for line in report.splitlines() if line.startswith(f"PASS {seat} verified image | ")]
        check(len(rows) == 1 and f"| {transport} |" in rows[0] and
              re.search(rf"\bretries={retries}\b", rows[0]), report)

    def check_sustained(report, final_rate):
        if "Profile receiver" in report:
            check(report.count("Profile receiver ms/block | receive ") == 1, report)
        else:
            check(report.count("Profile sender ms/block | peak 4 in flight") == 1, report)
            check(report.count("Profile PC-01 ms/block | receive ") == 1, report)
        rows = [line for line in report.splitlines() if line.startswith("RAM ")]
        check(len(rows) == 16, report)
        stats = r" \| repairs \d+ \| rejected 0"
        interval_mbits = 128 * 1024 * 1024 * 8 / 1_000_000
        seconds = 0.0
        # Equal-size intervals imply a harmonic mean. Check the running
        # average through the 2 GiB signed-int boundary, allowing rounding.
        for n, line in enumerate(rows, 1):
            m = re.fullmatch(rf"RAM {128 * n}/2048 MiB \| (\d+\.\d) Mbps interval \| "
                             r"(\d+\.\d) Mbps average" + stats, line)
            check(m and float(m[1]) > 0 and float(m[2]) > 0, line)
            seconds += interval_mbits / float(m[1])
            average = float(m[2])
            check(abs(average - n * interval_mbits / seconds) <= max(0.2, average * 0.02), line)
        check(abs(final_rate - average) <= max(0.2, average * 0.02), report)

    def ram_sample(loss=""):
        sender, thread = wait_ready(launch("sample", LOCAL, "PC-01", "uncapped-2g"))
        if not loss:
            check(finish(launch("discover", LOCAL)).strip() == LOCAL, "sample discovery")
            denied(launch("reserve", LOCAL, LOCAL, "PC-01", "auto"))
            denied(recv("PC-01", "denied.bin"))
            denied(launch("probe", LOCAL, LOCAL, "PC-01", "auto"))
            denied(launch("measure", LOCAL, LOCAL, WRONG))
            finish(launch("measure", LOCAL, LOCAL, "PC-01", image), False)
        expect_pass = not loss
        receiver = launch("measure", LOCAL, LOCAL, "PC-01", loss=loss)
        result = finish(receiver, expect_pass, timeout=600)
        report = settle(sender, thread, expect_pass)
        for out in (result, report):
            check(("PASS RAM multicast" in out) == expect_pass, out)
        check(set(work.iterdir()) == {key, tool}, "RAM sample left files on disk")
        log.clear()

    def studio_sender():
        # Compile the actual Server entry point against the same loopback-only
        # release fixture. Keep its external batch data separate from both apps.
        studio = work / "Server package"
        studio.mkdir()
        with patch.object(build, "SOURCES", ("Protocol.cs", "Multicast.cs", "Sender.cs", "StudioSender.cs")):
            build.compile_tool(studio, fixture=data)
        external = work / "Test batch" / "StationNet" / "session.key"
        external.parent.mkdir(parents=True)
        external.write_bytes(key.read_bytes())
        pin = build.digest(external.read_bytes())

        def send(*args, digest=pin, batch="", length=str(len(data)), image_hash=build.digest(data)):
            return launch(*args, length, image_hash, external, digest, batch=batch, executable=studio / "StationNet.exe")

        if benchmark:
            # Compare the same sender and the same RAM receiver. Reverse the
            # order on the second pair to reduce warm-up bias. No speed gate.
            for batch in ("off", "", "", "off"):
                sender, thread = wait_ready(send("sample", LOCAL, "PC-01", "uncapped-2g", batch=batch))
                finish(launch("measure", LOCAL, LOCAL, "PC-01"), timeout=600)
                report = settle(sender, thread)
                confirmation = [line for line in report.splitlines() if "2048 MiB" in line and line.endswith("OK")]
                check(len(confirmation) == 1 and "PASS RAM multicast" in report, report)
                active = "UDP batching enabled." in report
                fallback = "UDP batching unavailable." in report
                check(active or fallback, report)
                check(not batch or not active, report)
                mode = "single" if batch else "single (fallback)" if fallback else "batched"
                print(f"Loopback {mode} | {confirmation[0]}", flush=True)
                log.clear()
            return

        unlimited = ("sample", LOCAL, "PC-01", "uncapped-2g")
        for bad in ("0", "-1", "01", "4503599625273345"):
            check("Invalid kit image identity" in finish(send(*unlimited, length=bad), False), "invalid image length")
        check("Invalid kit image identity" in finish(send(*unlimited, image_hash="invalid"), False), "invalid image SHA")
        for invalid in ("0", "-1", "121", "600", "tcp-2g", "uncapped"):
            finish(send("sample", LOCAL, "PC-01", invalid), False)
        finish(send("sample", LOCAL, "PC-01,PC-02", "uncapped-2g"), False)
        finish(send(*unlimited, image), False)
        check("Kit key changed" in finish(send(*unlimited, digest="0" * 64), False), "uncapped key binding")
        before = set(work.rglob("*"))
        for loss in (("", "all") if full else ("",)):
            sender, thread = wait_ready(send(*unlimited))
            finish(launch("measure-tcp", LOCAL, LOCAL, "PC-01"), False)
            if not loss:
                denied(launch("reserve", LOCAL, LOCAL, "PC-01", "auto"))
                denied(recv("PC-01", "denied.bin"))
            receiver = launch("measure", LOCAL, LOCAL, "PC-01", loss=loss)
            result = finish(receiver, not loss, timeout=600)
            report = settle(sender, thread, not loss, timeout=600)
            for output, suffix in ((report, "No image sent."), (result, "No image or disk access.")):
                rows = [line for line in output.splitlines() if line.startswith("Uncapped |")]
                if loss:
                    check("PASS RAM multicast" not in output and any(line.endswith("FAIL") for line in rows), output)
                    continue
                check(f"PASS RAM multicast uncapped. {suffix}" in output and len(rows) == 2, output)
                for row, size in zip(rows, (12, 2048)):
                    packets = (size // 2) * 1543
                    match = re.fullmatch(rf"Uncapped \| {size} MiB \| (\d+\.\d) Mbps effective \| "
                                         rf"repairs (\d+)/{packets} \| rejected 0 \| OK", row)
                    check(match and float(match[1]) > 0 and int(match[2]) * 1000 <= packets, row)
                    if size == 2048:
                        check_sustained(output, float(match[1]))
                        if output == report:
                            print("PASS Studio sustained 2 GiB RAM multicast, four in flight, both profiles, 16 rates")
            check(set(work.rglob("*")) == before, "uncapped RAM sample created files")
            log.clear()
        print("PASS Studio accepts only uncapped multicast 2 GiB RAM, rejects old diagnostics and disk requests")

        source = work / "Test event" / "Windows18.wim"
        source.parent.mkdir()
        source.write_bytes(data)
        serve = ("serve", source, LOCAL, "PC-01")
        check("SHA-256 differs" in finish(send(*serve, "auto", "50", image_hash="0" * 64), False),
              "Studio accepted an image outside the approved kit")
        check("Choose 20 to 900 Mbps" in finish(send(*serve, "auto", "0"), False), "numeric zero must fail")

        def transfer(mode, rate, batch=""):
            name = f"studio-{mode}-{rate}-{batch}.bin"
            sender, thread = wait_ready(send(*serve, mode, rate, batch=batch))
            finish(launch("reserve", LOCAL, LOCAL, "PC-01", mode))
            check("PASS verified image" in finish(recv("PC-01", name, mode)), "Studio readback")
            report = settle(sender, thread)
            transport = "multicast" if mode == "auto" else "TCP"
            check("PASS verified source" in report, report)
            check_readback(report, "PC-01", transport, 0)
            check((work / name).read_bytes() == data, "Studio image mismatch")
            check_progress(report, live=rate == "20")
            if batch:
                check(report.count("UDP batching unavailable. Sending individual datagrams.") == 1, report)
            log.clear()

        def loss_recovery(loss):
            # Reproduce the four window losses seen during real image startup.
            # A second seat confirms that persistent loss affects only PC-01.
            seats = ("PC-01", "PC-02") if loss == "sustained" else ("PC-01",)
            sender, thread = wait_ready(send("serve", source, LOCAL, ",".join(seats), "auto", "uncapped"))
            for seat in seats:
                finish(launch("reserve", LOCAL, LOCAL, seat, "auto"))
            receivers = {seat: recv(seat, f"{loss}-{seat}.bin", loss=loss if seat == "PC-01" else "")
                         for seat in seats}
            for seat, proc in receivers.items():
                check("PASS verified image" in finish(proc), f"{loss} {seat} readback")
                check((work / f"{loss}-{seat}.bin").read_bytes() == data, f"{loss} {seat} image mismatch")
            report = settle(sender, thread)
            check_progress(report)
            retries = re.findall(r"^PC-01 block (\d+) retry: Loss, missing (\d+)/1543,", report, re.M)
            if loss == "all":
                check(retries[:2] == [("0", "1543"), ("1", "1543")], report)
            else:
                check(retries[:4] == [("0", "814"), ("1", "815"), ("2", "742"), ("3", "818")], report)
                check("Multicast recovery" in report, report)
            if loss == "startup":
                check(len(retries) == 4 and "falling back" not in report, report)
                check_readback(report, "PC-01", "multicast", 4)
            else:
                check(report.count("falling back") == 1 and "PC-01 falling back" in report, report)
                threshold = 1 if loss == "all" else 4
                before_fallback = report.split("PC-01 falling back", 1)[0]
                check(before_fallback.count("retry: Loss") == threshold + 1 and
                      f"PC-01 block {threshold} retry: Loss" in before_fallback, report)
                check_readback(report, "PC-01", "TCP", len(retries))
                if loss == "sustained":
                    check(retries[4] in (("4", "771"), ("4", "772")), report)
                    check_readback(report, "PC-02", "multicast", 0)
            print(f"PASS uncapped Studio image, {loss} multicast loss, ordered progress and verified readback")
            log.clear()

        transfer("auto", "120")
        transfer("auto", "120", "off")
        transfer("auto", "120", "fail")
        transfer("auto", "uncapped")
        transfer("tcp", "uncapped")
        if full:
            transfer("auto", "20")
            for loss in ("startup", "sustained", "all"):
                loss_recovery(loss)
        print("PASS Studio sender, key binding, RAM multicast, batching fallback, uncapped UDP and TCP, acknowledged rate and ETA")

    try:
        if studio_only or benchmark:
            return studio_sender()
        # Neither side should need an image. No output path is accepted.
        finish(launch("sample", LOCAL, "PC-01,PC-02", "uncapped-2g"), False)
        for retired in ("600", "121", "uncapped", "tcp-2g"):
            finish(launch("sample", LOCAL, "PC-01", retired), False)
        finish(launch("sample", LOCAL, "PC-01", "uncapped-2g", image), False)
        ram_sample()
        print("PASS one-seat RAM multicast, discovery, deployment requests denied, no output files")
        if full:
            ram_sample(loss="all")
            print("PASS complete multicast data loss fails RAM qualification on both sides")
        studio_sender()
        # A wrong image of exactly the right length must fail before listening.
        image.write_bytes(b"X" + bytes([data[1] ^ 1]) + data[2:])
        check("SHA-256 differs" in finish(launch("serve", image, LOCAL, "PC-01", "auto", "50"), False), "bad source")
        image.write_bytes(data)
        finish(launch("serve", image, LOCAL, "PC-01,PC-01", "auto", "50"), False)
        finish(launch("serve", image, LOCAL, "PC-16", "auto", "50"), False)
        finish(launch("serve", image, LOCAL, "PC-01", "auto", "0"), False)
        print("PASS wrong image, duplicate or invalid seat, invalid rate")
        sender, thread = start("PC-01,PC-02,PC-03,PC-04,PC-05")
        check(finish(launch("discover", LOCAL)).strip() == LOCAL, "discovery")
        finish(launch("measure", LOCAL, LOCAL, "PC-01"), False)
        check("multicast" in finish(launch("probe", LOCAL, LOCAL, "PC-01", "auto")), "multicast blocked")
        check("Multicast probe skipped. Using TCP unicast" in finish(launch("probe", LOCAL, LOCAL, "PC-02", "tcp")), "unicast probe")
        saved = key.read_bytes()
        key.write_bytes(secrets.token_bytes(32))
        finish(launch("probe", LOCAL, LOCAL, "PC-01", "auto"), False)
        key.write_bytes(saved)
        finish(launch("probe", LOCAL, LOCAL, WRONG, "auto"), False)
        finish(recv("PC-01", "fixture.bin"), False)
        check(image.read_bytes() == data, "overwrote a file")
        print("PASS authenticated discovery, link probes, wrong key and unlisted seat rejected, no overwrite")
        finish(recv("PC-01", "unreserved.bin"), False)
        for i in range(1, 6):
            finish(launch("reserve", LOCAL, LOCAL, f"PC-{i:02}", "tcp"))
        finish(launch("reserve", LOCAL, LOCAL, "PC-01", "tcp"), False)
        finish(launch("probe", LOCAL, LOCAL, "PC-01", "auto"), False)
        check(not (work / "unreserved.bin").exists(), "missing reservation check")
        print("PASS exclusive seat reservation before disk preparation")
        one = recv("PC-01", "first.bin")
        deadline = time.monotonic() + 8
        while not any("JOINED" in line for line in log) and time.monotonic() < deadline:
            time.sleep(.05)
        check(any("JOINED" in line for line in log), "".join(log))
        finish(recv("PC-01", "dup.bin"), False)
        two = recv("PC-02", "second.bin", loss="one")
        three = recv("PC-03", "third.bin", loss="all")
        four = recv("PC-04", "fourth.bin", loss="corrupt")
        five = recv("PC-05", "fifth.bin", mode="tcp")
        for child in (one, two, three, four, five):
            check("PASS verified image" in finish(child), "readback")
        report = settle(sender, thread)
        check_progress(report)
        for label in ("PC-01 verified image | multicast", "PC-02 verified image | multicast",
                      "PC-03 falling back", "PC-04 falling back", "PC-05 verified image | TCP"):
            check(label in report, report)
        check("PC-02 verified image | multicast | repairs=0" not in report, report)
        for name in ("first", "second", "third", "fourth", "fifth"):
            check((work / (name + ".bin")).read_bytes() == data, "image mismatch")
        print("PASS five simultaneous seats, true UDP multicast, missing fragment repair, UDP loss and corruption fallback, mixed TCP, exact bytes")
        log.clear()
        sender, thread = start("PC-01")
        finish(launch("reserve", LOCAL, LOCAL, "PC-01", "auto"))
        received = finish(recv("PC-01", "transient.bin", loss="first"))
        report = settle(sender, thread)
        check("Multicast remains active" in received, received)
        check_readback(report, "PC-01", "multicast", 1)
        check("Loss, missing 300/1543" in report and (work / "transient.bin").read_bytes() == data, report)
        print("PASS an isolated first-block loss is repaired via TCP while later blocks use multicast")
        log.clear()
        sender, thread = start("PC-01")
        finish(launch("reserve", LOCAL, LOCAL, "PC-01", "auto"))
        finish(recv("PC-01", "stale.bin", loss="stale"))
        report = settle(sender, thread)
        check_readback(report, "PC-01", "multicast", 0)
        check("PC-01 verified image | multicast | repairs=1 |" in report, report)
        check((work / "stale.bin").read_bytes() == data, "stale packet changed image")
        print("PASS stale datagram after queued WindowEnd cannot truncate remaining UDP data")
        log.clear()
        sender, thread = start("PC-06", "tcp")
        check("TCP unicast" in finish(launch("probe", LOCAL, LOCAL, "PC-06", "auto")), "forced TCP")
        finish(launch("reserve", LOCAL, LOCAL, "PC-06", "auto"))
        check("PASS verified image" in finish(recv("PC-06", "sixth.bin")), "TCP readback")
        check("PC-06 verified image | TCP" in settle(sender, thread), "TCP report")
        check((work / "sixth.bin").read_bytes() == data, "TCP image mismatch")
        check(not list(work.glob("*.partial")), "unfinished files")
        print("PASS sender-forced TCP without discovery or multicast data")
        log.clear()
        sender, thread = start("PC-07")
        for op in ("probe", "reserve"):
            check("Probe 0/12. Using TCP unicast" in finish(launch(op, LOCAL, LOCAL, "PC-07", "auto", loss="probe")), op)
        check("TCP unicast" in finish(recv("PC-07", "seventh.bin", loss="probe")), "auto fallback")
        check("PC-07 verified image | TCP" in settle(sender, thread), "fallback report")
        check((work / "seventh.bin").read_bytes() == data, "auto fallback image mismatch")
        print("PASS automatic TCP when the multicast test receives no packets")
        log.clear()
        sender, thread = start("PC-08,PC-09", "tcp")
        for seat in ("PC-08", "PC-09"):
            finish(launch("reserve", LOCAL, LOCAL, seat, "tcp"))
        failing = recv("PC-08", "bad.bin", loss="disk")
        healthy = recv("PC-09", "healthy.bin")
        check("mismatch" in finish(failing, False), "expected readback failure")
        finish(healthy)
        sender.wait(timeout=30)
        thread.join(3)
        check(sender.returncode == 2, "partial batch should report failure")
        check(not (work / "bad.bin").exists() and (work / "bad.bin.partial").exists(), "partial published")
        check((work / "healthy.bin").read_bytes() == data, "healthy peer affected")
        print("PASS failed readback stays partial, other receiver succeeds, batch reports failure")
        if full:
            log.clear()
            # Corrupt one UDP block with three newer blocks already in flight
            # when the receiver requests the whole block over TCP.
            sender, thread = start("PC-01")
            finish(launch("reserve", LOCAL, LOCAL, "PC-01", "auto"))
            finish(recv("PC-01", "late.bin", loss="late"))
            report = settle(sender, thread)
            check("block 5 retry: Integrity" in report, report)
            check_readback(report, "PC-01", "TCP", 1)
            check_progress(report)
            check((work / "late.bin").read_bytes() == data, "late retry changed image order")
            print("PASS late UDP corruption, queued blocks and ordered TCP fallback")
            log.clear()
            sender, thread = start("PC-01", "tcp")
            finish(launch("reserve", LOCAL, LOCAL, "PC-01", "tcp"))
            finish(recv("PC-01", "wrong-ack.bin", "tcp", "wrong-ack"), False)
            report = settle(sender, thread, False)
            check("Out-of-order block acknowledgment" in report and "% acknowledged" not in report, report)
            check(not (work / "wrong-ack.bin").exists(), "out-of-order ACK published an incomplete image")
            print("PASS out-of-order block ACK stops before progress, image remains partial")
            log.clear()
            seats = [f"PC-{i:02}" for i in range(1, 16)]
            sender, thread = start(",".join(seats))
            for proc in [launch("probe", LOCAL, LOCAL, name, "auto", loss="probe") for name in seats]:
                check("TCP unicast" in finish(proc), "timeout during 15 simultaneous probes")
            for name in seats:
                finish(launch("reserve", LOCAL, LOCAL, name, "tcp"))
            for proc in [recv(name, name + ".bin", "tcp") for name in seats]:
                finish(proc)
            report = settle(sender, thread)
            for name in seats:
                check(name + " verified image | TCP" in report, report)
                check((work / (name + ".bin")).read_bytes() == data, "TCP image mismatch")
            print("PASS 15 simultaneous blocked multicast probes plus a full 15-seat TCP-only batch")
    except Exception:
        print("".join(log))
        raise
    finally:
        for proc in processes:
            if proc.poll() is None:
                proc.kill()
            proc.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--full", action="store_true", help="also test total loss, fault recovery and 15 simultaneous clients")
    group.add_argument("--studio-only", action="store_true", help="only test the packaged Server entry point with the WinPE receiver")
    group.add_argument("--benchmark", action="store_true", help="compare individual and batched UDP on loopback using RAM samples")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="stationnet-tests-") as directory:
        run_tests(Path(directory), args.full, args.studio_only, args.benchmark)
