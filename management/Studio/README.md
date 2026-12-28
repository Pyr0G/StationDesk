# StationDesk 4.1

This release contains two Windows desktop apps, a management dashboard and a station client. They use WPF, a compiled x64 Windows launcher and the protected PowerShell maintenance tools. The station operating system must already include the compatible Station Maintenance files. There is no separate inbound web server, cloud sign-in or live screen viewer.

## Network deployment

Open **Deployment > StationNet** on the organizer laptop. Live deployment requires an approved Stage 18 image, the matching Client, a native WinPE drive and an isolated wired network. Preview shows the controls with simulated data.

1. Choose **Kit.pin** from your trusted local batch. Compare the entire kit fingerprint with your independent record. The public Server excludes event templates. A local Server built with the template in **Packaging** also supports **Create kit**. Create a fresh kit once per event and keep the private batch offline.
2. Select **Export to USB**. Verify the drive letter, model and capacity. The boot image must match your approved WinPE digest. Wait for verification before ejecting. Boot the station in UEFI mode, wait for wpeinit and run StationNet\Load.cmd from the USB. Compare the full fingerprint with Server before unplugging the verified drive.
3. Choose one wired seat and **Multicast 2 GiB**. Wait for **READY**. Use **6** in WinPE for the uncapped RAM test. Confirm the sender, PASS result and temporary rule cleanup.
4. Choose the matching Windows18.wim and the exact recipients. Set the rate, review the image hash and select **Review and start sender**. Automatic mode uses multicast with TCP repair and fallback. TCP only sends separate copies and skips the multicast test.
5. After **READY**, use **2** at each PC to inspect the target. Stop for uncertain identity, an existing partition or an incomplete backup. Option **3** requires local serial and disk confirmation before it formats the disk. Transfer begins once every selected PC has joined. Wait for image readback and local installation verification.
6. In the same WinPE session choose **4** to stage accounts, then **5** after verification. Boot the internal disk. Use **Deployment > Event and enrollment** for management. **Export public USB folder** creates a separate enrollment folder. Compare event and station fingerprints in their respective steps before trusting a seat.

## Review both apps first

Extract both archives into separate folders. Open Preview.exe in each folder. Both previews operate on fictitious data, including one unreachable seat and a seat with high latency. Select a team on Overview, inspect Monitoring, then open Diagnostics. On the station, switch between the administrator and User previews using the bottom left button. Under Deployment, try Preview new enrollment. No real request, trust decision or account change runs from preview.

Use **F1** on any screen. Select a guide, press **Ctrl+F** to search within it and **Esc** to return. You can select and copy text. Help works offline.

- **Games** covers player sign-in, seat assignments, launcher checks, CS2 settings and the per-game rehearsal log.
- **Sensors** explains temperature, capture, frame times and missing measurements.
- **Servicing** covers inventories, Windows Update, driver packages, pilots, rollout and recovery.
- **Connections** explains Ethernet and Wi-Fi, SSH, SFTP and Remote Desktop.
- **Install and repair** covers release checks, upgrades, shortcuts and signing.

## Confirm an action

On the dashboard or station client, read the warning and check the action, affected PCs and consequences. Select **Confirm** or press **Enter** once to proceed. Press **Esc** to cancel. For a distribution, **Confirm and recheck seats** verifies the recipients again before sending.

Supply the details each form requests, including approved SHA-256 values and version numbers. In a text field, press **Enter** to submit the form. Windows, OpenSSH and game launchers still handle their own password and sign-in prompts.

## After approval

1. Reserve one management Ethernet IPv4 and optionally a distinct Wi-Fi IPv4. Reserve a wired address for every station. Keep PC-01 through PC-05 in Team A, PC-06 through PC-10 in Team B and PC-11 through PC-15 in Extra.
2. Install Server as the standard operator. An existing event and roster are reused. Under Deployment, check the event key and load it with the native OpenSSH prompt. For a new event enter the reserved addresses and optionally a CS2 server IPv4 and port. Leave the endpoint blank to disable Join. Use **Save CS2 server** to change the destination on an existing event. Clear it and save to disable Join. Keep the passphrase in approved secure storage outside the app.
3. Export the public setup folder to trusted media. Never transfer the private Event folder. Keep the hardware labels and event fingerprint available for inspection.
4. Start the installed Client from the local User desktop. The event image includes it. The player account restricts `Install.exe`. Reserve separate installation and repair for approved administrator maintenance. For enrollment, open Administrator tools and approve UAC with the local event Administrator account. If the station is already enrolled, use Verify station and review management addresses. Avoid duplicate enrollment.
5. On a new station open Deployment and review the public folder. Verify the full management fingerprint, server addresses, physical seat label and wired adapter. Use Set up, enroll and verify once. This configures automatic SSH startup, checks Windows setup, account policy, RDP and enrollment, silences User notifications and exports the public seat identity. If export fails after enrollment, refresh and use **Verify and export** on the existing identity.
6. On the management dashboard choose Deployment and inspect the folder containing the returned identities. Confirm each seat only after comparing its physical label, IP, MAC and entire station fingerprint. No unknown seat or new address is automatically trusted.

