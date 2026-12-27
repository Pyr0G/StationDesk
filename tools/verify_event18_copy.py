"""Read back the candidate from disk against a separate offline receipt.

No media script or application in the inspected directory is executed. Regenerate
the small files from the reviewed templates and verify the whole Windows image.
"""
from __future__ import annotations

import argparse
import datetime
import json
from pathlib import Path
import sys

if __package__:
    from . import build_event18 as kit
else:
    import build_event18 as kit


CORE = ("media", "receipt", "wim", "client")
MANUALS = {
    "StationDesk-RC12-ASAP.pdf": (15175, "98B094AB5B265E69C8866AE0EFA515F1252F1FFA46C6D414D6339DC7F7F1CA46"),
    "StationDesk-RC12-Full-Manual.pdf": (106741, "0EE162B12EE89C72E2C9D25B40F92BDBA2AF375A4E0875A53955769A83855AE0"),
}


def _validate_tree(root: Path, names: set[str]) -> dict[str, tuple]:
    kit.check_path(root, directory=True)
    actual = {f.name for f in root.iterdir()}
    if actual != names:
        raise ValueError(f"Incorrect media file set. Missing {len(names-actual)}, extra {len(actual-names)}")
    records = {}
    for name in sorted(names):
        metadata = kit.check_path(root / name)
        records[name] = (metadata.st_dev, metadata.st_ino, metadata.st_mtime_ns, metadata.st_size)
    return records


def verify(root: Path, media_pin: str, receipt: Path, receipt_pin: str, wim_pin: str, client: str,
           *, player_picture: bool = False, with_manuals: bool = False) -> dict:
    if with_manuals and not player_picture:
        raise ValueError("The manuals require a release built with the player picture")
    root = root.absolute()
    receipt = receipt.absolute()
    if receipt.is_relative_to(root):
        raise ValueError("Keep the independent DISM receipt outside the checked media folder")
    kit.check_path(root, directory=True)
    if kit.check_path(receipt).st_size > 1 << 20 or kit.check_path(root / "GameFiles.sha256").st_size > 64 << 20:
        raise ValueError("Oversized game or image receipt")
    raw = receipt.read_bytes()
    game_data = (root / "GameFiles.sha256").read_bytes()
    wim = root / "Windows18.wim"
    size = kit.check_path(wim).st_size
    if wim_pin in (kit.WINDOWS_ONLY_PILOT, kit.ORIGINAL_WIM):
        raise ValueError("An older image cannot qualify as a game release")
    record = kit.event18_receipt.validate(raw, receipt_pin, game_data, wim_pin, size, client)
    expanded = record["ExpandedBytes"]
    if kit.required_gib(expanded) != record["MinimumDiskGiB"]:
        raise ValueError("Minimum disk size mismatch")
    files = kit.read_templates()
    kit.render(files, wim_pin, size, expanded, client, game_data, player_picture=player_picture)
    hashes = {name: kit.digest(data) for name, data in files.items()}
    hashes["Windows18.wim"] = wim_pin
    manifest = "".join(f"{hashes[k]}  {k}\r\n" for k in sorted(hashes)).encode("ascii")
    if kit.digest(manifest) != media_pin:
        raise ValueError("Independent media digest differs from the regenerated release")
    files["SHA256SUMS.txt"] = manifest
    names = set(files) | {"Windows18.wim"}
    if with_manuals:
        names.update(MANUALS)
    before = _validate_tree(root, names)
    if with_manuals:
        for name, (size, pin) in MANUALS.items():
            if before[name][-1] != size or kit.file_digest(root / name) != pin:
                raise ValueError(f"Incorrect manual: {name}")
            files[name] = (root / name).read_bytes()
            if kit.digest(files[name]) != pin:
                raise ValueError(f"Manual changed during verification: {name}")
    for name in sorted(files):
        if before[name][-1] != len(files[name]) or (root / name).read_bytes() != files[name]:
            raise ValueError(f"Media content mismatch for {name}")
    if kit.file_digest(wim) != wim_pin:
        raise ValueError("Windows18.wim content mismatch")
    if before != _validate_tree(root, names):
        raise ValueError("Media changed during readback")
    # Repeat the short comparisons after the long image read on removable media.
    if any((root / k).read_bytes() != data for k, data in files.items()):
        raise ValueError("A kit file changed during image verification")
    return dict(
        Schema="StationDesk.MediaReadback.1", Status="Verified copy",
        UTC=datetime.datetime.now(datetime.timezone.utc).isoformat(),
        Files=len(names), TotalBytes=sum(meta[-1] for meta in before.values()),
        ManifestSHA256=media_pin, OfflineReceiptSHA256=receipt_pin, ImageSHA256=wim_pin,
        ClientSHA256=client, GameListSHA256=record["GameFilesSHA256"],
        GameFiles=record["GameFiles"], MinimumDiskGiB=record["MinimumDiskGiB"],
        Scope="File verification only. Physical boot and deployment require separate acceptance.",
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--receipt", type=Path, required=True)
    parser.add_argument("--player-picture", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--with-manuals", action="store_true",
                        help="Also require both manuals from this source release")
    for name in CORE:
        parser.add_argument("--" + name + "-sha256", type=str.upper, required=True)
    args = parser.parse_args()
    pins = {k: getattr(args, k + "_sha256") for k in CORE}
    try:
        result = verify(args.root, pins["media"], args.receipt, pins["receipt"], pins["wim"],
                        pins["client"], player_picture=True, with_manuals=args.with_manuals)
    except (OSError, ValueError, KeyError) as err:
        sys.exit(f"Verification failed. {err}")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
