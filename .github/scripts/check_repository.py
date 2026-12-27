"""Check the Git source inventory, including files added with git add --force."""
from pathlib import Path, PurePosixPath
import posixpath
import re
import subprocess
from urllib.parse import unquote


ROOT = Path(__file__).resolve().parents[2]
LINK = re.compile(r"\[[^\]\n]*\]\(([^)\n]+)\)")
# The wizard and its tests compare the OpenSSH marker as a PowerShell string.
KEY = re.compile(rb"(?m)^[ \t]*-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----")

def git_files(*args: str) -> set[str]:
    result = subprocess.check_output(["git", "ls-files", "-z", *args], cwd=ROOT)
    return set(result.decode("utf-8").split("\0")) - {""}


def check_links(name: str, text: str, destinations: set[str]):
    # Preserve line numbers while excluding fenced examples, such as PowerShell casts.
    text = re.sub(r"(?ms)^ *(`{3,}|~{3,})[^\n]*\n.*?^ *\1[ \t]*$",
                  lambda m: "\n" * m[0].count("\n"), text)
    for match in LINK.finditer(text):
        href = match[1]
        if href.startswith(("https://", "http://", "mailto:", "#")):
            continue
        relative = unquote(href.split("#", 1)[0])
        target = posixpath.normpath(posixpath.join(posixpath.dirname(name), relative))
        if target not in destinations:
            line = text.count("\n", 0, match.start()) + 1
            yield f"{name}:{line} Check the link target and its case: {href}"


def main() -> int:
    candidates = git_files("--cached", "--others", "--exclude-standard") - git_files("--deleted")
    # Apply the repository's rules even to tracked files. Ignore personal Git excludes here.
    blocked = git_files("--cached", "--ignored", "--exclude-per-directory=.gitignore") & candidates
    dirs = {str(parent) for name in candidates for parent in PurePosixPath(name).parents}
    destinations = candidates | dirs
    errors = []
    if len({s.casefold() for s in destinations}) != len(destinations):
        errors.append("Paths collide on a case-insensitive Windows checkout.")
    for name in sorted(candidates):
        path = ROOT / name
        if name in blocked:
            errors.append(f"{name} violates the source-only .gitignore rules.")
        elif path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(ROOT):
            errors.append(f"{name} is not a regular source file.")
        elif path.stat().st_size > 5 * 1024 * 1024:
            errors.append(f"{name} exceeds the 5 MiB source file limit.")
        else:
            data = path.read_bytes()
            if KEY.search(data):
                errors.append(f"{name} contains a private key header.")
            if name.lower().endswith(".md"):
                errors.extend(check_links(name, data.decode("utf-8-sig"), destinations))
    if errors:
        print("\n".join(errors))
        return 1
    print(f"PASS {len(candidates)} files checked against Git rules and local Markdown paths.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
