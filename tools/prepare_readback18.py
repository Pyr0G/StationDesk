"""Generate a read-only copy of WinPE's applied-file checks for a lab directory.

This helper never deploys, assigns a drive, mounts an image or loads code from a
WIM. Run it beside a checked GameFiles.sha256 and an existing read-only DISM
mount named "mounted". The temporary fixture mode is for Test-StationDesk18.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import tempfile

if __package__:
    from . import build_event18 as kit
else:
    import build_event18 as kit


def generate(client: str, data: bytes, *, fixture=False) -> bytes:
    totals, _ = kit.event18_receipt.file_summary(data)
    checks = kit.applied_games(kit.digest(data), sum(v[0] for v in totals.values()),
                               sum(v[1] for v in totals.values()))
    body = kit.client_check(client, checks, player_picture=True)
    # Keep the deployed-volume safeguards intact. A read-only DISM mount
    # has a different root and may defer providing each file until first read.
    if body.count("'W:") != 2 or body.count('"W:') < 4:
        raise ValueError("Check the verifier root expressions before continuing")
    body = (body.replace(r"$path='W:\'+$Name", r'$path="$readRoot\$Name"')
            .replace("$dir='W:'", "$dir=$readRoot").replace('"W:', '"$readRoot'))
    if "W:" in body:
        raise ValueError("Unexpected deployment drive expression")
    header = r"""#Requires -Version 5.1
param([switch]$Quick)
$ErrorActionPreference='Stop'
$readRoot=Join-Path $PSScriptRoot 'mounted'
if (![IO.Directory]::Exists($readRoot) -or $readRoot -notmatch '^[A-Za-z]:\\' -or
    [IO.Path]::GetFullPath($readRoot) -ine $readRoot){throw 'Use a local lab mount.'}
$part=$readRoot
while ($part){
    if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link above the verification directory.'}
    $part=[IO.Path]::GetDirectoryName($part)
}
"""
    if fixture:
        header += r"""if ((Split-Path -Parent $PSScriptRoot) -ine ([IO.Path]::GetTempPath()).TrimEnd('\') -or
    (Split-Path -Leaf $PSScriptRoot) -cnotmatch '^sdimg-[0-9a-f]{32}\z'){throw 'Only run this test in its private fixture.'}
"""
    else:
        header += r"""$image=Join-Path $PSScriptRoot 'Windows18.wim'
$matchesFound=@(Get-WindowsImage -Mounted | Where-Object {$_.Path.TrimEnd('\') -ieq $readRoot})
if($matchesFound.Count -ne 1 -or $matchesFound[0].ImagePath -ine $image -or
    $matchesFound[0].ImageIndex -ne 1 -or $matchesFound[0].MountStatus -ne 'Ok' -or
    $matchesFound[0].MountMode -ne 'ReadOnly'){throw 'Expected one healthy, read-only Windows18.wim mount.'}
function Read-MountedLeaf18([string]$File) {
    # DISM can present an unread file as IO_REPARSE_TAG_WIM. All ancestors
    # have already passed the normal applied-volume checks at this point.
    $flag=[IO.FileAttributes]::ReparsePoint
    if (!([IO.File]::GetAttributes($File) -band $flag)){return}
    $tag=@(& "$env:SystemRoot\System32\fsutil.exe" reparsepoint query $File 2>&1)
    if ($LASTEXITCODE -ne 0 -or !$tag.Count -or [string]$tag[0] -notmatch '0x80000008\s*$'){
        # A concurrent read can already have materialized the local file.
        if ([IO.File]::GetAttributes($File) -band $flag){throw 'Unexpected link in the read-only mount.'}
        return
    }
    $stream=[IO.File]::OpenRead($File)
    try {$null=$stream.ReadByte()} finally {$stream.Dispose()}
    if ([IO.File]::GetAttributes($File) -band $flag){throw 'Mounted leaf is still a reparse point.'}
}
"""
        # Only the read-only lab script has this hook. The directory check runs
        # on each parent and the original file check runs again after hydration.
        hook = r"            $dir+='\'+$part" + "\n"
        if body.count(hook) != 1:
            raise ValueError("Check the WinPE path walk before generating lab verification")
        body = body.replace(hook, hook + "            if ($dir -ceq $path){Read-MountedLeaf18 $path}\n")
    return (header + body + "Test-AppliedStudio -FullGames:(!$Quick)\n").replace("\n", "\r\n").encode("ascii")


def prepare(games: Path, pin: str, client: str, fixture=False) -> str:
    if games.name != "GameFiles.sha256" or games.is_symlink() or games.resolve() != games.absolute():
        raise ValueError("Expected the plain file list under a local lab directory")
    if fixture and (games.parent.resolve().parent != Path(tempfile.gettempdir()).resolve() or
                    not re.fullmatch("sdimg-[0-9a-f]{32}", games.parent.name)):
        raise ValueError("Refusing to put fixture material outside the temporary test directory")
    data = games.read_bytes()
    if kit.digest(data) != pin:
        raise ValueError("Wrong game record")
    result = generate(client, data, fixture=fixture)
    path = games.with_name("Readback.ps1")
    with path.open("xb") as file:
        file.write(result)
    if path.read_bytes() != result:
        raise OSError("Readback script copy failed")
    return kit.digest(result)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--games", type=Path, required=True)
    parser.add_argument("--games-sha256", type=str.upper, required=True)
    parser.add_argument("--client-sha256", type=str.upper, required=True)
    parser.add_argument("--fixture", action="store_true")
    options = parser.parse_args()
    print(prepare(options.games, options.games_sha256, options.client_sha256, options.fixture))
