"""Synthetic Stage 18 media tests. Never call DISM or run a deployment."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock
import xml.etree.ElementTree as ET

if __package__:
    from . import build_event18 as kit, verify_event18_copy as copy_review
else:
    import build_event18 as kit
    import verify_event18_copy as copy_review


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest().upper()


class TestEvent18(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parent)
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.wim = self.root / "fixture [demo].wim"
        self.wim.write_bytes(b"synthetic WIM contents for packaging only")
        self.pin = sha(self.wim)
        self.output = self.root / "Event18"
        self.expanded = 410 * kit.GIB + 1
        self.dism = self.enterContext(mock.patch.object(
            kit, "read_expanded_bytes", return_value=self.expanded,
        ))

    def test_complete_manifest(self):
        result = kit.build(self.wim, self.pin.lower(), self.output, self.expanded)
        self.dism.assert_called_once()
        staged = self.dism.call_args.args[0]
        self.assertEqual(staged.name, "Windows18.wim")
        self.assertEqual(staged.parent.parent, self.root)
        self.assertRegex(staged.parent.name, r"^\.event18-[0-9a-f]{32}$")
        manifest = self.output / "SHA256SUMS.txt"
        self.assertEqual(result, sha(manifest))
        self.assertEqual(self.pin, sha(self.output / "Windows18.wim"))
        self.assertEqual(self.pin, sha(self.wim))
        names = {*kit.PINS, "Start.cmd", "Stage18.ps1", "START.txt", ".ventoyignore", "Windows18.wim"}
        self.assertEqual({p.name for p in self.output.iterdir()}, names | {manifest.name})
        expected = "".join(f"{sha(self.output / name)}  {name}\r\n" for name in sorted(names))
        self.assertEqual(manifest.read_bytes(), expected.encode("ascii"))
        for name in ("Test-StationBoot.ps1", "Reference.sha256", "10-Accounts.ps1"):
            self.assertEqual(kit.PINS[name], sha(self.output / name))
        for name in ("Start.cmd", "Stage18.ps1", "Inspect.cmd", "Deploy.cmd", "Accounts.cmd", "START.txt"):
            data = (self.output / name).read_bytes()
            self.assertNotIn(b"\n", data.replace(b"\r\n", b""))
        guide = (self.output / "START.txt").read_text()
        for value in (self.pin, "447 GiB", r"E:\Event18\Start.cmd", r"E:\Event18\Accounts.cmd", "wpeutil shutdown"):
            self.assertIn(value, guide)

    def test_guided_deployment(self):
        kit.build(self.wim, self.pin, self.output)
        launch = (self.output / "Stage18.ps1").read_text()
        start = (self.output / "Start.cmd").read_text()
        self.assertIn(sha(self.output / "Stage18.ps1"), start)
        self.assertLess(start.index("Get-FileHash"), start.index("& $p"))
        for name in (*kit.PINS, "START.txt", ".ventoyignore"):
            pin = sha(self.output / name)
            self.assertIn(f'Assert-PeItem "$media\\{name}" $false \'{pin}\'', launch)
            self.assertLess(launch.index(pin), launch.index(r'& "$media\Deploy-Station.ps1"'))
        for value in ("Install-PeStation", "Get-PeKit", "::Copy", "Event16", "Stage 16", kit.ORIGINAL_WIM):
            self.assertNotIn(value, launch)
        for value in ("SystemDrive -ne 'X:'", "MiniNT", "Is64BitProcess", ".IsSystem", self.pin,
                      r"^[A-Z]:\\Event18\z", "MessageBox", "Button2", "Continue [y/N]"):
            self.assertIn(value, launch)
        steps = ["Invoke-PeStage Inspect", "Invoke-PeStage Deploy", "Event18.applied",
                 "Assert-PeTarget $record", r"Field\Station.cmd", "Invoke-PeStage Accounts",
                 "Accounts did not complete", "unattend.xml", "StationProvision.xml", "4   Power off"]
        positions = [launch.index(step) for step in steps]
        self.assertEqual(positions, sorted(positions))
        self.assertEqual(launch.count("Assert-PeTarget $record"), 2)
        deploy = (self.output / "Deploy-Station.ps1").read_text()
        self.assertIn("'Start.cmd','Stage18.ps1','Inspect.cmd','Deploy.cmd'", deploy)
        accounts = (self.output / "10-Accounts.ps1").read_text()
        self.assertIn("Read-Host 'Event Administrator password' -AsSecureString", accounts)
        self.assertIn("Read-Host 'Confirm event Administrator password' -AsSecureString", accounts)

    @unittest.skipUnless(os.name == "nt", "Windows command interpreter required")
    def test_launcher_refuses_desktop_and_tampering(self):
        kit.build(self.wim, self.pin, self.output)

        def rejected(message):
            # Scratch paths cannot match a drive-root kit. Also force a non-PE drive.
            result = subprocess.run(
                [os.environ["COMSPEC"], "/d", "/c", "Start.cmd"], cwd=self.output,
                env={**os.environ, "SystemDrive": "C:"}, capture_output=True, timeout=30,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(message, result.stderr + result.stdout)

        rejected(b"only in x64 Windows PE")
        (self.output / "Stage18.ps1").write_bytes(b"throw 'Untrusted script ran'")
        rejected(b"Stage18 launcher mismatch")

    def test_studio_release_stops_before_accounts(self):
        client = "12AB" * 16
        for bad in ("12ZZ" * 16, "B" * 63, "C" * 65):
            with self.assertRaises(ValueError):
                kit.build(self.wim, self.pin, self.output, client=bad)
        with self.assertRaisesRegex(ValueError, "Windows-only"):
            kit.build(self.wim, kit.WINDOWS_ONLY_PILOT, self.output, client=client)
        kit.build(self.wim, self.pin, self.output, client=client.lower())
        guide = (self.output / "START.txt").read_text()
        self.assertIn("Administrator tools", guide)
        self.assertNotIn("StationDesk Field", guide)
        for file in ("Stage18.ps1", "Deploy-Station.ps1"):
            body = (self.output / file).read_text()
            for item in (client, "StationDesk.Client.exe", "ImageVersion.txt", "StationDesk Steam.cmd",
                         "autoexec.cfg", "event.cfg", "cs2.exe", "FortniteClient", "VALORANT", "original.json"):
                self.assertIn(item, body)
            self.assertNotIn("StationDesk Field", body)
            self.assertNotIn("__CLIENT__", body)
            if file == "Stage18.ps1":
                self.assertIn("    Test-AppliedStudio\n    if (!(Confirm-PeStep '3   Accounts'", body)
            else:
                self.assertIn('    Test-AppliedStudio\n    function Assert-AccountDestination', body)
                self.assertIn('    Assert-AccountDestination\n    & "$PSScriptRoot\\10-Accounts.ps1" -WindowsDrive W:\n    Assert-AccountDestination', body)
                self.assertIn("\nTest-AppliedStudio\n$applied=Get-Partition", body)
            if shutil.which("powershell.exe"):
                check = r"""
