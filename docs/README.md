# StationDesk release records

## 4.1 RC12 Fix 15 · StationNet 1

[Current public downloads and checksums](releases/v4.1.0-rc12.fix15.stationnet.1/README.md) · [Network deployment PDF](releases/v4.1.0-rc12.fix15.stationnet.1/manuals/StationDesk-Network-Deployment.pdf) · [Prepare a kit](../deployment/Network/README.md)

The current pre-release adds a wired deployment page in Server. It uses per-event receiver kits that operators build from their own approved media. The [operator checklist](operations.md) covers enrollment after boot.

## Original 4.1 RC12 Fix 15

[Download and verify the apps](releases/v4.1.0-rc12.fix15/README.md) · [Operator checklist](operations.md) · [Build from source](../CONTRIBUTING.md)

This public candidate includes the two desktop apps, deployment tooling and operator guides. The release identifies the archives with SHA-256. A local rebuild produces new files and needs its own review.

### What to check

- A recovered startup bind failure should be distinguishable from a current SSH fault.
- With VALORANT closed, a loaded Vanguard driver and cleanly stopped manual service can report **Standby**. Confirm **Running** during play. Investigate an incomplete installation separately.
- Check each station’s enrollment fingerprint. Test the correct and incorrect Steam seat, player sign-in and the protected match state before expanding a deployment.
- Check graphics, display refresh, audio, input, launchers, anti-cheat and two cold starts on each hardware class. Validate recovery and withdrawal on two distinct seats.

The [automated suite](../tools/Test-StationDesk.ps1) checks application behavior, packaging and simulated deployment. It cannot certify hardware, account access or a Windows image. No physical deployment is claimed for these public binaries.

## Acceptance and signing

The [acceptance criteria](StationDesk-v4-Acceptance.md) cover 111 requirements. The [delivery matrix](StationDesk-v4.1-Delivery.md) and [test definitions](StationDesk-v4-Tests.json) add nine release checks. Record actual results in a new local worksheet for each candidate.

The distributed pair is unsigned. Check application policy on the intended machines before approval. A new signed build needs its own publisher validation, application receipts, image and physical checks. See [packaging](../management/Studio/Packaging.md) and [signing a new package](StationDesk-v4.1-Signing.md). Never commit signing material.
