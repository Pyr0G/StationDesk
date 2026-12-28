"""Build a separate StationNet sidecar. Never write into Event or modify a WIM."""
import argparse
import hashlib
import io
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import tempfile
import zipfile

from make_apply import HELPERS, Media, make_apply

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "tools"))
import build_event18 as stage

BASE = HERE.parents[1] / "Current" / "NetworkDeployment"
IMAGE = "Windows18.wim"
MAX_WIM = ((1 << 31) - 1) * (2 << 20)  # Protocol uses signed 32-bit block counts.
MAX_ENTRY = 1 << 20  # Matches the Server receiver-template limit.
SOURCES = ("Program.cs", "Protocol.cs", "Multicast.cs", "Sender.cs", "Receiver.cs")
RECEIVER_FILES = (*HELPERS, "Deploy-Network.ps1", "Target.ps1", "Load.cmd", "Menu.ps1", "StationNet.exe")


def digest(data):
    return hashlib.sha256(data).hexdigest().upper()


def pin(value):
    if not re.fullmatch(r"[a-fA-F0-9]{64}", value):
        raise ValueError("Expected an independently approved SHA-256 digest")
    return value.upper()


def small_file(path):
    if stage.check_path(path).st_size > MAX_ENTRY:
        raise ValueError(f"{path.name} exceeds the 1 MiB network kit limit")
    return path.read_bytes()


def check_event(event: Path, manifest_sha256: str) -> Media:
    """Regenerate the public Stage 18 media. Never execute scripts from the supplied directory."""
    stage.check_path(event, directory=True)
    manifest = small_file(event / "SHA256SUMS.txt")
    if digest(manifest) != pin(manifest_sha256):
        raise ValueError("Event manifest differs from the approved digest")
    image = event / IMAGE
    size = stage.check_path(image).st_size
    if not 0 < size <= MAX_WIM:
        raise ValueError("Unsupported Windows image length")
    # Locate the inputs used by the Stage 18 renderer. Compare the entire
    # regenerated manifest before consuming any of the regenerated helpers.
    deploy = small_file(event / "Deploy-Station.ps1").decode("ascii")

    def field(pattern):
        found = re.findall(pattern, deploy)
        if len(found) != 1:
            raise ValueError("Expected the public Stage 18 installer with Client and game checks")
        return found[0]

    sha = field(r"\$ExpectedSHA256='([A-F0-9]{64})'")
    if sha in (stage.ORIGINAL_WIM, stage.WINDOWS_ONLY_PILOT):
        raise ValueError("Use a verified Stage 18 image with the public Client")
    client = field(r"""Test-ImageFile "\$base\\SHA256SUMS\.txt" '([A-F0-9]{64})'""")
    expanded = int(field(r"\$expanded -eq ([1-9][0-9]{0,18}) -and \$target\.Size -ge "))
    minimum = stage.required_gib(expanded)
    network_minimum = stage.required_gib(expanded + size)
    games = small_file(event / "GameFiles.sha256")
    files = stage.read_templates()
    stage.render(files, sha, size, expanded, client, games, player_picture=True)
    hashes = {name: digest(data) for name, data in files.items()}
    hashes[IMAGE] = sha
    expected = "".join(f"{hashes[k]}  {k}\r\n" for k in sorted(hashes)).encode("ascii")
    if manifest != expected:
        raise ValueError("Event files, image length or Client differ from the public Stage 18 build")
    for name, data in files.items():
        if small_file(event / name) != data:
            raise ValueError(f"Unverified release file {name}")
    print("Checking the entire Windows image against the approved manifest...", flush=True)
    if stage.file_digest(image) != sha:
        raise ValueError("Windows image content differs from the approved release")
    return Media(files, size, sha, expanded, minimum, network_minimum)


def compile_tool(output, *, size=None, sha=None, fixture=None):
    """The test build can only bind loopback. Production pins come from the verified release."""
    if fixture is not None:
        size, sha = len(fixture), digest(fixture)
    if type(size) is not int or not 0 < size <= MAX_WIM or not re.fullmatch(r"[A-F0-9]{64}", sha or ""):
        raise ValueError("Invalid compiled image binding")
    compiler = Path(os.environ["SystemRoot"]) / "Microsoft.NET/Framework64/v4.0.30319/csc.exe"
    with tempfile.TemporaryDirectory(prefix="stationnet-csc-") as tmp:
        release = Path(tmp) / "Release.cs"
        release.write_text(
            "namespace StationNet { internal static class Release {\n"
            f'    internal const long Size = {size}L;\n    internal const string Sha = "{sha}";\n'
            "} }\n", encoding="ascii")
        subprocess.run([compiler, "/nologo", "/noconfig", "/target:exe", "/platform:x64",
                        "/optimize+", "/warnaserror+", "/r:System.dll", "/r:System.Core.dll",
                        *(["/define:LOOPBACK_TEST"] if fixture is not None else []),
                        f"/out:{output / 'StationNet.exe'}", *([] if "StudioSender.cs" in SOURCES else [release]),
                        *[HERE / s for s in SOURCES]],
                       cwd=tmp, check=True)