$tokens=$errors=$null
$null=[Management.Automation.Language.Parser]::ParseFile($env:SCRIPT,[ref]$tokens,[ref]$errors)
if ($errors){throw $errors[0]}
. "$env:STARTUP"
$sha=[Security.Cryptography.SHA256]::Create()
try{$hash=[BitConverter]::ToString($sha.ComputeHash((Get-StartupCommandBytes4))).Replace('-','')}finally{$sha.Dispose()}
if (![IO.File]::ReadAllText($env:SCRIPT).Contains($hash)){throw 'Startup hash differs'}
"""
                result = subprocess.run(
                    ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
                     "-Command", check], capture_output=True, timeout=30,
                    env={**os.environ, "SCRIPT": str(self.output / file),
                         "STARTUP": str(kit.ROOT / "management/Studio/SteamStartup.ps1")},
                )
                self.assertEqual(result.returncode, 0, result.stderr)

    def release(self):
        client = "AB12" * 16
        data = []
        games = []
        r = kit.event18_receipt
        for index, (name, root) in enumerate(r.ROOTS.items()):
            data.append(f"{'A' * 64}  9  {root}\\{r.MAIN[name]}")
            games.append(dict(Game=name, ManifestHash=str(index) * 64, AssetHash=str(index + 3) * 64,
                              Files=3 if not index else 1, Bytes=19 if not index else 9))
        preset = {"event.cfg": "B" * 64, "autoexec.cfg": "C" * 64}
        for name, pin in preset.items():
            data.append(f"{pin}  5  {r.ROOTS['CS2']}\\game\\csgo\\cfg\\{name}")
        hashes = self.root / "GameFiles.sha256"
        hashes.write_bytes(("\r\n".join(data) + "\r\n").encode())
        receipt = self.root / "Receipt.json"
        payload = dict(
            Schema="StationDesk.Offline18.1", Status="Verified offline", BaseOnly=False,
            IncludesGameAssets=True, PrivacyChecked=True, UserSteamStartup=True, Edition="Professional",
            Language="pl-PL", Index=1, WindowsVersion="10.0.26300.10251", StudioManifest=client,
            ImageVersion="Stage18-StationDesk-4.1-" + client[:16], SHA256=self.pin,
            Bytes=self.wim.stat().st_size, GameFilesSHA256=sha(hashes), FieldManifest=r.FIELD,
            ExpandedBytes=self.expanded, MinimumDiskGiB=447, StationFiles=82, StudioFiles=61,
            GameFiles=5, GameBytes=37, PresetHashes=preset, Games=games,
        )
        receipt.write_bytes(json.dumps(payload).encode())
        return dict(client=client, receipt=receipt, receipt_sha256=sha(receipt), games=hashes)

    def test_published_installer_includes_only_approved_manuals(self):
        args = self.release()
        target = self.root / "Event"
        manifest = kit.build(self.wim, self.pin, target, player_picture=True, **args)
        checks = target, manifest, args["receipt"], args["receipt_sha256"], self.pin, args["client"]

        def verify():
            return copy_review.verify(*checks, player_picture=True, with_manuals=True)

        with self.assertRaisesRegex(ValueError, "player picture"):
            copy_review.verify(*checks, with_manuals=True)
        manuals = {name: (len(name), kit.digest(name.encode())) for name in copy_review.MANUALS}
        with mock.patch.object(copy_review, "MANUALS", manuals):
            with self.assertRaisesRegex(ValueError, "file set"):
                verify()
            for name in manuals:
                (target / name).write_bytes(name.encode())
            self.assertEqual(verify()["Files"], 17)
            with self.assertRaisesRegex(ValueError, "file set"):
                copy_review.verify(*checks, player_picture=True)
            (target / name).write_bytes(b"x" * len(name))
            with self.assertRaisesRegex(ValueError, "Incorrect manual"):
                verify()

    def test_player_picture_media(self):
        args = self.release()
        target = self.root / "Event"
        with self.assertRaisesRegex(ValueError, "pinned StationDesk Client"):
            kit.build(self.wim, self.pin, target, player_picture=True)
        with self.assertRaisesRegex(ValueError, "named Event "):
            kit.build(self.wim, self.pin, self.output, player_picture=True, **args)
        with self.assertRaisesRegex(ValueError, "named Event18"):
            kit.build(self.wim, self.pin, target, **args)
        original = kit.read_templates()["10-Accounts.ps1"]
        with self.assertRaisesRegex(ValueError, "original account helper"):
            kit.picture_accounts(original + b"\n")
        # Verify that a legacy RC11 build still uses the original account template.
        kit.build(self.wim, self.pin, self.output, **args)
        self.assertEqual((self.output / "10-Accounts.ps1").read_bytes(), original)
        self.assertNotIn("PlayerPicture", (self.output / "Stage18.ps1").read_text())
        self.assertNotIn("icacls.exe", (self.output / "Deploy-Station.ps1").read_text())

        pin = kit.build(self.wim, self.pin, target, player_picture=True, **args)
        script = (target / "Deploy-Station.ps1").read_text()
        self.assertLess(script.index("Game installation size mismatch"), script.index("icacls.exe"))
        self.assertIn('if ($FullGames) {', script)
        self.assertIn('if ($LASTEXITCODE -ne 0) {throw "Unable to inherit', script)
        self.assertNotIn("icacls.exe", (target / "Stage18.ps1").read_text())
        checks = target, pin, args["receipt"], args["receipt_sha256"], self.pin, args["client"]
        self.assertEqual(copy_review.verify(*checks, player_picture=True)["ImageSHA256"], self.pin)
        with self.assertRaisesRegex(ValueError, "digest differs"):
            copy_review.verify(*checks)
        self.assertEqual(sha(target / "Windows18.wim"), self.pin)
        for folder in (self.output, target):
            launcher = (folder / "Stage18.ps1").read_text()
            deploy = (folder / "Deploy-Station.ps1").read_text()
            self.assertIn(sha(folder / "Stage18.ps1"), (folder / "Start.cmd").read_text())
            for name in (*kit.PINS, "START.txt", ".ventoyignore", "GameFiles.sha256"):
                self.assertIn(f'Assert-PeItem "$media\\{name}" $false \'{sha(folder / name)}\'', launcher)
            for script in (launcher, deploy):
                self.assertIn(rf"$marker='X:\Windows\Temp\{folder.name}.applied'", script)
                self.assertIn(self.pin, script)
                self.assertIn(args["client"], script)
                self.assertIn(sha(args["games"]), script)
            self.assertIn(rf"^[A-Z]:\\{folder.name}\z", launcher)
            self.assertIn(rf"^[A-Z]:\\{folder.name}$", deploy)
            self.assertIn("Test-AppliedStudio -FullGames", deploy)
            for game in kit.event18_receipt.ROOTS.values():
                self.assertIn(game, deploy)
        for name in ("Stage18.ps1", "Deploy-Station.ps1"):
            script = (target / name).read_text()
            self.assertNotIn("Event18", script)
            self.assertIn(r"Studio\PlayerPicture.ps1", script)
            self.assertIn(r"Studio\Mark.png", script)
            self.assertIn(sha(kit.ROOT / "management/Studio/Mark.png"), script)
            self.assertNotIn("__PICTURE__", script)
        guide = (target / "START.txt").read_text()
        for name in ("Start", "Deploy", "Inspect", "Accounts"):
            self.assertIn(rf"E:\Event\{name}.cmd", guide)
        self.assertNotIn("Event18", guide)

        def commands(body):
            xml = body.decode("utf-8-sig").split("$source=@'", 1)[1].split("'@", 1)[0].strip()
            root = ET.fromstring(xml)
            return [(x.findtext("{*}Order"), x.findtext("{*}Path")) for x in
                    root.findall("./{*}settings[@pass='specialize']/{*}component/{*}RunSynchronous/{*}RunSynchronousCommand")]

        account = target / "10-Accounts.ps1"
        actual = commands(account.read_bytes())
        self.assertEqual([order for order, _ in actual], ["1", "2", "3"])
        self.assertEqual(actual[1:], commands(original)[1:])
        path = actual[0][1]
        self.assertIn("-ExecutionPolicy RemoteSigned", path)
        self.assertIn("Get-LocalUser Administrator -EA Stop", path)
        self.assertLess(path.index("'*-500'"), path.index("try{"))
        self.assertIn(r"& 'C:\Program Files\StationDesk\Studio\PlayerPicture.ps1'", path)
        self.assertLessEqual(len(path), 259)
        if shutil.which("powershell.exe"):
            # Run the Client's real cleanup predicate on a preview, never setup or cleanup.
            command = r"""
