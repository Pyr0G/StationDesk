# StationNet for Windows deployment

Use **StationDesk Server → Deployment → StationNet** to send a verified Stage 18 image to one through fifteen wired PCs. The organizer keeps the image drive. A portable USB drive starts each PC in WinPE. The station still requires an operator to check the disk and confirm installation.

[Public deployment and USB enrollment guide](../../docs/releases/v4.1.0-rc12.fix15.stationnet.1/manuals/StationDesk-Network-Deployment.pdf) · [Download and verify the apps](../../docs/releases/v4.1.0-rc12.fix15.stationnet.1/README.md) · [Build Stage 18](../18-Rebuild/README.md)

## 1. Prepare trusted inputs

Use a dedicated wired IPv4 network and an approved spare PC for the pilot. Keep the laptop on AC and awake. Record each seat’s physical label, disk model, capacity and full serial privately. Finish backups first. StationNet requires one eligible blank internal NVMe or SATA disk per seat. It needs room for the compressed WIM, the expanded installation and working space. The kit builder reports the minimum capacity.

Start from an independently verified **public Stage 18** Event folder produced by [build_event18.py](../../tools/build_event18.py) with the matching Client, game inventory and Windows image. Use a separate, approved x64 UEFI WinPE key with PowerShell and the required network and storage drivers. The public archives exclude images, event-specific receiver templates and keys.

Keep the following independent approval records outside the checkout.

- SHA-256 of `Event\SHA256SUMS.txt` from the media build. It identifies the image and the generated installation helpers.
- SHA-256 of `sources\boot.wim` from the approved WinPE build. Export checks this before copying the receiver.
- The intended Windows image SHA-256 and the kit fingerprint once built. Compare them with the operator screens.

Only use known, trusted media. A digest next to a downloaded file does not establish who approved it.

## 2. Build one private kit per event

With the [source checkout](../../CONTRIBUTING.md), use a Windows x64 build computer with Python 3.11+ and the .NET Framework 4.8 compiler. From the repository root in PowerShell, replace the example drive letter with your approved source.

```powershell
$eventPin = Read-Host 'Approved SHA-256 of Event\SHA256SUMS.txt'
$bootPin = Read-Host 'Approved SHA-256 of WinPE sources\boot.wim'
py -3 -B .\deployment\Network\build.py --event D:\Event --manifest-sha256 $eventPin --boot-sha256 $bootPin
```

The builder regenerates the expected helpers from public source, compares the full manifest and verifies the WIM. Receiver files are limited to 1 MiB each. If any check fails, stop and review the media build. On success it prints the path to a fresh `Current\NetworkDeployment\Batch-…` folder. Keep the batch private. **Kit.pin** identifies the receiver manifest. The separate `StationNet\session.key` is a shared secret. Protect the laptop, backups and USB drive.

Choose one method for loading a kit.

- **Public Server download** — use **Choose Kit.pin** and select the file from the verified batch. Check the full digest against your build record.
- **Local Server with a receiver template** — use the [packaging instructions](../../management/Studio/Packaging.md#build-a-new-release) with the same two approval records. Select **Create kit** in the live application and confirm. This generates a fresh key offline. The public download leaves this button disabled.

Reuse one kit across the seats in this event. Rotating a kit changes its fingerprint. Export the replacement, reload every receiver and repeat the RAM test. Keep Windows images, generated kits and templates, event identities, passwords, logs and hardware records outside Git.

## 3. Export and test on a spare

1. Select **Export to USB** in StationNet. Confirm the letter, model and capacity of the existing native WinPE drive. A different complete kit requires an additional confirmation and a local backup. Stop for unexpected contents. Wait for **USB kit verified** and safely eject the drive.
2. Select the laptop’s wired adapter and **one** seat. Choose **Multicast 2 GiB** only on an isolated LAN. Wait for **READY**. The test can saturate the link.
3. On that PC, use the one-time UEFI boot menu for the WinPE key. Wait for `wpeinit`. Run `E:\StationNet\Load.cmd` using the correct USB letter. Check **RAM kit verified** and the full fingerprint before removing the USB and pressing Enter. To return to the loaded menu in the same session use `X:\StationNet\Load.cmd`.
4. Choose **6**, enter the physical seat name and confirm the wired IPv4. Use discovery or type the sender IPv4. If approved, enter `YES` for temporary WinPE rules. Check the sender address. Require **PASS** and confirm cleanup of any temporary rules.
5. Keep the same Server session, kit and interface. The 12 MiB warm-up and 2 GiB test use generated data. They do not prove that the image, disk or installed Windows will work.

The sender uses TCP 47831. Automatic mode uses IPv4 multicast group `239.192.18.15`, UDP 47831 for data and UDP 47832 for discovery. Scope the network policy to the deployment window and devices. Use TCP only with manual addresses where multicast is unsuitable. Each unicast receiver consumes a separate copy of the image.

## 4. Deploy the approved batch

1. Prepare every chosen PC in WinPE, with its USB removed after RAM verification. In Server select only those seats, then the matching `Windows18.wim`. Review the cap or explicitly select **Uncapped** on an isolated network. Automatic mode requires the RAM pass. **TCP only** skips multicast.
2. Choose **Review and start sender**. Compare the image digest, path, wired interface, mode, rate and recipients with your records. Confirm and wait for **READY** after the entire source image passes verification.
3. At each PC choose **2 Inspect local disks**. Verify a single healthy, eligible RAW disk against its full physical identity. Stop for existing partitions, missing backups or any doubt. Never bypass a protected disk warning.
4. Choose **3 Deploy Windows**. Verify the seat, its wired IP, the laptop address and the selected transport. Compare disk identity again. Only for the approved disk, enter its full serial and the exact displayed `DEPLOY N` phrase. **This partitions and formats the selected disk.** The image transfer starts when every selected seat has joined.
5. Watch each seat. UDP indicates multicast. TCP can repair missing data while multicast continues. Sustained loss can move that seat to TCP unicast. Transfer ETA excludes readback and installation. Wait for each local **PASS Deployment verified** before continuing. On interruption leave the unfinished disk unbooted and investigate from WinPE.
6. In the same session use **4 Stage accounts**, then **5 Power off** after verification. Enter the administrator password only at the station. With the key unplugged, boot the internal disk. Confirm the User desktop and check `hostname` and `whoami`.

## 5. Enroll and trust

After first boot, use **Deployment → Event and enrollment** on the laptop. Create or resume the event and load its key. **Export public USB folder** creates a separate `Station-Enrollment-…` folder. The same operator-controlled USB drive can carry it beside StationNet. Keep custody of the drive since the receiver folder contains a private key.

On each station open administrator tools in Client. Review the public folder and compare the full event fingerprint, addresses, seat and wired adapter with the laptop and local records. Run **Set up, enroll and verify**, **Verify station** and then **Verify player** as User. Return the USB to the laptop. Under **Trust stations → Inspect folder**, compare each returned station fingerprint, seat, IPv4 and MAC against the corresponding PC before trusting it. Refresh Overview and check status, session and link. Investigate **Review** or missing readings before handover. See the [operator checklist](../../docs/operations.md).

## Offline testing

Run from the checkout on Windows. The media tests use synthetic files and mock disk operations. The transport fixtures use loopback only. The extended suite covers startup loss, mixed fallback, readback failure and a simulated 15-seat batch.

```powershell
py -3 -B .\deployment\Network\test_media.py
py -3 -B .\deployment\Network\test_transport.py --full
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\deployment\Network\MenuTests.ps1
```

Qualify the complete process on a spare and then on a small physical batch before expanding to a room.
