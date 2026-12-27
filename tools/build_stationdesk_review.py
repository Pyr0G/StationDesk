"""Bind the 120-case offline rehearsal record to one pinned release and image."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

if __package__:
    from .event18_receipt import validate
else:
    from event18_receipt import validate

HERE = Path(__file__).resolve().parent
DOCS = HERE.parent / "docs"
DELIVERY = DOCS / "StationDesk-v4.1-Delivery.md"
TEMPLATE = HERE / "StationDesk-Rehearsal.html.template"
STAGES = {"Control", "Pilot", "Local step", "Build", "Blocked", "Decision"}
RC12_FIX15_RECEIPT = "E50945E82421A144C152A4EA16093A3E140F3F13C01374C840CE7A317164F19F"


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().upper()


def rows(file: Path) -> dict[str, list[str]]:
    result = {}
    for line in file.read_text(encoding="utf-8-sig").splitlines():
        if not re.match(r"^\| [A-Z][0-9]{2} \|", line):
            continue
        key, *parts = [v.strip() for v in line.strip("|").split("|")]
        if key in result:
            raise ValueError(f"Duplicate row {key}")
        result[key] = parts
    return result


def requirements(delivery: Path = DELIVERY) -> list[dict]:
    tests = json.loads((DOCS / "StationDesk-v4-Tests.json").read_text(encoding="utf-8-sig"))
    matrix = rows(delivery)
    reference = rows(DOCS / "StationDesk-v4-Acceptance.md")
    extension = {f"R{n:02}" for n in range(1, 10)}
    ids = {row["id"] for row in tests}
    if (len(reference) != 111 or len(tests) != 120 or len(ids) != 120 or
            set(matrix) != ids or ids != set(reference) | extension):
        raise ValueError("Expected 111 original requirements and nine release checks")
    for test in tests:
        key = test["id"]
        name, stage, description = matrix[key]
        if (name != test["name"] or not test["test"] or not description or stage not in STAGES or
                test["stage"] != stage):
            raise ValueError(f"Incomplete or inconsistent delivery row {key}")
        test.update(stage=stage, delivery=description)
    return tests


def serialize(data: object) -> str:
    return json.dumps(data, ensure_ascii=True, separators=(",", ":")).replace("<", r"\u003C")


def validate_publisher(apps: Path, expected: str, thumbprint: str) -> None:
    """Repeat the Windows checks against both extracted folders and original archives."""
    if not re.fullmatch(r"[A-F0-9]{40}", thumbprint) or not re.fullmatch(r"[A-F0-9]{64}", expected):
        raise ValueError("Provide the approved signing certificate thumbprint and release digest")
    tool = HERE / "Test-StudioRelease.ps1"
    host = Path(r"C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe")
    if not host.is_file() or not tool.is_file():
        raise ValueError("Signed release verification requires Windows PowerShell and Test-StudioRelease")
    # Do not let a PowerShell 7 parent shadow Desktop's built-in Get-FileHash/Authenticode commands.
    env = {k: v for k, v in os.environ.items() if k.lower() != "psmodulepath"}
    env["PSModulePath"] = str(host.parent / "Modules")
    subprocess.run([str(host), "-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "RemoteSigned",
                    "-File", str(tool), "-Release", str(apps.absolute()), "-ReceiptSHA256", expected,
                    "-RequiredPublisher", thumbprint], cwd=HERE.parent, env=env, capture_output=True,
                   check=True, timeout=600)


def check_release(expected: str, signed_thumbprint: str) -> None:
    if signed_thumbprint:
        if (expected == RC12_FIX15_RECEIPT or not re.fullmatch(r"[A-F0-9]{64}", expected)
                or not re.fullmatch(r"[A-F0-9]{40}", signed_thumbprint)):
            raise ValueError("Supply a separately approved signed build and exact publisher thumbprint")
    elif expected != RC12_FIX15_RECEIPT:
        raise ValueError("The unsigned release must match StationDesk 4.1 RC12 Fix 15")


def applications(apps: Path, expected: str = RC12_FIX15_RECEIPT, *, signed_thumbprint: str = "") -> dict[str, str]:
    check_release(expected, signed_thumbprint)
    data = (apps / "Release.json").read_bytes()
    if digest(data) != expected:
        raise ValueError("Release.json SHA-256 mismatch")
    result = {}
    for app in json.loads(data.decode("utf-8-sig"))["Applications"]:
        role = app["Role"]
        if role not in {"Client", "Server"} or role.lower() in result or app["Version"] != "4.1.0":
            raise ValueError("Unexpected application")
        if app.get("Signed") is not bool(signed_thumbprint) or app.get("Signer") != signed_thumbprint:
            raise ValueError("Inconsistent publisher or unexpected signing state")
        for path, key in [(apps / (role + ".zip"), "ArchiveSHA256"),
                          (apps / role / "SHA256SUMS.txt", "ManifestSHA256"),
                          (apps / role / "Payload.sha256", "PayloadSHA256")]:
            if digest(path.read_bytes()) != app[key]:
                raise ValueError(f"Mismatch for {role} {key}")
        result[role.lower()] = app["ManifestSHA256"]
    if set(result) != {"client", "server"}:
        raise ValueError("Both roles required")
    if signed_thumbprint:
        validate_publisher(apps, expected, signed_thumbprint)
        if (apps / "Release.json").read_bytes() != data:
            raise ValueError("Release changed during publisher verification")
    return result


def render(pins: dict[str, str], receipt: dict, *, release: str = RC12_FIX15_RECEIPT,
           signed_thumbprint: str = "") -> str:
    check_release(release, signed_thumbprint)
    if (pins["client"] != receipt["StudioManifest"] or
            receipt["ImageVersion"] != "Stage18-StationDesk-4.1-" + pins["client"][:16] or
            not re.fullmatch(r"[0-9A-F]{64}", receipt["SHA256"])):
        raise ValueError("Incorrect application or image identity")
    template = TEMPLATE.read_text(encoding="utf-8-sig")
    for token in ("@@TESTS@@", "@@CANDIDATE@@"):
        if template.count(token) != 1:
            raise ValueError("Invalid review template")
    tests = requirements()
    install = next(item for item in tests if item["id"] == "M01")
    if signed_thumbprint:
        title = "StationDesk 4.1 signed · " + release[:12]
        hold = ("Release on hold. The publisher thumbprint is " + signed_thumbprint +
                ". Test Windows approval, launch and installation of this exact build under M01. "
                "Do not carry over evidence from unsigned builds.")
        install.update(stage="Blocked", delivery="Confirm the approved publisher on both apps. Verify Windows "
                       "approval, installation, shortcuts, upgrade and recovery on the intended machines.")
    else:
        title = "StationDesk 4.1 RC12 Fix 15"
        hold = ("Unsigned rehearsal. Verify this release on the intended machines before rollout. "
                "Check Windows approval, the User picture, Prepare Riot and a restart on a fresh station. "
                "Use separate evidence for this build.")
        install.update(stage="Blocked", delivery="Confirm local approval for this unsigned build. Verify both "
                       "apps, shortcuts, upgrade and recovery on the intended machines.")
    body = template.replace("@@TESTS@@", serialize(tests))
    candidate = dict(name=title, id=receipt["ImageVersion"], wim=receipt["SHA256"], release=release,
                     sheet=digest(body.encode("utf-8")), hold=hold, blocked=True,
                     server=pins["server"], client=pins["client"])
    return body.replace("@@CANDIDATE@@", serialize(candidate))


def build(apps: Path, release_pin: str, receipt: Path, offline_pin: str,
          games: Path, wim_pin: str, target: Path, *, signed_thumbprint: str = "") -> str:
    pins = applications(apps, release_pin, signed_thumbprint=signed_thumbprint)
    raw = receipt.read_bytes()
    if digest(raw) != offline_pin:
        raise ValueError("Wrong saved DISM receipt")
    image = validate(raw, offline_pin, games.read_bytes(), wim_pin,
                     json.loads(raw.decode("utf-8-sig"))["Bytes"], pins["client"])
    html = render(pins, image, release=release_pin, signed_thumbprint=signed_thumbprint).encode("utf-8")
    if target.suffix.lower() != ".html":
        raise ValueError("Choose a new HTML file")
    with target.open("xb") as file:
        file.write(html)
    if target.read_bytes() != html:
        raise OSError("Worksheet readback failed")
    return digest(html)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("apps", "receipt", "games", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--release-sha256", type=str.upper, default=RC12_FIX15_RECEIPT,
                        help="Defaults to RC12 Fix 15. A signed pair needs its independent release digest.")
    for name in ("receipt-sha256", "wim-sha256"):
        parser.add_argument("--" + name, type=str.upper, required=True)
    parser.add_argument("--signed-thumbprint", type=str.upper, default=None,
                        help="Require a new signed pair, approved publisher and fresh Windows checks")
    options = parser.parse_args()
    if options.signed_thumbprint is not None and not options.signed_thumbprint:
        parser.error("Provide the exact approved signing certificate")
    print(build(options.apps, options.release_sha256, options.receipt, options.receipt_sha256,
                options.games, options.wim_sha256, options.output, signed_thumbprint=options.signed_thumbprint or ""))
