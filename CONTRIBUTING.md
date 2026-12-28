# Working on StationDesk

## Test a checkout

Use a normal x64 Windows account with Git, Windows PowerShell 5.1, the .NET Framework 4.8 compiler, Windows OpenSSH Client, Python 3.11 or newer and Node.js with `structuredClone`. Run from the repository root. Python tests use the standard library.

```powershell
python -B .github\scripts\check_repository.py
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -File .\tools\ci\Test-Checkout.ps1
```

If Python is installed outside PATH, add `-Python "C:\path\to\python.exe"` to the second command.

[Check StationDesk source](.github/workflows/check.yml) runs the same Windows entry point on pull requests, pushes to main and manual runs. It builds unsigned Server and Client packages with the repository CS2 preset in a unique temporary directory, tests both roles, runs simulated deployment and Field checks, then removes the temporary package. It does not publish artifacts or connect to a station.

The [test runner](tools/Test-StationDesk.ps1) requires a complete run of the app, media, enrollment and worksheet checks. Missing prerequisites and skipped tests fail the run. The source inventory and PowerShell parser include new files visible to Git and skip local deletions. Repeat the checks on a clean checkout before release.

## Check StationNet and regenerate manuals

The Windows checkout test includes synthetic media, kit creation, simulated USB export, transport and the embedded Server controls. The [extended transport suite](deployment/Network/README.md#offline-testing) exercises more loss cases and a 15-seat simulated batch. Keep live media and private kits outside the source tree.

Install the [pinned manual dependencies](tools/manuals/requirements.txt) in a separate Python environment. Run `python -B tools/manuals/build.py` to regenerate all public guides and their checksums, or `python -B tools/manuals/network.py` for the StationNet guide alone. Inspect the PDF and its metadata before publication.

## Review a change

1. Keep the six packaged Studio guides, app resources and pinned templates together. Preserve Windows script bytes. Review changes to generated manifests separately.
2. Keep the IDs in [the delivery map](docs/StationDesk-v4.1-Delivery.md), [test definitions](docs/StationDesk-v4-Tests.json) and [feature inventory](docs/StationDesk-v4-Acceptance.md) consistent.
3. Review `git status --short --untracked-files=all`, `git diff --cached --stat` and `git diff --cached --check` before committing. Check the actual staged diff, especially for new files. The inventory check only detects some types of sensitive content.
4. Describe which roles changed, which checks ran, whether a new Client image is needed and what still requires physical hardware.

This repository is public. Review every staged file and its metadata for identifying details. Use synthetic profiles and network data in tests. Store Windows media, VM disks, game files, drivers, signed builds, real account lists, SSH keys, enrollment identities, captures and logs outside Git. The local `Current/` directory at the repository root can hold the only backup of an image. Avoid blanket cleanup commands that remove ignored files.

## Release boundary

Use a verified previous release and the approved private inputs for upgrade, rollback and signing checks. Keep release evidence separate from CI. A Client payload change requires rebuilding and requalifying the image.
