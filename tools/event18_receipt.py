"""Verify the independently pinned, offline DISM receipt and its game file list.

The signing/build operator supplies the SHA-256 over a second trusted channel.
WinPE still compares index and expanded size with DISM before deployment.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import PureWindowsPath
import re

HEX = re.compile(r"[A-F0-9]{64}")
ROOTS = {
    "CS2": r"Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive",
    "VALORANT": r"Riot Games\VALORANT\live",
    "Fortnite": r"Users\User\Epic Games\Fortnite",
}
MAIN = {
    "CS2": r"game\bin\win64\cs2.exe",
    "VALORANT": r"ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe",
    "Fortnite": r"FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe",
}
FIELD = "3A693C36AF84448C59FAFD64A65393A0E67A27D209BC32C3337177245F1E7F41"


def _digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().upper()


def _unique(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f"Duplicate receipt key {key}")
        result[key] = value
    return result


def _positive(value):
    return type(value) is int and 0 < value < (1 << 63)


def _pin(value):
    return isinstance(value, str) and HEX.fullmatch(value)


def file_summary(data: bytes) -> tuple[dict, dict]:
    """Accept an exact Windows path under the three known roots, once only."""
    if not 0 < len(data) <= (64 << 20) or not data.endswith(b"\r\n"):
        raise ValueError("Missing or excessive GameFiles.sha256")
    rows = data.decode("utf-8").split("\r\n")[:-1]
    if not 5 <= len(rows) <= 100000:
        raise ValueError("Unexpected game file count")
    entries = {}
    totals = {name: [0, 0] for name in ROOTS}
    names = set()
    for line in rows:
        record = re.fullmatch(r'([A-F0-9]{64})  (0|[1-9][0-9]{0,17})  ([^\x00-\x1f:"/|?*<>]{1,256})', line)
        if not record:
            raise ValueError("Invalid game verification record")
        sha, size, path = record.groups()
        normalized = PureWindowsPath(path)
        key = path.casefold()
        if (key in names or str(normalized) != path or
                any(item in (".", "..") or item.endswith((" ", ".")) or
                    re.fullmatch(r"(?i)(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?", item)
                    for item in normalized.parts)):
            raise ValueError("Duplicate or unsafe installed path")
        names.add(key)
        game = next((name for name, root in ROOTS.items() if path.startswith(root + "\\")), None)
        if not game:
            raise ValueError("Unknown game directory")
        totals[game][0] += 1
        totals[game][1] += int(size)
        entries[path] = (sha, int(size))
    for game, exe in MAIN.items():
        if not entries.get(ROOTS[game] + "\\" + exe, ("", 0))[1]:
            raise ValueError(f"Missing game executable for {game}")
    preset = {}
    for name in ("event.cfg", "autoexec.cfg"):
        path = ROOTS["CS2"] + "\\game\\csgo\\cfg\\" + name
        if not entries.get(path, ("", 0))[1]:
            raise ValueError("Missing CS2 config")
        preset[name] = entries[path][0]
    return totals, preset


def validate(data: bytes, pin: str, game_data: bytes, wim_hash: str, length: int, client: str) -> dict:
    if not _pin(pin) or len(data) > 1024 * 1024 or _digest(data) != pin:
        raise ValueError("Independent offline verification receipt SHA-256 mismatch")
    result = json.loads(data.decode("utf-8-sig"), object_pairs_hook=_unique)
    if not isinstance(result, dict) or not _pin(client) or not _pin(wim_hash):
        raise ValueError("Provide the approved client and image hashes and a single DISM receipt")
    exact = {
        "Schema": "StationDesk.Offline18.1", "Status": "Verified offline",
        "BaseOnly": False, "IncludesGameAssets": True, "PrivacyChecked": True,
        "UserSteamStartup": True, "Edition": "Professional", "Language": "pl-PL", "Index": 1,
        "StudioManifest": client, "ImageVersion": "Stage18-StationDesk-4.1-" + client[:16],
        "SHA256": wim_hash, "Bytes": length, "GameFilesSHA256": _digest(game_data),
        "FieldManifest": FIELD,
    }
    for key, expected in exact.items():
        if type(result.get(key)) is not type(expected) or result[key] != expected:
            raise ValueError(f"Invalid offline verification field {key}")
    if not all(_positive(result.get(k)) for k in (
        "ExpandedBytes", "MinimumDiskGiB", "StationFiles", "StudioFiles", "GameFiles", "GameBytes",
    )):
        raise ValueError("Invalid offline verification counts")
    if result["StationFiles"] != result["StudioFiles"] + 21:
        raise ValueError("Inconsistent station file count")
    if not re.fullmatch(r"10\.0\.\d{5}\.\d{1,8}", str(result.get("WindowsVersion", ""))):
        raise ValueError("Unexpected DISM Windows version")
    totals, preset = file_summary(game_data)
    if result.get("PresetHashes") != preset:
        raise ValueError("CS2 preset verification failed")
    games = result.get("Games")
    if not isinstance(games, list) or len(games) != 3:
        raise ValueError("Expected three verified game records")
    pins, seen = set(), set()
    for record in games:
        if not isinstance(record, dict) or not isinstance(record.get("Game"), str):
            raise ValueError("Invalid game record")
        name = record["Game"]
        if (name not in ROOTS or name in seen or not _positive(record.get("Files")) or
                not _positive(record.get("Bytes")) or [record["Files"], record["Bytes"]] != totals[name]):
            raise ValueError("Changed game file count or size")
        seen.add(name)
        for key in ("ManifestHash", "AssetHash"):
            if not _pin(record.get(key)):
                raise ValueError("Invalid source game manifest hash")
            pins.add(record[key])
    if (len(pins) != 6 or result["GameFiles"] != sum(v[0] for v in totals.values())
            or result["GameBytes"] != sum(v[1] for v in totals.values())
            or result["GameBytes"] >= result["ExpandedBytes"]):
        raise ValueError("Inconsistent game manifest or volume totals")
    return result
