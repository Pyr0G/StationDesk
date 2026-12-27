# StationDesk 4.1 RC12 Fix 15

[GitHub pre-release](https://github.com/Pyr0G/StationDesk/releases/tag/v4.1.0-rc12.fix15) · [Installation](../../../management/Studio/Packaging.md) · [Acceptance](../../README.md)

## Downloads

| File | Role | SHA-256 |
| --- | --- | --- |
| [Server.zip](https://github.com/Pyr0G/StationDesk/releases/download/v4.1.0-rc12.fix15/Server.zip) | Organizer laptop | `90FF2125A168DED91DC9D9AC07EC9B383CE20894289849A35DACF2B7B73203B9` |
| [Client.zip](https://github.com/Pyr0G/StationDesk/releases/download/v4.1.0-rc12.fix15/Client.zip) | Prepared station | `E90C8EFD4B49D36E2CECEC598BBA548B49E688E7849202EE4FADE26FBDA0DFF7` |

Both packages are unsigned. Compare each download with a trusted copy of the expected hashes before extracting or running anything. From the download directory in PowerShell, run

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\Server.zip, .\Client.zip
```

Stop if a digest differs. Keep the whole role folder together. Start with `Preview.exe` for simulated data. Install only on compatible systems where the build is approved.

## Verification files

- [Archive checksums](receipts/SHA256SUMS.txt) and [build receipt](receipts/Release.json). The receipt SHA-256 is `E50945E82421A144C152A4EA16093A3E140F3F13C01374C840CE7A317164F19F`.
- [ASAP setup guide](manuals/StationDesk-RC12-ASAP.pdf) · [Full manual with 120 checks](manuals/StationDesk-RC12-Full-Manual.pdf) · [PDF checksums](manuals/Manuals.sha256)

The receipts identify this public app pair. Windows, game payloads, machine-specific evidence, optional vendor tools and event configuration are separate. Use the [source build instructions](../../../CONTRIBUTING.md) for local changes.