## Chrome Home and startup

The default page is `https://example.org/`. To use your own public landing page, set the URL in `Get-EventHome4` in [ChromePolicy.ps1](ChromePolicy.ps1) before building the Server, Client and offline image. Use a canonical HTTPS URL without user information, query parameters or fragments. Include the trailing slash for a bare domain. The address is public in both apps. Keep access codes and personal links out of it.

The installer seeds new profiles only. For an existing station, close Chrome, select **Management → Apply event policy** in administrator tools, then verify Home and startup as the player. **Restore previous** removes the settings StationDesk added. Restore managed settings before replacing a build that uses a different URL.

## SSH startup

New enrollments with this Client use **Automatic**. On a previously enrolled station, updating the Client keeps the current setting. With SSH running, open **Administrator tools > Deployment > SSH startup**, select **Use automatic startup**, then **Verify station**. This keeps the station identity and management addresses. Test a restart and a full shutdown followed by power-on. Refresh the dashboard after each boot. Older servers may flag automatic startup for review even when connected.

Automatic mode adds a local SYSTEM task that runs only at boot. If the SSH service fails to start, the task waits for the enrolled Ethernet adapter and address, verifies the SSH configuration and firewall, and can retry once during the first two minutes. It leaves a running service alone. A changed address or failed verification requires local review. With SSH running and verified, **Use delayed startup** restores the previous timing and removes the retry task. Withdrawing access also removes the task.

## Run the event

1. Select **Check event readiness**. Review every seat, including warnings. Check the original power-on sequence twice, Chrome Home and startup, UAC, actual display mode, sound, keyboard, mouse, launcher sign-in and gameplay in person. Missing optional sensors show dashes. A check covers registered stations only.
2. Keep seats protected during play. To operate on idle seats choose a group or individual cards, open Management, verify everyone has finished, then Set idle. Check recipients carefully before power or game actions. A game, an expired reading or a lost connection restores protection. Administrator SSH and SFTP are independent of this guard. RDP can interrupt the player.
3. Use **Games** to inspect sign-in, updates and the approved preset. New Steam lists default to **Flexible** on PC-01 through PC-10. Each seat accepts its own assigned event account or a personal account and blocks the other nine listed accounts. Review the list and recipients before sending. Use matching Server and Client builds and the same list version on every playing PC. Sign in through the official launcher at the player desktop. Check downloads and test actual server arrival. Fortnite and VALORANT game starts remain local. Keep passwords and signed-in launcher sessions outside deployment media.
4. In **Management**, preview the replacement desktop before sending. Use **Restore original** for the desktop. Close Chrome before applying or restoring the temporary User policy. Verify Home and startup separately in the User client. Check chrome://policy if the browser ignores the setting. Google guidance https://support.google.com/chrome/a/answer/187202
5. After the event, sign out of all game accounts and close remote sessions. Restore the desktop, managed files and temporary settings. Withdraw access locally, check for unfinished cleanup, verify SSH and RDP are closed, then retire each identity on the management server. Unload the event key. Archive only after the roster is empty.

## Measurements and records

Status refreshes automatically after 30 seconds. Registered management interfaces are checked every five seconds. The chart covers the last 60 samples. Up to 240 points are available for CSV export. History resumes from the most recent two hours for the same station and event. A reading becomes stale after two minutes. Deep reports expire after ten minutes. Status is a snapshot, so a game can start or stop between checks.

The dashboard flags low free space under 30 GB, RAM below 2 GB, CPU at 90 C, GPU at 85 C, management latency at 45 ms, ICMP loss at 5 percent and frame-time p99 at 30 ms. These are review thresholds. If ping receives no replies, the Server checks TCP connect time over the SSH route and leaves ICMP loss blank. Use the actual hardware limits for final acceptance.

Activity shows up to 150 recent entries from this app session. Local files under %LOCALAPPDATA%\StationDesk\Studio contain measurements and action summaries. They may identify stations and technical problems. Keep exports private and review retention after the event. The application stores no operator passwords or announcement bodies. The original OpenSSH audit remains separate. Keep servicing records, rehearsal observations and exported inventories with the private event evidence. Review all copies before sharing.

## Validation

From the repository root in 64-bit Windows PowerShell 5.1 run the individual Test scripts in management\Studio. Run Test-Studio.ps1 twice using -Role Server and -Role Client. Use a new directory with -RenderFolder to export isolated screenshots. Tests cover generated data and simulated transport. Validate Windows code approval, deployment, actual network switching, remote actions, vendor launcher behavior, sensors and simultaneous load on real equipment before public use.