$ErrorActionPreference='Stop'
foreach ($leaf in '10-Accounts.ps1','Deploy-Station.ps1','Stage18.ps1'){
    $tokens=$errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile((Join-Path $env:FIXTURE $leaf),[ref]$tokens,[ref]$errors)
    if ($errors){throw $errors[0]}
}
. (Join-Path $env:FIXTURE '10-Accounts.ps1') -Preview -ComputerName PC-02
. $env:STATION_CHECKS
$file=Join-Path $env:FIXTURE 'preview.xml'
try {
    foreach($number in 1..15){
        $seat='PC-{0:D2}' -f $number
        $doc=New-EventAnswer -SeatName $seat
        $doc.Save($file)
        Assert-FieldAnswer $file $seat
    }
    function Assert-RefusedPreview($Name) {
        try {Assert-FieldAnswer $file $Name}
        catch {if ($_.Exception.Message -like 'Unexpected cached answer.*'){return};throw}
        throw 'Accepted an unexpected cached answer.'
    }
    Assert-RefusedPreview 'PC-01'
    $steps=$doc.unattend.settings[0].component[1].RunSynchronous
    $null=$steps.AppendChild($steps.LastChild.CloneNode($true))
    $doc.Save($file)
    Assert-RefusedPreview $seat
} finally {
    if (Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file}
}
"""
            result = subprocess.run(
                ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned", "-Command", command],
                capture_output=True, timeout=30, env={**os.environ, "FIXTURE": str(target),
                                                     "STATION_CHECKS": str(kit.ROOT / "management/Field/Station.ps1")},
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(b"Preview only", result.stdout)
        account.write_bytes(original)
        with self.assertRaisesRegex(ValueError, "Media content mismatch"):
            copy_review.verify(*checks, player_picture=True)

    def test_pinned_offline_receipt(self):
        args = self.release()
        source = self.root / "Ingest" / "Windows18.wim"
        source.parent.mkdir()
        self.wim.rename(source)
        result = kit.build(source, self.pin, self.output, link_staged=True, **args)
        self.dism.assert_not_called()
        self.assertEqual(result, sha(self.output / "SHA256SUMS.txt"))
        self.assertTrue(source.samefile(self.output / "Windows18.wim"))
        self.assertEqual(sha(args["games"]), sha(self.output / "GameFiles.sha256"))
        deploy = (self.output / "Deploy-Station.ps1").read_text()
        self.assertIn("'GameFiles.sha256','Windows18.wim'", deploy)
        self.assertIn(sha(args["games"]), deploy)
        self.assertIn(sha(args["games"]), (self.output / "Stage18.ps1").read_text())
        self.assertIn("Test-AppliedStudio -FullGames\n$applied=Get-Partition", deploy)
        self.assertIn("if ($bytes -ne 37L)", deploy)
        self.assertIn("if ($rows.Length -ne 5)", deploy)
        self.assertNotIn("__PIN__", deploy)
        if shutil.which("powershell.exe"):
            command = r"""
