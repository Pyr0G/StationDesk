"""Read the sealed Windows checkpoint from a standalone powered-off VirtualBox disk."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys
import uuid

from dissect.ntfs import NTFS
from dissect.ntfs.exceptions import FileNotFoundError as Missing
from dissect.regf.regf import RegistryHive

from vdi_reader import Vdi, PartitionStream, read_gpt

SEALED = "IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE"
BASIC_DATA = uuid.UUID("ebd0a0a2-b9e5-4433-87c0-68b6b72699c7")
MAINT = "Program Files/Station Maintenance/"
CONFIG = "Windows/System32/config/"


def require(condition, label):
    if not condition:
        raise ValueError(label)


def value(hive, path, name):
    return hive.open(path.replace("/", "\\")).value(name).value


def verify(fs, manifest, policies):
    def get(path):
        return fs.mft.get(path.replace("/", "\\"))

    def exists(path):
        try:
            get(path)
        except Missing:
            return False
        return True

    def file(path):
        item = get(path)
        require(not item.is_dir() and not item.is_reparse_point() and item.size() > 0,
                f"Expected a populated file at {path}")
        return item

    def contents(path):
        item = file(path)
        require(item.size() <= 8 << 20, f"Unexpected size for {path}")
        return item.open().read()

    def hive(path):
        stream = file(path).open()
        header = stream.read(512)
        require(header[:4] == b"regf", f"Invalid hive signature at {path}")
        checksum = 0
        for word, in struct.iter_unpack("<I", header[:508]):
            checksum ^= word
        checksum = {0: 1, 0xFFFFFFFF: 0xFFFFFFFE}.get(checksum, checksum)
        require(checksum == int.from_bytes(header[508:], "little"), f"Hive checksum mismatch at {path}")
        stream.seek(0)
        h = RegistryHive(stream)
        require(not h.in_transaction, f"Incomplete hive transaction at {path}")
        return h

    for folder in ("Windows", "Windows/Panther", "Windows/Setup", "Windows/Setup/State",
                   "Windows/System32", "Windows/System32/config", "Users", "Users/User", "Users/Administrator"):
        item = get(folder)
        require(item.is_dir() and not item.is_reparse_point(), f"Unexpected directory at {folder}")
    state = contents("Windows/Setup/State/State.ini").decode("utf-8-sig")
    entries = [line.split("=", 1)[1].strip() for line in state.splitlines()
               if re.match(r"^\s*ImageState\s*=", line, re.I)]
    require(entries in ([SEALED], [f'"{SEALED}"']), "Setup state file is not sealed")
    sw = hive(CONFIG + "SOFTWARE")
    system = hive(CONFIG + "SYSTEM")
    require(value(sw, "Microsoft/Windows/CurrentVersion/Setup/State", "ImageState") == SEALED,
            "Setup registry state is not sealed")
    tag = get("Windows/System32/Sysprep/Sysprep_succeeded.tag")
    require(not tag.is_dir() and not tag.is_reparse_point(), "Missing Sysprep success marker")
    user = hive("Users/User/NTUSER.DAT")
    file("Users/Administrator/NTUSER.DAT")
    print(f"PASS {SEALED} in both sources and both profiles present")

    template = hive(CONFIG + "BCD-Template")
    require(any(template.open("Objects").subkeys()), "Empty BCD template")
    for path in ("Windows/Boot/EFI/bootmgfw.efi", "Windows/System32/winload.efi", "Windows/System32/bcdboot.exe"):
        file(path)
    print("PASS BCD template readable, EFI boot manager, loader and BCDBoot files present")

    # Earlier Audit Mode sessions also write to this log. Inspect only the last generalize pass.
    log = contents("Windows/System32/Sysprep/Panther/setupact.log").decode("utf-8-sig", "replace")
    _, marker, latest = log.rpartition("SYSPRP WinMain:Processing 'cleanup' external provider request.")
    require(marker and "Sysprep_succeeded.tag" in latest and "Processing system shutdown request" in latest,
            "Review the last generalization and shutdown in the Sysprep log")
    errors = [line for line in latest.splitlines() if re.search(r",\s+Error\s+", line)]
    if errors:
        known = ("BiUpdateEfiEntry failed c000000d", "BiExportBcdObjects failed c000000d",
                 "BiExportStoreAlterationsToEfi failed c000000d",
                 "Failed to export alterations to firmware. Status: c000000d")
        require(len(errors) == len(known) and all(line.rstrip().endswith("SYSPRP BCD: " + msg)
                                                  for line, msg in zip(errors, known)),
                "Unexpected Sysprep errors. Review the log locally")
        print("REVIEW Four BCD firmware export errors c000000d. Test UEFI boot on an independent copy.")
    else:
        print("PASS No logged errors in the last generalize phase")

    for path in ("", "Windows/Panther/", "Windows/Panther/Unattend/", "Windows/System32/Sysprep/"):
        for name in ("Unattend.xml", "Autounattend.xml"):
            require(not exists(path + name), f"Existing setup answer at {path}{name}")
    for path in ("Windows/Panther/unattend-original.xml", "Windows/Setup/StationProvision.xml",
                 MAINT + "ManagementState.json", MAINT + "StationIdentity.json"):
        require(not exists(path), f"Unexpected state at {path}")
    for h, key, name in ((system, "Setup", "UnattendFile"),
                         (sw, r"Microsoft\Windows NT\CurrentVersion\Winlogon", "DefaultPassword")):
        require(all(v.name.casefold() != name.casefold() for v in h.open(key).values()),
                f"Unexpected {name} registry entry")
    print("PASS No staged answer, provisioning file, named setup override or Winlogon password value")

    entries = [line.split() for line in manifest.read_text(encoding="utf-8-sig").splitlines() if line.strip()]
    require(len(entries) == 8 and len({name.lower() for name, _ in entries}) == 8,
            "Expected eight distinct maintenance files")
    for name, digest in entries:
        require(re.fullmatch(r"[\w-]+\.(ps1|cmd)", name, re.I), "Invalid manifest entry")
        require(hashlib.sha256(contents(MAINT + name)).hexdigest() == digest.lower(), f"Changed file {name}")
    file(MAINT + "UserPolicy-Before.json")
    print("PASS Eight Stage 13 hashes and restriction rollback file")

    cs = "ControlSet%03d" % value(system, "Select", "Current")
    require(value(system, cs + "/Services/sshd", "Start") == 4, "SSH server is not disabled")
    require(value(system, cs + "/Control/Terminal Server", "fDenyTSConnections") == 1, "Review RDP")
    if exists("ProgramData/ssh"):
        for name in get("ProgramData/ssh").listdir(ignore_dos=True):
            require(not re.search(r"^ssh_host_|authorized_keys", name, re.I), "SSH key artifact")
    print("PASS SSH disabled, RDP denied, no named host keys, authorization or enrollment files")

    items = json.loads(policies.read_text(encoding="utf-8-sig"))
    require(len(items) == 46 and len({(i["Key"].lower(), i["Name"].lower()) for i in items}) == 46,
            "Expected 46 distinct Stage 11 Standard settings")
    for i in items:
        actual = user.open(i["Key"]).value(i["Name"])
        expected = i["Value"]
        require(actual.type == (1 if isinstance(expected, str) else 4) and actual.value == expected,
                f"Unexpected player policy {i['Name']}")
    print("PASS All 46 Standard player restrictions match by type and value")
    ms = "Software/Microsoft/"
    dvr = ms + "Windows/CurrentVersion/GameDVR"
    for key, name, expected in ((ms + "GameBar", "AutoGameModeEnabled", 1),
                                ("System/GameConfigStore", "GameDVR_Enabled", 0),
                                (dvr, "AppCaptureEnabled", 0), (dvr, "HistoricalCaptureEnabled", 0),
                                ("Control Panel/Mouse", "MouseSpeed", "0")):
        require(value(user, key, name) == expected, f"Unexpected {name} setting")
    dx = value(user, ms + "DirectX/UserGpuPreferences", "DirectXUserGlobalSettings")
    require(re.search(r"(?:^|;)\s*SwapEffectUpgradeEnable\s*=\s*1\s*(?:;|$)", dx), "Windowed optimizations")
    print("PASS Player Game Mode, windowed optimizations, recording and pointer settings")

    plans = cs + "/Control/Power/User/PowerSchemes"
    plan = plans + "/" + value(system, plans, "ActivePowerScheme")
    for policy in ("238c9fa8-0aad-41ed-83f4-97be242c8f20/29f6c1db-86da-48c5-9fdb-f2b67b1f44da",
                   "7516b95f-f776-4464-8c53-06167f40cc99/3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e"):
        for source in ("AC", "DC"):
            require(value(system, plan + "/" + policy, source + "SettingIndex") == 0,
                    f"Unexpected {source} timeout for {policy}")
    print("PASS Active plan has zero idle sleep and display timeouts on AC and battery")

    brand = "ProgramData/Branding/"
    for name in ("Base/Desktop.png", "Base/LockScreen.png", "Active/Desktop.bmp", "Apply-StationBranding.ps1",
                 "Set-StationBranding.ps1", "Change.cmd", "Restore.cmd", "Refresh.cmd"):
        file(brand + name)
    locks = [n for n in get(brand + "Active").listdir(ignore_dos=True) if re.fullmatch("Lock-.+[.]png", n, re.I)]
    require(len(locks) == 1, "Expected one active lock screen PNG")
    file(brand + "Active/" + locks[0])
    jpg = "Windows/Web/Screen/Station08-" + locks[0][:-4] + ".jpg"
    file(jpg)
    configured = value(sw, "Microsoft/Windows/CurrentVersion/PersonalizationCSP", "LockScreenImagePath")
    require(configured.replace("\\", "/").lower() == "c:/" + jpg.lower(), "Lock screen path")
    print("PASS Branding files and configured lock screen path")

    pf, x86 = "Program Files/", "Program Files (x86)/"
    chrome = "Google/Chrome/Application/chrome.exe"
    apps = {
        "Chrome": [pf + chrome, x86 + chrome],
        "Steam": [pf + "Steam/steam.exe", x86 + "Steam/steam.exe"],
        "Epic": ["Users/User/AppData/Local/Epic Games/Launcher/EpicGamesLauncher.exe"],
        "Riot": ["Riot Games/Riot Client/RiotClientServices.exe",
                 "Riot Games/Riot Client/RiotClientElectron/Riot Client.exe"],
        "G HUB": [pf + "LGHUB/lghub.exe"],
        "HWiNFO64": [pf + "HWiNFO64/HWiNFO64.exe", pf + "HWiNFO/HWiNFO64.exe"],
    }
    for name, candidates in apps.items():
        require(any(exists(path) and file(path) for path in candidates), f"Missing {name}")
    print("PASS Executable files present for " + ", ".join(apps))
    return bool(errors)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vdi", type=Path)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--policies", type=Path, required=True)
    parser.add_argument("--source-ids", type=Path, help="Save private disk and Windows partition GUIDs for Stage 15")
    args = parser.parse_args()
    require(args.vdi.suffix.lower() == ".vdi" and args.vdi.is_file(), "Expected an offline VDI")
    before = args.vdi.stat()
    with Vdi(args.vdi) as disk:
        disk_id, parts = read_gpt(disk)
        windows = [p for p in parts if p.type_guid == BASIC_DATA]
        require(len(windows) == 1, "Expected one Microsoft basic data partition")
        with PartitionStream(disk, windows[0]) as volume:
            require(volume.read(11)[3:] == b"NTFS    ", "Expected NTFS")
            volume.seek(0)
            print(f"PASS Both GPT copies, {len(parts)} partitions, Windows NTFS at slot {windows[0].index}")
            review = verify(NTFS(volume), args.manifest, args.policies)
    after = args.vdi.stat()
    require((before.st_size, before.st_mtime_ns) == (after.st_size, after.st_mtime_ns),
            "VDI changed during inspection")
    if args.source_ids:
        require(windows[0].index == 3 and disk_id != windows[0].guid, "Unexpected Stage 15 source layout")
        with args.source_ids.open("x", encoding="ascii") as output:
            output.write(f"{disk_id} {windows[0].guid}\n")
    if review:
        print("REVIEW Windows seal verified. UEFI boot needs independent testing.")
        return 2
    print("PASS Offline Stage 14 checks complete. Test boot separately.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as error:
        print(f"STOP {type(error).__name__}: {error}", file=sys.stderr)
        sys.exit(1)