def write_receiver(kit: Path, media: Media, boot_sha256: str) -> None:
    """Use only the in-memory files regenerated from the approved release."""
    make_apply(kit, media, boot_sha256)
    for name in HELPERS:
        (kit / name).write_bytes(media.files[name])
    for name in ("Load.cmd", "Menu.ps1"):
        (kit / name).write_bytes((HERE / name).read_bytes())
    compile_tool(kit, size=media.size, sha=media.sha)
    if {p.name for p in kit.iterdir()} != set(RECEIVER_FILES) or any(
        p.is_symlink() or not p.is_file() or not 0 < p.stat().st_size <= MAX_ENTRY for p in kit.iterdir()
    ):
        raise ValueError("Unexpected receiver contents")
    print(f"Minimum target disk   {media.network_minimum} GiB including image staging")


def build_template(event, destination, manifest_sha256, boot_sha256):
    """Seal a flat receiver template for Server. The operator creates the key later."""
    event = event.absolute()
    boot_sha256 = pin(boot_sha256)
    destination = destination.absolute()
    stage.check_path(destination.parent, directory=True)
    if destination.resolve() != destination or destination.is_relative_to(event) or destination.suffix != ".zip":
        raise ValueError("Use a separate ZIP path outside Event without redirection")
    if os.path.lexists(destination):
        raise FileExistsError("Choose a new template ZIP without overwriting an existing file")
    media = check_event(event, manifest_sha256)
    with tempfile.TemporaryDirectory(prefix="stationnet-template-") as tmp:
        kit = Path(tmp).resolve()
        write_receiver(kit, media, boot_sha256)
        payload = {name: (kit / name).read_bytes() for name in RECEIVER_FILES}
    archive = io.BytesIO()
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as output:
        for name, data in payload.items():
            output.writestr(name, data)
    with zipfile.ZipFile(archive) as check:
        if check.namelist() != list(payload) or any(check.read(name) != data for name, data in payload.items()):
            raise ValueError("Receiver template verification failed")
    with destination.open("xb") as output:
        output.write(archive.getbuffer())


def build(event, manifest_sha256, boot_sha256):
    event = event.absolute()
    boot_sha256 = pin(boot_sha256)
    if BASE.resolve().is_relative_to(event) or BASE.resolve() != BASE:
        raise ValueError("Use a separate local Current directory without redirection")
    media = check_event(event, manifest_sha256)
    # A fresh folder and 256-bit bearer key for each event. No overwrite or USB writes.
    folder = BASE / ("Batch-" + secrets.token_hex(5))
    folder.mkdir(parents=True, exist_ok=False)
    kit = folder / "StationNet"
    kit.mkdir()
    write_receiver(kit, media, boot_sha256)
    (kit / "session.key").write_bytes(secrets.token_bytes(32))
    manifest = "".join(f"{digest(p.read_bytes())}  {p.name}\r\n" for p in sorted(kit.iterdir()))
    (kit / "Kit.sha256").write_bytes(manifest.encode("ascii"))
    for name in ("Send.cmd", "Send.ps1", "Prepare-Key.ps1"):
        (folder / name).write_bytes((HERE / name).read_bytes())
    (folder / "Kit.pin").write_bytes(digest(manifest.encode("ascii")).encode("ascii"))
    print(f"Private batch folder  {folder}")
    print(f"Receiver kit          {kit}")
    print(f"Kit manifest SHA-256  {digest(manifest.encode('ascii'))}")
    print("Release helpers checked. Send.cmd checks the entire WIM before allowing connections.")
    return folder


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--event", type=Path, default=HERE.parents[1] / "Current/Event")
    parser.add_argument("--template", type=Path, help="write only the keyless receiver ZIP for StationDesk Server")
    parser.add_argument("--manifest-sha256", required=True, help="approved SHA-256 of Event/SHA256SUMS.txt")
    parser.add_argument("--boot-sha256", required=True, help="approved SHA-256 of native WinPE sources/boot.wim")
    args = parser.parse_args()
    try:
        if args.template is not None:
            build_template(args.event, args.template, args.manifest_sha256, args.boot_sha256)
        else:
            build(args.event, args.manifest_sha256, args.boot_sha256)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        parser.error(str(exc))
