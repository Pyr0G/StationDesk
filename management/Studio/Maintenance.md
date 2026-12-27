# Windows and drivers

**Servicing** is available on the dashboard and in Administrator tools. Keep a local operator and working recovery media at the pilot station. Save work, stop launcher maintenance, quit games and launchers, keep Ethernet connected and leave the User desktop signed in. Allow enough time for Windows deadlines.

## Review a pilot

1. Select one PC. Choose **Hardware inventory**. Read the operating system, board and revision, device IDs, driver providers and versions. Check faults first. Filter by device class or search for a device ID. Export a copy before making changes.
2. Select **Scan Windows Update**. Read the configured source, policy, recent history and pending restart. A failed or truncated scan is inconclusive. An empty successful scan covers the visible offers from that source at that time. Leave automatic refresh on during a long scan. StationDesk continues to read status independently. A reading expires after two minutes without fresh telemetry. Refreshing then revokes approval and removes old offers. With the same Client and boot, **Export inventory** keeps the previous results marked **Expired - export only** until the next check. Repeat hardware and update checks before installing.
3. Check title, KB, revision, classification, source, deadline and hardware match. Give firmware, BIOS, networking, storage, feature upgrades, uncertain offers, license prompts and interactive setup to the local operator. Resolve conflicting policies with the Windows administrator first.
4. Save the previous working driver and check recovery arrangements. Set only that PC idle in **Management**. Review the pilot install for the exact revision and physical seat. The approval lasts 15 minutes. A new offer requires a fresh review.
5. The station checks current state again and runs the selected job locally. Windows Update can download the approved item. Keep the station powered and connected. Look for its result in **History**. A restart is a separate operator decision. Windows can enforce its own deadlines independently.
6. If needed, approve a restart after saving work. Allow time for Ethernet and SSH to come online. Refresh, rescan, read hardware again and verify versions, device errors, wired network, screen mode, refresh rate, sound, game launch and anti-cheat in person. Check sign-in and management after a cold start.
7. With fresh reports and no unresolved issues, use **Confirm physical pilot checks** on the management server. Only a matching qualified pilot permits **Roll out to selection**. Check the full list and all devices before approving. StationDesk runs installations in sequence. **Pause rollout** revokes remaining work while an installation already under way can finish.

## What Windows can install

StationDesk offers eligible security, critical, definition and quality rollup updates. Windows driver approvals require a display or media offer with one exact hardware match, the existing provider and an identifiable higher version. Windows selects the driver. Check the version actually in use after any install.

**Exclude drivers temporarily** saves the previous Windows quality-update driver policy. Use **Restore driver policy** when maintenance ends. Check the effective setting again if a domain or device manager applies policy. This switch cannot freeze all updates, stop an active install or suppress a Windows restart.

Microsoft policy reference https://learn.microsoft.com/windows/client-management/mdm/policy-csp-update#excludewudriversinqualityupdate

## Offline packages and vendor tools

- On the server, choose **Prepare driver ZIP** for an inventoried device. Use an extracted, approved manufacturer package matching that hardware ID and Windows build. Check the INF, catalog, publisher, provider, driver version and every file. Omit third-party wrappers and firmware.
- Select an idle pilot. Enter the approved SHA-256 and choose **Review and cache ZIP**. Check the recipient, hardware ID, publisher, build and source before choosing **Confirm and recheck seats**. Refresh **Hardware inventory**. Caching leaves installation as a separate step. An eligible update exports the previous driver before calling Windows PnPUtil. Windows can retain a higher ranked driver. Verify the active version in Device Manager.
- Use **Copy SHA-256** beside the cached driver to copy its ZIP digest. Compare all 64 characters with the independently approved value before pasting it into **Approved ZIP SHA-256**.
- For a device with error 28, Windows can list a matching PCI vendor and device ID or ACPI alias. Select **Prepare recovery ZIP** if the signed INF uses this alternate ID. Check the manufacturer, board and revision. StationDesk permits caching and local review only. In Administrator tools, check that **Approved ZIP SHA-256** matches this package and choose **Check cached recovery ZIP** before inspecting those files in Device Manager.
- Keep an independently checked recovery copy with the operator. Export to a new folder. Use the local recovery check and compare the actual hardware ID before using any files. Missing drivers and networking or storage faults need local attention. The recovery tools do not inject drivers into WinPE.
- Check detected support links and installed vendor tools against the exact model. For an approved vendor installer, confirm the source, SHA-256, digital signature, product and distribution rights. Use the matching tool locally and review its proposed changes. An installer check does not install a tool or approve every update it offers.

Microsoft PnPUtil reference https://learn.microsoft.com/windows-hardware/drivers/devtest/pnputil-command-syntax

## Lost contact or a failed job

Stop expansion. Reconnect and use **Read job history** and **Reconcile**. Compare the job ID, revision and time with Settings > Windows Update > Update history or the active driver in Device Manager. A timeout can leave Windows servicing the PC. Never repeat an uncertain installation or force a shutdown.

After local review, close a failed job only if installation has ended and the recorded result warrants it. Rescan. For a regression, use Device Manager's Roll Back Driver where available or the previous verified manufacturer package. Check Windows Recovery Environment and boot media before considering any destructive recovery.
