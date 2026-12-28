"""Generate the WinPE network installer from a verified public Stage 18 release.

The templates change the source, selection and staging policy. Import the original
partition plan, application and post-install checks from the authenticated scripts
so the USB deployment remains an independent, byte-for-byte unchanged workflow.
"""
from dataclasses import dataclass
import hashlib
from pathlib import Path
from textwrap import indent


TEMPLATES = Path(__file__).resolve().parent
HELPERS = ("10-Accounts.ps1", "Test-StationBoot.ps1", "Reference.sha256", "GameFiles.sha256")


@dataclass(frozen=True)
class Media:
    files: dict[str, bytes]
    size: int
    sha: str
    expanded: int
    minimum: int
    network_minimum: int


def _sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().upper()


def _section(text: str, start: str, stop: str | None = None) -> str:
    begin = text.index(start)
    end = text.index(stop, begin + len(start)) if stop else len(text)
    return text[begin:end].rstrip()


def _once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        raise ValueError(f"Expected exactly one occurrence of {old!r}")
    return text.replace(old, new)


def _render(name: str, sections: dict[str, str]) -> bytes:
    text = (TEMPLATES / name).read_text(encoding="ascii")
    if name == "ApplyNetwork.ps1":
        text = _once(text, "throw 'Template only. Build the network kit first.'\n", "")
    for label, body in sections.items():
        marker = "# Stage18 " + label
        prefix = text[text.rindex("\n", 0, text.index(marker)) + 1:text.index(marker)]
        if prefix.strip() or not body:
            raise ValueError(f"Invalid template boundary for {label}")
        text = _once(text, prefix + marker + "\n", indent(body, prefix) + "\n")
    if "# Stage18 " in text or "$source" in text.lower() or "Ventoy" in text:
        raise ValueError(f"Incomplete network conversion of {name}")
    return text.encode("ascii")


def make_apply(output: Path, media: Media, boot_sha256: str) -> None:
    """Render the target checks and apply script using trusted in-memory templates."""
    minimum, network_minimum = media.minimum, media.network_minimum
    policy = media.files["Target.ps1"].decode("ascii")
    deploy = media.files["Deploy-Station.ps1"].decode("ascii")

    block = _section(policy, "function Get-StationTargetBlock", "function Get-StationTarget {")
    block = _once(block, f"{minimum}GB", f"{network_minimum}GB")
    block = _once(block, f"{minimum} GiB", f"{network_minimum} GiB")
    target = _render("ApplyTarget.ps1", {
        "eligibility": block,
        "identity": _section(policy, "function Assert-StationIdentity"),
    })

    runtime = {name: _sha(media.files[name]) for name in HELPERS}
    runtime["Target.ps1"] = _sha(target)
    client = _section(deploy, "function Test-AppliedStudio", "if($Mode -eq 'Accounts')")
    volumes = _section(deploy, "function Assert-SelectedVolumes", "$null=New-Item -ItemType Directory")
    volumes = _once(volumes, "$source.Number $number $Selection.Stamp", "$stamp")
    volumes = _once(volumes, "    Assert-StationIdentity $source (Get-MediaDisk)\n", "")
    info = _section(deploy, "& dism.exe /English /Get-ImageInfo", "$target | Format-List")
    script = _render("ApplyNetwork.ps1", {
        "media": (f"# StationNet-Media-v1 {media.size} {media.sha} {boot_sha256}\n"
                  f"$imageBytes={media.size}L\n$expandedBytes={media.expanded}L"),
        "initialization": _section(deploy, "$ErrorActionPreference=", "function Get-MediaDisk"),
        "pins": "\n".join(f"'{name}'='{digest}'" for name, digest in runtime.items()),
        "letters": _section(deploy, "$letters=@", "if($Mode -eq 'Inspect')"),
        "diskpart and WinPE": _section(deploy, "function Invoke-StationDiskPart", "Require ($PSScriptRoot"),
        "firmware": _section(deploy, "& wpeutil.exe UpdateBootInfo", "$source=Get-MediaDisk"),
        "installed client and game checks": _once(client, " Keep the SSD attached.", ""),
        "local consent": _section(deploy, "$target | Format-List", "Update-HostStorageCache"),
        "partition layout": _section(deploy, "Invoke-StationDiskPart @(\n", "Require ((Get-Volume -DriveLetter W).SizeRemaining"),
        "volume checks": volumes,
        "image info": _once(info, f"{minimum}GB", f"{network_minimum}GB"),
        "apply": _section(deploy, "$null=New-Item -ItemType Directory -Path 'W:", "Assert-StationIdentity $source"),
        "post-apply checks and boot": _section(deploy, "if(!(Get-ChildItem -LiteralPath 'W:", "@{Inventory="),
    })
    for name, data in (("Target.ps1", target), ("Deploy-Network.ps1", script)):
        with (output / name).open("xb") as destination:
            destination.write(data)
