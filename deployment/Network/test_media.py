"""Exercise public media and receiver packaging with synthetic inputs only."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import build
import test_build_event18 as fixtures


class MediaTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="stationnet-media-")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.event = self.root / "Event"
        self.wim = self.root / "fixture.wim"
        self.wim.write_bytes(b"synthetic WIM for network packaging only")
        self.pin = fixtures.sha(self.wim)
        self.expanded = 410 * build.stage.GIB + 1
        # Reuse the public Stage 18 receipt and game list fixture without running DISM.
        args = fixtures.TestEvent18.release(self)
        self.manifest = build.stage.build(self.wim, self.pin, self.event, player_picture=True, **args)
        self.boot = build.digest(b"synthetic native boot image")

    def test_require_approved_pins(self):
        dest = self.root / "not-created.zip"
        for media, boot in (("bad", self.boot), (self.boot, self.boot), (self.manifest, "?" * 64)):
            with self.assertRaises(ValueError):
                build.build_template(self.event, dest, media, boot)
        self.assertFalse(dest.exists())

    def test_refuse_output_in_event_and_existing_zip(self):
        with self.assertRaises(ValueError):
            build.build_template(self.event, self.event / "template.zip", self.manifest, self.boot)
        dest = self.root / "template.zip"
        dest.write_bytes(b"existing")
        with self.assertRaises(FileExistsError):
            build.build_template(self.event, dest, self.manifest, self.boot)
        self.assertEqual(dest.read_bytes(), b"existing")

    def test_public_templates_only(self):
        # Even a repinned media folder cannot introduce foreign deployment code.
        script = self.event / "Deploy-Station.ps1"
        manifest = self.event / "SHA256SUMS.txt"
        prior = fixtures.sha(script)
        script.write_bytes(script.read_bytes() + b"\n# modified\n")
        manifest.write_bytes(manifest.read_bytes().replace(prior.encode(), fixtures.sha(script).encode()))
        with self.assertRaisesRegex(ValueError, "public Stage 18"):
            build.check_event(self.event, fixtures.sha(manifest))

    def test_wrong_wim_same_size(self):
        source = self.event / build.IMAGE
        source.write_bytes(b"x" * source.stat().st_size)
        with self.assertRaisesRegex(ValueError, "image content"):
            build.check_event(self.event, self.manifest)

    def test_staging_space_and_keyless_template(self):
        # The staged WIM pushes an exact GiB boundary into the next whole GiB.
        # Reuse the game's synthetic inventory while varying the expanded size.
        expanded = 410 * build.stage.GIB
        files = build.stage.read_templates()
        size = self.wim.stat().st_size
        games = (self.event / "GameFiles.sha256").read_bytes()
        build.stage.render(files, self.pin, size, expanded, "AB12" * 16, games, player_picture=True)
        for name, data in files.items():
            (self.event / name).write_bytes(data)
        hashes = {name: build.digest(data) for name, data in files.items()}
        hashes[build.IMAGE] = self.pin
        manifest = "".join(f"{hashes[k]}  {k}\r\n" for k in sorted(hashes)).encode("ascii")
        (self.event / "SHA256SUMS.txt").write_bytes(manifest)
        dest = self.root / "StationNetTemplate.zip"
        build.build_template(self.event, dest, build.digest(manifest).lower(), self.boot.lower())
        with zipfile.ZipFile(dest) as z:
            self.assertCountEqual(z.namelist(), build.RECEIVER_FILES)
            self.assertNotIn("session.key", z.namelist())
            script = z.read("Deploy-Network.ps1").decode("ascii")
            binding = [s for s in script.splitlines() if s.startswith("# StationNet-Media-")]
            self.assertEqual(binding, [f"# StationNet-Media-v1 {size} {self.pin} {self.boot}"])
            self.assertIn("Studio\\Mark.png", script)
            self.assertIn("$target.Size -ge 447GB", script)
            self.assertIn(b"$t.Size -lt 447GB", z.read("Target.ps1"))

    def test_standalone_kit(self):
        with patch.object(build, "BASE", self.root / "batches"):
            folder = build.build(self.event, self.manifest, self.boot)
        kit = folder / "StationNet"
        self.assertEqual({p.name for p in kit.iterdir()}, set(build.RECEIVER_FILES) | {"session.key", "Kit.sha256"})
        self.assertEqual((kit / "session.key").stat().st_size, 32)
        self.assertEqual((folder / "Kit.pin").read_text(), fixtures.sha(kit / "Kit.sha256"))
        exe = kit / "StationNet.exe"
        subprocess.run([exe, "verify", self.wim], check=True)
        self.wim.write_bytes(b"x" * self.wim.stat().st_size)
        bad = subprocess.run([exe, "verify", self.wim], capture_output=True)
        self.assertNotEqual(bad.returncode, 0)
        # Let Windows PowerShell locate its own modules even when started from pwsh.
        env = {k: v for k, v in os.environ.items() if k.upper() != "PSMODULEPATH"}
        ps = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned"]
        subprocess.run([*ps, "-File", build.HERE / "ApplyTests.ps1", "-Kit", kit], env=env, check=True)
        cmd = "$ErrorActionPreference='Stop'; $m=& .\\Send.ps1 -CheckOnly; "
        cmd += f"if ($m.Bytes -ne {self.wim.stat().st_size} -or $m.ImageSHA256 -cne '{self.pin}' "
        cmd += f"-or $m.BootSHA256 -cne '{self.boot}') {{throw 'Incorrect binding'}}"
        env["STATIONNET_RUNNER"] = str(build.HERE.parents[1] / "management/Studio/NetworkRunner.ps1")
        cmd += "; . $env:STATIONNET_RUNNER; $loaded=Get-NetworkKit4 $PWD.Path; "
        cmd += "if ($loaded.Media.Bytes -ne $m.Bytes -or $loaded.Media.ImageHash -cne $m.ImageSHA256 "
        cmd += "-or $loaded.Media.BootHash -cne $m.BootSHA256) {throw 'Server and WinPE kit disagree'}"
        subprocess.run([*ps, "-Command", cmd], cwd=folder, env=env, check=True)


if __name__ == "__main__":
    unittest.main()
