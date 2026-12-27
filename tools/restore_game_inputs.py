"""Verify the Fix 15 game inventories, optionally restoring two private build inputs.

Supply an already mounted, read-only offline image and a new folder under a
private parent. This tool neither manages mounts nor removes partial output.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat

if __package__:
    from . import build_event18 as kit
else:
    import build_event18 as kit

ROOTS = kit.event18_receipt.ROOTS
CATALOG = "GameInputs.json"


def pinned(path: Path, expected: str) -> bytes:
    if kit.check_path(path).st_size > 1 << 20:
        raise ValueError(f"Oversized input: {path.name}")
    data = path.read_bytes()
    if kit.digest(data) != expected:
        raise ValueError(f"SHA-256 mismatch: {path.name}")
    return data


def plan(current: Path, catalog_pin: str, game_pin: str):
    inventory = current / "Inputs/Games"
    catalog = json.loads(pinned(inventory / CATALOG, catalog_pin).decode("utf-8-sig"))
    installed = pinned(current / "Event/GameFiles.sha256", game_pin)
    # This rejects absolute paths, traversal, reserved names and duplicate targets.
    _, defaults = kit.event18_receipt.file_summary(installed)
    remaining = {}
    for line in installed.decode().splitlines():
        digest, size, path = line.split("  ", 2)
        remaining[path] = (digest, int(size))
    for name, digest in defaults.items():
        data = pinned(current / "Apps/Client/Studio/Defaults" / name, digest)
        if remaining.pop(ROOTS["CS2"] + "\\game\\csgo\\cfg\\" + name) != (digest, len(data)):
            raise ValueError("Incorrect CS2 defaults")

    manifests, copies = {}, []
    for group, kind in (("Main", "GameContent"), ("Additional", "GameAssets")):
        folder = catalog[group + "Folder"]
        if not re.fullmatch(kind + r"-\d{8}-\d{6}-[a-f0-9]{8}", folder):
            raise ValueError("Invalid collection name")
        for record in catalog["Games"]:
            game = record["Game"]
            root = ROOTS[game] + "\\"
            package = Path(folder) / game
            raw = pinned(inventory / f"{group}-{game}.sha256", record[group + "SHA256"])
            header, *rows = raw.decode("utf-8-sig").splitlines()
            if header != f"StationDesk {kind} 1 {game}" or not rows:
                raise ValueError(f"Wrong inventory for {package}")
            manifests[package / "SHA256SUMS.txt"] = raw
            for line in rows:
                digest, length, relative = line.split("  ", 2)
                source = root + relative
                if remaining.pop(source, None) != (digest, int(length)):
                    raise ValueError(f"Missing, duplicate or changed record in {package}")
                copies.append((Path(*PureWindowsPath(source).parts),
                               package / "Files" / Path(*PureWindowsPath(relative).parts),
                               int(length), digest))
    if (remaining or len(manifests) != 6 or len(copies) != catalog["TotalFiles"]
            or sum(size for _, _, size, _ in copies) != catalog["TotalBytes"]):
        raise ValueError("Incomplete inventory")
    return manifests, copies


def check_source(path: Path, size: int):
    kit.check_path(path.parent, directory=True)
    info = path.lstat()
    # DISM can represent a regular leaf with IO_REPARSE_TAG_WIM (GameContent.ps1).
    reparse = getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    if (not stat.S_ISREG(info.st_mode) or info.st_size != size
            or (reparse and getattr(info, "st_reparse_tag", 0) != 0x80000008)):
        raise ValueError(f"Unexpected mounted file: {path.name}")


def restore(current: Path, mount: Path, output: Path, manifests: dict, copies: list, *, client_pin: str):
    if any(not p.is_absolute() or p.parent == p for p in (mount, output)):
        raise ValueError("Specify absolute directories below the drive root")
    if any(output.is_relative_to(p) or p.is_relative_to(output) for p in (mount, current)):
        raise ValueError("Keep the new output separate from the inputs")
    kit.check_path(output.parent, directory=True)
    if (output.exists() or output.is_symlink() or output.name.endswith((" ", "."))
            or re.search(r'[\x00-\x1f:"/|?*<>]', output.name)
            or re.fullmatch(r"(?i)(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?", output.name)):
        raise ValueError("Expected a new output directory")
    marker = mount / "Program Files/StationDesk/ImageVersion.txt"
    if not re.fullmatch(r"[A-F0-9]{64}", client_pin):
        raise ValueError("Expected the independent Client manifest digest")
    expected = ("Stage18-StationDesk-4.1-" + client_pin[:16]).encode("ascii")
    check_source(marker, len(expected))
    if marker.read_bytes() != expected:
        raise ValueError("Unexpected offline image identity")
    for src, dst, size, _ in copies:
        check_source(mount / src, size)
        if len(str(output / dst)) > 259 or len(str((output / dst).parent)) > 247:
            raise ValueError("Use a shorter path for Windows PowerShell")
    if shutil.disk_usage(output.parent).free < sum(x[2] for x in copies):
        raise ValueError("Insufficient free space")

    output.mkdir()
    created = {output}
    for src, dst, size, digest in copies:
        source, target = mount / src, output / dst
        parent = output
        for part in dst.parent.parts:
            parent /= part
            if parent not in created:
                kit.check_path(parent.parent, directory=True)
                parent.mkdir()
                created.add(parent)
        kit.check_path(target.parent, directory=True)
        check_source(source, size)
        sha = hashlib.sha256()
        with source.open("rb") as reader, target.open("xb") as writer:
            while block := reader.read(kit.BUFFER):
                sha.update(block)
                writer.write(block)
        if (sha.hexdigest().upper() != digest or kit.check_path(target).st_size != size
                or kit.file_digest(target) != digest):
            raise ValueError(f"Copy mismatch: {src.name}. Output incomplete")
    # Keep both collections unusable by Stage 18 until every payload passed.
    for rel, data in manifests.items():
        path = output / rel
        kit.check_path(path.parent, directory=True)
        with path.open("xb") as stream:
            stream.write(data)
        pinned(path, kit.digest(data))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--current", type=Path, default=kit.ROOT / "Current",
                        help="Private build inputs (default: Current at the repository root)")
    parser.add_argument("--mount", type=Path, help="Existing read-only offline Fix 15 WIM mount")
    parser.add_argument("--output", type=Path, help="New directory under an existing private parent")
    parser.add_argument("--catalog-sha256", type=str.upper, required=True, help="Approved GameInputs.json digest")
    parser.add_argument("--games-sha256", type=str.upper, required=True, help="Approved GameFiles.sha256 digest")
    parser.add_argument("--client-sha256", type=str.upper, help="Approved Client manifest digest for a mounted image")
    args = parser.parse_args()
    if args.mount and not args.client_sha256:
        parser.error("Provide --client-sha256 for a mounted image")
    if bool(args.mount) != bool(args.output):
        parser.error("Provide --mount and --output together")
    try:
        current = args.current.absolute()
        manifests, copies = plan(current, args.catalog_sha256, args.games_sha256)
        print(f"Verified {len(manifests)} inventories covering {len(copies)} files and both CS2 defaults.")
        if args.mount:
            restore(current, args.mount, args.output, manifests, copies, client_pin=args.client_sha256)
            print(f"Restored and verified both collections under {args.output}.")
    except (OSError, ValueError, KeyError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