$tokens=$errors=$null
$null=[Management.Automation.Language.Parser]::ParseFile($env:SCRIPT,[ref]$tokens,[ref]$errors)
if ($errors){throw $errors[0]}
"""
            res = subprocess.run(
                ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", command],
                capture_output=True, timeout=30, env={**os.environ, "SCRIPT": str(self.output / "Deploy-Station.ps1")},
            )
            self.assertEqual(res.returncode, 0, res.stderr)

    def test_independent_media_readback(self):
        args = self.release()
        pin = kit.build(self.wim, self.pin, self.output, **args)

        def verify():
            return copy_review.verify(self.output, pin, args["receipt"], args["receipt_sha256"],
                                      self.pin, args["client"])

        valid = verify()
        self.assertEqual(valid["Files"], len(list(self.output.iterdir())))
        self.assertEqual(valid["MinimumDiskGiB"], 447)
        for name in ("Start.cmd", "Stage18.ps1", "SHA256SUMS.txt", "Deploy-Station.ps1",
                     "GameFiles.sha256", "Windows18.wim", ".ventoyignore"):
            path = self.output / name
            original = path.read_bytes()
            path.write_bytes(bytes([original[0] ^ 1]) + original[1:] if original else b"unexpected")
            with self.assertRaises(ValueError, msg=name):
                verify()
            path.write_bytes(original)
        self.assertEqual(verify()["ImageSHA256"], self.pin)
        unexpected = self.output / "extra.txt"
        unexpected.write_bytes(b"fixture")
        with self.assertRaisesRegex(ValueError, "file set"):
            verify()
        unexpected.unlink()
        (self.output / "Inspect.cmd").unlink()
        with self.assertRaisesRegex(ValueError, "file set"):
            verify()

    def test_reject_incomplete_or_changed_receipts(self):
        args = self.release()
        with self.assertRaisesRegex(ValueError, "Ingest"):
            kit.build(self.wim, self.pin, self.output, link_staged=True, **args)
        original = json.loads(args["receipt"].read_bytes())
        with self.assertRaisesRegex(ValueError, "receipt SHA"):
            kit.build(self.wim, self.pin, self.output, **dict(args, receipt_sha256="D" * 64))
        for field, value in (
            ("StudioManifest", "F" * 64), ("UserSteamStartup", False), ("PrivacyChecked", 1),
            ("Index", True), ("WindowsVersion", "10"), ("GameBytes", 38), ("PresetHashes", {}),
            ("GameFilesSHA256", "E" * 64), ("Games", original["Games"][:2]), ("MinimumDiskGiB", 128),
            ("ExpandedBytes", 0), ("Bytes", self.wim.stat().st_size + 1), ("BaseOnly", True),
        ):
            with self.subTest(field=field):
                args["receipt"].write_bytes(json.dumps({**original, field: value}).encode())
                args["receipt_sha256"] = sha(args["receipt"])
                with self.assertRaises(ValueError):
                    kit.build(self.wim, self.pin, self.output, **args)
                self.assertFalse(self.output.exists())
        self.dism.assert_not_called()

    def test_unsafe_game_manifest(self):
        args = self.release()
        records = args["games"].read_bytes()
        for bad in (b"..\\tmp", b"COM1", b"X.", b"X:bad", b"X/abc"):
            with self.subTest(path=bad), self.assertRaises(ValueError):
                kit.event18_receipt.file_summary(records.replace(b"bin\\win64", bad))
        with self.assertRaises(ValueError):
            kit.event18_receipt.file_summary(records + records)

    def test_large_image_guards(self):
        files = kit.read_templates()
        length = 300 * kit.GIB + 1
        kit.render(files, self.pin, length, self.expanded)
        deploy = files["Deploy-Station.ps1"].decode("ascii")
        for value in ("Event16", "Stage16", "Windows14.wim", kit.ORIGINAL_WIM, "16228333130"):
            self.assertNotIn(value, deploy)
        for value in (
            r"X:\Windows\Temp\Event18.applied", "$record.Image -eq $ExpectedSHA256",
            f"$file.Length -eq {length}", self.pin, "Windows18.wim", "IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE",
            "Use x64 Windows PowerShell in WinPE", "UEFI boot required", "Reference.sha256",
            "Recovery copy mismatch", "Unexpected station path", "Unexpected checker type",
        ):
            self.assertIn(value, deploy)
        steps = [
            "Test-Payload $true", "$images.Count -eq 1", f"$expanded -eq {self.expanded}",
            "$target.Size -ge 447GB", "$serial=Read-Host", "$consent=Read-Host",
            "Assert-StationConsent $target", "Assert-StationIdentity $source $currentSource",
            "Assert-StationIdentity $target $current", "Invoke-StationDiskPart @(",
            "SizeRemaining -ge ($expanded + 32GB)", "/Apply-Image", "/Verify /CheckIntegrity",
            "if (Test-Path -LiteralPath $checker)", r'[IO.File]::Copy("$PSScriptRoot\Test-StationBoot.ps1"',
            "Post-boot checker mismatch", "Assert-StationIdentity $target $applied", "-NoClobber",
        ]
        positions = [deploy.index(step) for step in steps]
        self.assertEqual(positions, sorted(positions))
        target = files["Target.ps1"].decode("ascii")
        self.assertIn("$t.Size -lt 447GB", target)
        self.assertNotIn("128GB", target)
        self.assertEqual(kit.required_gib(1), 128)
        self.assertEqual(kit.required_gib(410 * kit.GIB), 446)
        for invalid in (0, -1, True, 1.5, 1 << 63):
            with self.assertRaises(ValueError):
                kit.required_gib(invalid)

    def test_refuse_source_tampering(self):
        with mock.patch.object(kit, "FIELD_PE_PIN", "0" * 64):
            with self.assertRaisesRegex(ValueError, "Field PE"):
                kit.render(kit.read_templates(), self.pin, 3, self.expanded)
        with mock.patch.dict(kit.PINS, {"Target.ps1": "0" * 64}):
            with self.assertRaisesRegex(ValueError, "Target.ps1"):
                kit.build(self.wim, self.pin, self.output)
        self.dism.assert_not_called()
        self.assertEqual(list(self.root.iterdir()), [self.wim])

    @unittest.skipUnless(shutil.which("powershell.exe"), "Windows PowerShell required")
    def test_multi_ssd_selection(self):
        kit.build(self.wim, self.pin, self.output, **self.release())
        launch = (self.output / "Stage18.ps1").read_text()
        deploy = (self.output / "Deploy-Station.ps1").read_text()
        self.assertIn("-Mode $Mode -Selection $selection", launch)
        self.assertIn("$selection.Display", launch)
        self.assertIn("Assert-StationInventoryStamp @(Get-Disk)", launch)
        self.assertNotIn("@(Get-Disk).Count -ne 2", launch)
        self.assertNotIn("$disks.Count -eq 2", deploy)
        self.assertIn("$record.Inventory", deploy)
        self.assertIn("$record.Number -ceq [string]$target.Number", deploy)
        self.assertIn("Assert-SelectedVolumes\n$bootArgs=", deploy)
        self.assertIn("Assert-SelectedVolumes\n$re='R:", deploy)
        self.assertIn("Assert-SelectedVolumes -RecoveryHidden", deploy)
        self.assertNotRegex(deploy.lower(), r"\b(?:clean|clear-disk|set-disk|remove-partition)\b")
        for line in deploy.splitlines():
            if "select disk " in line.lower():
                self.assertIn('"select disk $number"', line)
        stages = ["Select-StationTarget", "Test-Payload $true", "Assert-StationConsent $target",
                  "Assert-StationInventoryStamp $inventory", "-Number $number", "Invoke-StationDiskPart @(",
                  "Assert-SelectedVolumes\n$null=New-Item", "/Apply-Image", "$bootArgs=", "set id=",
                  "Test-AppliedStudio -FullGames", "Inventory=$Selection.Stamp"]
        positions = [deploy.index(stage) for stage in stages]
        self.assertEqual(positions, sorted(positions))
        result = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
             "-File", str(kit.ROOT / "deployment/18-Rebuild/Test-Target18.ps1"),
             "-TargetScript", str(self.output / "Target.ps1"), "-MinimumGiB", "447"],
            capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(b"PASS Event18 multi-disk", result.stdout)

    def test_refuse_unverified_wim(self):
        for invalid in ("", "b" * 63, "g" * 64, kit.ORIGINAL_WIM.lower(), "f" * 64):
            with self.assertRaises(ValueError):
                kit.build(self.wim, invalid, self.output)
        self.wim.write_bytes(b"")
        with self.assertRaises(ValueError):
            kit.build(self.wim, sha(self.wim), self.output)
        self.dism.assert_not_called()
        self.assertEqual(list(self.root.iterdir()), [self.wim])

    def test_no_overwrite(self):
        for output in (self.root / "Event16", self.root / "Event18" / ".." / "Event18"):
            with self.assertRaises(ValueError):
                kit.build(self.wim, self.pin, output)
        self.output.mkdir()
        sentinel = self.output / "existing"
        sentinel.write_bytes(b"preserve")
        with self.assertRaises(FileExistsError):
            kit.build(self.wim, self.pin, self.output)
        self.assertEqual(sentinel.read_bytes(), b"preserve")
        self.assertEqual(list(self.output.iterdir()), [sentinel])
        self.dism.assert_not_called()

    def test_failed_checks_leave_no_kit(self):
        with mock.patch.object(shutil, "disk_usage", return_value=mock.Mock(free=0)):
            with self.assertRaisesRegex(ValueError, "space"):
                kit.build(self.wim, self.pin, self.output)
        self.dism.assert_not_called()
        with self.assertRaisesRegex(ValueError, "differs"):
            kit.build(self.wim, self.pin, self.output, self.expanded - 1)
        self.dism.side_effect = ValueError("multi-index")
        with self.assertRaisesRegex(ValueError, "multi-index"):
            kit.build(self.wim, self.pin, self.output)
        self.dism.side_effect = None
        with mock.patch.object(kit, "file_digest", side_effect=[self.pin, "bad"]):
            with self.assertRaisesRegex(ValueError, "Read-back"):
                kit.build(self.wim, self.pin, self.output)
        self.assertEqual(list(self.root.iterdir()), [self.wim])

    @unittest.skipUnless(shutil.which("powershell.exe"), "Windows PowerShell required")
    def test_powershell_parser_and_synthetic_disks(self):
        kit.build(self.wim, self.pin, self.output)
        command = r"""
