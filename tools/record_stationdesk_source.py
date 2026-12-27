"""Record release inputs in a working tree that includes untracked files.

Only repository-relative names and SHA-256 values leave the working tree. The
private output option archives selected source files locally for reproducibility.
No station, game or credentials directory is enumerated.
"""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path
import subprocess
import zipfile

if __package__:
    from . import build_event18 as kit
    from . import build_stationdesk_review as review
else:
    import build_event18 as kit
    import build_stationdesk_review as review

ROOT = kit.ROOT
PATHS = [
    "README.md", "LICENSE", ".gitignore", ".gitattributes",
    "docs/README.md", "docs/operations.md", "docs/StationDesk-v4-Acceptance.md",
    "docs/StationDesk-v4.1-Delivery.md", "docs/StationDesk-v4-Tests.json", "docs/StationDesk-v4.1-Signing.md",
    "management/Laptop/Kit/Setup-Event.ps1", "management/Station/12-Management.ps1",
    "management/Presets/CS2/Graphics/quality-only.txt", "management/Presets/CS2/Player/event.cfg",
    "management/Presets/CS2/Player/autoexec.cfg",
    "management/Station/Set-StationSshStartup.ps1", "deployment/10-Accounts/10-Accounts.ps1",
    "deployment/13-PreCapture/Reference.sha256", "deployment/18-Rebuild/SeatGames/Games.cmd",
    "deployment/18-Rebuild/SeatGames/Games.ps1",
]
DIRS = {
    "management/Studio": {".cs", ".ps1", ".xaml", ".md", ".ico", ".png", ".jpg", ".py"},
    "management/Field": {".ps1", ".cmd", ".xaml", ".md"},
    "deployment/18-Rebuild": {".ps1", ".cmd", ".md"},
    "deployment/16-DeploymentMedia": {".ps1", ".cmd"},
    "tools": {".py", ".ps1", ".template"},
}


def source_records(apps: Path, release: str = review.RC12_FIX15_RECEIPT) -> tuple[dict[str, bytes], int]:
    review.applications(apps, release)
    paths = {ROOT / path for path in PATHS}
    for folder, extensions in DIRS.items():
        paths.update(p for p in (ROOT / folder).iterdir() if p.suffix.lower() in extensions)
    selected = {}
    for p in sorted(paths, key=lambda x: x.as_posix().casefold()):
        if kit.check_path(p).st_size > 5 * 1024 * 1024:
            raise ValueError(f"Oversized input {p.name}")
        name = p.relative_to(ROOT).as_posix()
        if not name.isascii() or any(c in name for c in "\r\n\t"):
            raise ValueError("Unexpected source path")
        selected[name] = p.read_bytes()
    checked = 0
    for role in ("Server", "Client"):
        path = apps / role
        lines = (path / "SHA256SUMS.txt").read_text(encoding="utf-8-sig").splitlines()
        for line in lines:
            pin, rel = line.split("  ", 1)
            rel = rel.replace("\\", "/")
            if rel.startswith(("Studio/PresentMon/", "Studio/Defaults/", "Studio/FactoryBackup/",
                               "Studio/Preset/", "Studio/Vendors/")) or rel.endswith((".exe", ".sha256")):
                continue
            origin = ("deployment/18-Rebuild/" if rel.startswith("SeatGames/") else "management/") + rel
            if rel == "Studio/LICENSE.txt":
                origin = "LICENSE"
            if (origin not in selected or review.digest(selected[origin]) != pin or
                    kit.file_digest((path / rel).absolute()) != pin):
                raise ValueError(f"Different or absent source for {role}/{rel}")
            checked += 1
    kit.read_templates()
    if kit.file_digest(kit.FIELD_PE) != kit.FIELD_PE_PIN:
        raise ValueError("Different WinPE control template")
    return selected, checked


def manifest(entries: dict[str, bytes]) -> bytes:
    return "".join(f"{hashlib.sha256(v).hexdigest().upper()}  {k}\r\n"
                   for k, v in entries.items()).encode("ascii")


def record(apps: Path, target: Path, archive: Path | None = None, *, release: str = review.RC12_FIX15_RECEIPT) -> None:
    if target.exists() or (archive and archive.exists()):
        raise FileExistsError("Use a new receipt and separate private archive")
    selected, checked = source_records(apps, release)
    data = manifest(selected)
    before = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    if archive:
        if archive.resolve().parent == target.resolve().parent or archive.suffix.lower() != ".zip":
            raise ValueError("Choose a separate private folder for the source ZIP")
        with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as z:
            for name, content in selected.items():
                z.writestr(name, content)
        with zipfile.ZipFile(archive) as z:
            if z.namelist() != list(selected) or any(z.read(k) != v for k, v in selected.items()):
                raise ValueError("Private snapshot readback failed")
    if manifest(source_records(apps, release)[0]) != data:
        raise ValueError("Source changed during verification")
    with target.open("xb") as file:
        file.write(data)
    if target.read_bytes() != data:
        raise ValueError("Source receipt readback failed")
    print(f"Git base {before} plus working-tree files")
    print(f"Checked {checked} direct package inputs. Recorded {len(selected)} selected sources.")
    print("Source SHA-256", review.digest(data))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apps", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--private-archive", type=Path)
    parser.add_argument("--release-sha256", type=str.upper, default=review.RC12_FIX15_RECEIPT)
    opt = parser.parse_args()
    record(opt.apps, opt.output, opt.private_archive, release=opt.release_sha256)
