# StationDesk 4.1 RC12 Fix 15 · StationNet 1

[Public pre-release](https://github.com/Pyr0G/StationDesk/releases/tag/v4.1.0-rc12.fix15.stationnet.1) · [Network deployment and USB enrollment PDF](manuals/StationDesk-Network-Deployment.pdf) · [Prepare a kit](../../../deployment/Network/README.md) · [Installation](../../../management/Studio/Packaging.md)

## Downloads

| Windows x64 archive | Build ID | SHA-256 |
| --- | --- | --- |
| [Server.zip](https://github.com/Pyr0G/StationDesk/releases/download/v4.1.0-rc12.fix15.stationnet.1/Server.zip) | `F7E6F4DB8005` | `D0ABA917D722A08B87ECCC6C903359193BFC45A05B430B7CC3ADDFA9FBD7A550` |
| [Client.zip](https://github.com/Pyr0G/StationDesk/releases/download/v4.1.0-rc12.fix15.stationnet.1/Client.zip) | `64D876B83BA4` | `2B9E4F9B0256665AC6298E5D81962962EEC89F5B4936614700564BB1D08B3482` |

Both unsigned packages report version 4.1.0. Use the build IDs to distinguish this release from the [original Fix 15 pair](../v4.1.0-rc12.fix15/README.md). Check each archive against an independently trusted record before extraction.

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\Server.zip, .\Client.zip
```

Stop on any mismatch. Extract the complete role folders. Use `Preview.exe` to explore simulated data, or `Install.exe` on approved, compatible machines. Keep event data and backups outside the application folder. The Client requires compatible Station Maintenance components. For new images, use the matching Client manifest and requalify your image before field use.

## What changed

**Deployment → StationNet** brings the sender into the Server dashboard. Load an approved local kit, export the receiver to a native WinPE drive, run the 2 GiB RAM test on an isolated LAN and select the image and recipients. Monitor per-seat transport, progress and remaining transfer time. The sender supports multicast with TCP repair, TCP fallback and TCP-only operation. Disk inspection and confirmation take place at each physical station.

**The public Server needs an operator-built kit.** The standard ZIP accepts **Choose Kit.pin**. For in-app **Create kit**, build a private Server with your approved receiver template. See [media preparation](../../../deployment/Network/README.md#2-build-one-private-kit-per-event). Windows images, boot media, credentials, event data, games and vendor binaries are excluded.

The [operator checklist](../../operations.md) covers enrollment after the first boot. Verify identities at both ends. Test on a spare before a physical batch.

## Verification records

- [Public archive checksums](receipts/SHA256SUMS.txt) and [build receipt](receipts/Release.json). The receipt SHA-256 is `28CFF4FB4D582D15EFF323948960BE2BA98B2C6D3DD51E61CF77FA36C666D230`.
- [Network guide checksum](manuals/Manuals.sha256) and [reproducible guide source](../../../tools/manuals/network.py).
- [Source checks](../../../CONTRIBUTING.md) and [offline network tests](../../../deployment/Network/README.md#offline-testing). These tests use synthetic media and simulated stations. Physical installation, hardware support and game readiness require local verification.