$ErrorActionPreference='Stop'
$kit=$env:TEST_KIT
foreach ($file in Get-ChildItem -LiteralPath $kit -Filter '*.ps1') {
    $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$null,[ref]$errors)
    if ($errors) {throw $errors[0]}
}
. "$kit\Target.ps1"
$media=[pscustomobject]@{Number=3;BusType='USB';UniqueId='source';SerialNumber='USB-1234';Path='usb'}
$disk=[pscustomobject]@{
    Number=7;FriendlyName='Internal SSD';BusType='NVMe';SerialNumber='ABCD-12345'
    IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false
    HealthStatus='Healthy';OperationalStatus=@('Online');Size=447GB;PartitionStyle='RAW'
    LogicalSectorSize=512;NumberOfPartitions=0;UniqueId='destination';Path='nvme'
}
function Reject([scriptblock]$Test) {
    try {& $Test | Out-Null} catch {return}
    throw 'Unsafe acceptance'
}
if ((Get-StationTarget @($media,$disk) 3).Number -ne 7) {throw 'Expected disk 7'}
Assert-StationConsent $disk 'ABCD-12345' 'DEPLOY 7'
Reject {Assert-StationConsent $disk 'ABCD-12345' 'DEPLOY 3'}
Reject {Assert-StationConsent $disk 'wrong' 'DEPLOY 7'}
Reject {Get-StationTarget @($media,$disk,$disk) 3}
$disk.Size=447GB - 1
Reject {Get-StationTarget @($media,$disk) 3}
$disk.Size=1024GB
$disk.PartitionStyle='GPT'
Reject {Get-StationTarget @($media,$disk) 3}
'PASS'
"""
        result = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
             "-Command", command],
            env={**os.environ, "TEST_KIT": str(self.output)}, capture_output=True, timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(b"PASS", result.stdout)


class TestRestoreInputs(unittest.TestCase):
    def setUp(self):
        if __package__:
            from . import restore_game_inputs as restore
        else:
            import restore_game_inputs as restore
        self.tool = restore
        tmp = tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parent)
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.current, self.mount, self.output = root / "c", root / "m", root / "o"

        def put(path, data):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            return sha(path)

        self.marker = self.mount / "Program Files/StationDesk/ImageVersion.txt"
        self.client_pin = "A" * 64
        put(self.marker, b"Stage18-StationDesk-4.1-AAAAAAAAAAAAAAAA")
        inventory = self.current / "Inputs/Games"
        catalog = dict(MainFolder="GameContent-20260101-120000-01234567",
                       AdditionalFolder="GameAssets-20260101-120000-01234567",
                       Games=[], TotalFiles=6, TotalBytes=24)
        self.expected = {}
        rows = []
        for game, base in restore.ROOTS.items():
            entry = {"Game": game}
            catalog["Games"].append(entry)
            for group, kind, rel in (("Main", "GameContent", kit.event18_receipt.MAIN[game]),
                                     ("Additional", "GameAssets", r"assets\extra.bin")):
                data = f"{len(rows):04}".encode()
                folder = Path(catalog[group + "Folder"]) / game
                installed = base + "\\" + rel
                self.payload = self.mount / installed.replace("\\", "/")
                digest = put(self.payload, data)
                rows.append(f"{digest}  4  {installed}\r\n")
                raw = f"StationDesk {kind} 1 {game}\r\n{digest}  4  {rel}\r\n".encode()
                self.manifest = inventory / f"{group}-{game}.sha256"
                entry[group + "SHA256"] = put(self.manifest, raw)
                self.expected[folder / "Files" / rel.replace("\\", "/")] = data
                self.expected[folder / "SHA256SUMS.txt"] = raw
        for name in ("event.cfg", "autoexec.cfg"):
            digest = put(self.current / "Apps/Client/Studio/Defaults" / name, b"cfg")
            rows.append(f"{digest}  3  {restore.ROOTS['CS2']}\\game\\csgo\\cfg\\{name}\r\n")
        self.installed = self.current / "Event/GameFiles.sha256"
        self.catalog = inventory / restore.CATALOG
        self.catalog_pin = put(self.catalog, json.dumps(catalog).encode())
        self.game_pin = put(self.installed, "".join(rows).encode())

    def restore(self):
        self.tool.restore(self.current, self.mount, self.output, *self.tool.plan(self.current, self.catalog_pin, self.game_pin), client_pin=self.client_pin)

    def test_exact_inputs(self):
        manifests, files = self.tool.plan(self.current, self.catalog_pin, self.game_pin)
        self.assertEqual((len(manifests), len(files)), (6, 6))
        self.assertFalse(self.output.exists())
        self.restore()
        actual = {p.relative_to(self.output): p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, self.expected)

    def test_changed_metadata(self):
        for path in (self.catalog, self.installed, self.manifest, self.current / "Apps/Client/Studio/Defaults/event.cfg"):
            with self.subTest(path=path.name):
                original = path.read_bytes()
                path.write_bytes(original + b"x")
                with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                    self.tool.plan(self.current, self.catalog_pin, self.game_pin)
                path.write_bytes(original)
        self.assertFalse(self.output.exists())

    def test_mounted_content_mismatch(self):
        self.payload.write_bytes(b"oops")
        with self.assertRaisesRegex(ValueError, "Copy mismatch"):
            self.restore()
        self.assertFalse(list(self.output.rglob("SHA256SUMS.txt")))

    def test_wrong_mount(self):
        self.marker.write_bytes(b"x" * self.marker.stat().st_size)
        with self.assertRaisesRegex(ValueError, "offline image identity"):
            self.restore()
        self.assertFalse(self.output.exists())

    def test_guard_output(self):
        self.output.mkdir()
        for candidate in (self.output, self.mount / "new", self.current / "new", Path(self.output.anchor)):
            with self.subTest(output=candidate), self.assertRaises(ValueError):
                self.tool.restore(self.current, self.mount, candidate, *self.tool.plan(self.current, self.catalog_pin, self.game_pin), client_pin=self.client_pin)
        self.assertFalse(list(self.output.iterdir()))


if __name__ == "__main__":
    unittest.main()
