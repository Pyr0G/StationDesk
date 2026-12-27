"""Export an offline STAGE15 NTFS capture from a powered-off standalone GPT VDI.

Run python export_capture.py DISK.vdi DESTINATION with dissect.ntfs installed.
Publishes each verified file without replacement, with Windows14.wim last.
The SHA-256 checks verify the copy. Validate the WIM with DISM separately.
"""
import argparse
from contextlib import ExitStack
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
from uuid import UUID

_parent = Path(__file__).resolve().parent.parent
for folder in (_parent / "14-Generalization", _parent / "stage14-tools"):
    if (folder / "vdi_reader.py").is_file():
        sys.path.insert(0, str(folder))
        break
if (_parent / "stage14" / "deps").is_dir():
    sys.path.append(str(_parent / "stage14" / "deps"))

from dissect.ntfs import NTFS
from vdi_reader import PartitionStream, Vdi, gpt_partitions

BASIC_DATA = UUID("ebd0a0a2-b9e5-4433-87c0-68b6b72699c7")
WIM = "Windows14.wim"
MANIFEST = "SHA256.txt"
CHUNK = 8 << 20


def _expected_hash(path):
    raw = path.read_bytes()
    # Accept a single hash from certutil, sha256sum or PowerShell (UTF-16 BOM).
    encoding = "utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "latin-1"
    text = raw.decode(encoding)
    matches = re.findall(r"(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[ \t]*){31}[0-9a-f]{2}(?![0-9a-f])", text)
    if len(matches) != 1:
        raise ValueError(f"{MANIFEST} must contain exactly one SHA-256 digest")
    return bytes.fromhex(matches[0]).hex()


def _copy(record, temp, name):
    digest = hashlib.sha256()
    expected_size = record.size()
    with record.open() as source:
        while chunk := source.read(CHUNK):
            if not temp.tell() and name == WIM and not chunk.startswith(b"MSWIM\0\0\0"):
                raise ValueError(f"Bad WIM signature in {name}")
            temp.write(chunk)
            digest.update(chunk)
    if temp.tell() != expected_size or (name == WIM and expected_size < 208):
        raise ValueError(f"Unexpected size for {name}")
    temp.flush()
    os.fsync(temp.fileno())
    temp.seek(0)
    verify = hashlib.sha256()
    while chunk := temp.read(CHUNK):
        verify.update(chunk)
    if verify.digest() != digest.digest():
        raise IOError(f"Read-back verification failed for {name}")
    return {"bytes": expected_size, "sha256": digest.hexdigest()}


def _export_ntfs(fs, destination):
    if fs.volume_name != "STAGE15":
        raise ValueError("Expected the STAGE15 volume")
    capture = fs.mft.get("Capture")
    if capture.is_reparse_point() or not capture.is_dir():
        raise ValueError("Expected a regular Capture directory")
    files = {}
    for name in (MANIFEST, "Capture.log", WIM):
        try:
            record = capture.get(name)
        except FileNotFoundError:
            if name == WIM:
                raise
            continue
        if record.is_reparse_point() or not record.is_file():
            raise ValueError(f"Expected a regular file for {name}")
        if name == MANIFEST and record.size() > 65536:
            raise ValueError(f"Oversized {name}")
        if os.path.lexists(destination / name):
            raise FileExistsError(destination / name)
        files[name] = record

    destination.mkdir(parents=True, exist_ok=True)
    results, staged = {}, {}
    with ExitStack() as cleanup:
        for name, record in files.items():
            with tempfile.NamedTemporaryFile(dir=destination, prefix=name + ".",
                                             suffix=".partial", delete=False) as temp:
                staged[name] = path = Path(temp.name)
                cleanup.callback(path.unlink, missing_ok=True)
                results[name] = _copy(record, temp, name)
        if MANIFEST in staged and _expected_hash(staged[MANIFEST]) != results[WIM]["sha256"]:
            raise ValueError(f"{WIM} SHA-256 mismatch against {MANIFEST}")
        for name, path in staged.items():
            target = destination / name
            if os.name == "nt":
                path.rename(target)  # On Windows, rename fails if the target exists.
            else:
                os.link(path, target)  # POSIX rename would replace an existing file.
    return results


def export_capture(image, destination):
    """Return a map of exported filenames to byte counts and SHA-256 digests."""
    with Vdi(image) as disk:
        data = [part for part in gpt_partitions(disk) if part.type_guid == BASIC_DATA]
        if len(data) != 1:
            raise ValueError("Expected exactly one GPT basic data partition")
        with PartitionStream(disk, data[0]) as volume:
            return _export_ntfs(NTFS(volume), Path(destination))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    print(json.dumps(export_capture(args.image, args.destination), indent=2))
