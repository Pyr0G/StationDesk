# StationDesk · Acceptance criteria

These 111 requirements define what to check on a station. The [delivery matrix](StationDesk-v4.1-Delivery.md) adds nine release checks. Record actual results for each build in a new local worksheet.

[Operator checklist](operations.md) · [Release record](README.md)

## Steam accounts

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| T01 | Confirm the event sign-in model | Keep the ten-account plan conditional on specific Valve permission for public use. Confirm the applicable event arrangement first. Otherwise, use individual player sign-in and remove each player’s remembered session at handover. |
| T02 | Map the ten existing Steam accounts | Ten accounts are prepared. Where authorized, map each of PC-01 through PC-10 to a distinct public Steam profile URL. Keep email masks, login names, credentials and recovery details private. Do not assign an account to Extra seats. |
| T03 | First sign-in and recovery rehearsal | Sign in once through Steam on each authorized seat. Confirm one Steam launch and the correct session after two cold boots. Explicitly sign out on a test PC and rehearse operator-assisted sign-in. Check sign-out at event close. |

## Game files and launcher recognition

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| P01 | Collect clean game content on PC-01 | Use dedicated download access in Steam and separate temporary Epic and Riot accounts. The latter two may share one mask if accepted. Update and verify all three titles in their launchers. Collect only approved game content and record its three manifest hashes. |
| P02 | Build and deploy one complete Windows image | Use the Stage 18 collector and image builder to embed CS2, Fortnite and VALORANT in one WIM. Verify hashes after capture and deployment. Check that launcher credentials, copied sign-in data and personal profiles are absent. No separate game payload should be needed on site. |
| P03 | CS2 recognized by Steam | On a clean deployment, confirm CS2 appears installed and playable in Steam after sign-in. Complete supported discovery and integrity checks if needed. Record any download, then start CS2 and reach the menu. |
| P04 | Fortnite recognized by Epic Games | Check the deployed Epic launcher version and use supported detection or repair where available. Confirm Fortnite appears installed in the player’s library and launches locally after sign-in. A full reinstall does not meet the preload goal. |
| P05 | VALORANT recognized by Riot Client | Sign in locally, check the installed location in Riot Client and use supported discovery or repair if required. Confirm the launcher recognizes the deployed game and retains it after restart. |
| P06 | Vanguard and local VALORANT launch | Let the official Riot installer provision Vanguard on the deployed hardware. Complete requested restarts and check its service and driver. Launch VALORANT locally and verify game entry. Keep launcher accounts and anti-cheat installation state out of the shared copy. |
| P07 | Repeat the update cycle for all three titles | Use a real pending patch per title. Try the supported dashboard action first, then the official launcher manually if required. Confirm the queue finishes, the game launches and recognition survives restart. Record manual steps and data downloaded. No remote Fortnite or VALORANT launch. |

## Default CS2 configuration

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| C01 | Review the sanitized CS2 preset | Review the prepared player settings and the 13 graphics overrides. Confirm right-handed play, jump with Space and wheel down, and select the previous weapon with wheel up. Check that only the 19 approved binds change on a clean profile. Keep duel, mm and practice separate. Compare the reduced v4 import with the full preset. |
| C02 | Apply the approved preset on a fresh deployment | Use the approved player configuration by default without a manual console command. Reconcile settings outside the current v4 importer before release. Merge quality settings into the active local profile, preserving its resolution, aspect ratio, refresh rate, monitor and device data. Back up originals and flag any existing custom autoexec. |
| C03 | Check actual CS2 defaults after restarts | Compare every approved category in the CS2 menus on first applicable launch and after a second launch and cold boot. Check Steam Cloud conflicts, GPU and monitor compatibility, and restoration of originals. A file on disk alone is insufficient. |

## Drivers

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| D01 | Hardware inventory and update candidates | Collect motherboard and device IDs, hardware revision, driver provider, installed version, missing devices and candidate versions per PC. Include graphics, chipset, Ethernet, audio and storage. Group matching hardware and show unresolved devices. |
| D02 | Offline storage and Ethernet support | Prepare signed drivers matched to the event hardware. If needed, supply storage support to both WinPE and installed Windows. Confirm the internal disk is detected and Ethernet works on the deployed PC before relying on dashboard access. |
| D03 | Vendor tools for detected hardware | Stage official installers with the image where permitted. Offer NVIDIA App, AMD Software Adrenalin Edition and Intel Driver & Support Assistant only for applicable devices. Include the relevant AMD chipset or board package when needed. Use vendor-supported controls or show a local action. |
| D04 | Approved driver packages and offline fallback | For unsupported vendor automation or unreliable venue internet, cache signed, versioned packages with source, hash, hardware IDs and Windows compatibility. Retain the previous known-good version. Reject mismatched or untrusted packages. |
| D05 | Dashboard driver installation | Show current and proposed versions and source. Approve a pilot per hardware type, stage locally and install through a supported package interface. If interaction is required, show Needs local action. Recheck the active driver, device faults, Ethernet, display refresh and game launch after any restart. |

## Windows Update

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| W01 | Scan Windows Update by station | Have an authorized local station component scan the configured Windows update source. Show applicable KBs, revision, classification, source, device match and restart state. Distinguish an offline or failed scan from no updates. |
| W02 | Separate software, drivers and firmware | Separate Windows security and quality updates, optional or feature updates and driver offers. Send hardware offers to Drivers. Flag firmware, BIOS and uncertain items for separate review. Exclude these from routine bulk approval. |
| W03 | Coordinate automatic Windows driver delivery | Inspect effective policy and save its previous state. During managed maintenance, propose excluding drivers from routine quality updates where supported. Reconcile this with the existing pre-capture baseline. Detect policy conflicts, retain security servicing and restore the prior event policy on withdrawal. |
| W04 | Dashboard Windows update jobs | Preview and approve specific updates for idle stations. Track scan, download, install, restart required, failed and complete states per PC. Coordinate with Windows’ own update scheduling. Keep per-update results and rescan before marking an update complete. |
| W05 | Pilot rollout, restart control and recovery | Apply to both driver and Windows jobs. Start on one idle station per hardware type, then expand in batches. Recheck idle state before changes. Require explicit StationDesk restart approval. Warn about Windows restart deadlines. Pause on failure or lost contact, reconcile after reconnect and retain a tested recovery path. |

## Management dashboard

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| M01 | Installation and shortcuts | Install as the standard operator. Open the dashboard from Start and the desktop and confirm the existing event is preserved. |
| M02 | Event prerequisites | Run Check prerequisites. Confirm the result reflects the operator, Windows PowerShell, OpenSSH and agent availability. |
| M03 | Event creation | Create a test event with reserved Ethernet and optional Wi-Fi addresses. Include the CS2 server address and port for the Join test. |
| M04 | Event key lifecycle | Create a passphrase-protected key using OpenSSH. Load it, unload it and reload it. Confirm the fingerprint stays consistent. |
| M05 | Public enrollment export | Export to a new USB folder. Confirm it contains public setup material only and the correct event fingerprint. |
| M06 | Identity review and trust | Inspect one public identity and a folder. Compare physical seat, full station fingerprint, IP and MAC. Confirm only approved seats enter the roster. |
| M07 | Identity conflicts | Check duplicate or conflicting test identities. Confirm they cannot silently replace a trusted seat. |
| M08 | Roster and teams | Check PC-01 to PC-05 in A, PC-06 to PC-10 in B and PC-11 to PC-15 in Extra. Compare the roster with the physical seat list. |
| M09 | Selection and confirmations | Select one, several, a team and all, then clear. On Games, deselect a seat and compare the focused seat with the actual confirmation list. Cancel on any discrepancy. |
| M10 | Live station cards | Compare player, processes, last reading, CPU trend and pending, online, review, offline and stale states with a test PC. |
| M11 | Polling controls | Test manual Refresh, pause, resume and automatic polling around 30 seconds. Confirm a reading expires after two minutes. |
| M12 | Automatic network choice | Use both approved addresses, disconnect Ethernet, then reconnect it. Confirm the source of each new SSH request and that the station stays wired. |
| M13 | Network quality | Compare the dashboard’s three ICMP probes with reachability from the management server to the station. A blocked probe can coexist with a working SSH session. |
| M14 | Safe connection retry | On a test network, check one fallback for eligible reads. Confirm interrupted actions and authentication failures are never retried automatically. |
| M15 | Wi-Fi reservation changes | Change or remove the reserved address on the server. Confirm the station still requires separate local approval. |
| M16 | Match protection | Check default protection, Set idle and Protect. Confirm play, lost contact or stale data remove idle permission. Check SSH and SFTP separately. |
| M17 | Organizer announcements | Send a Polish test message to idle test seats. Confirm correct recipients, accents and visibility with Windows notifications silenced. |
| M18 | Timed break | Check that a protected seat refuses the break. On an idle seat, verify the 60-second countdown, automatic return and Esc dismissal. |
| M19 | Administrator PowerShell | Open the external SSH console for one trusted seat. Check station name and administrator identity while User remains signed in. |
| M20 | SFTP transfers | Open the separate SFTP console. Round-trip a harmless file, compare contents and confirm the transfer directory stays separate from event keys. |
| M21 | Remote Desktop | On an idle PC, compare the SSH-reported certificate with Windows, connect using the official client and check the local player session afterwards. |
| M22 | Remote restart | On a saved, idle test seat, check typed confirmation, reboot and renewed status after delayed SSH starts. |
| M23 | Remote shutdown | Cancel once. Then shut down a saved, idle test seat with typed confirmation. Check it goes offline and returns after physical power-on. |
| M24 | Remote Steam and Downloads | Ask the selected seat to open Steam and its Downloads view. Check the visible result in the User session. |
| M25 | Remote CS2 launch | Check the signed-out warning, then sign in locally and confirm CS2 opens on the selected idle station. |
| M26 | CS2 server Join | Confirm Join is unavailable without an endpoint. With an endpoint set at creation, check actual arrival on the intended server. |
| M27 | Fleet game update review | Run Check selected for a subset. Confirm the results and last-check times belong to those games and seats. Windows Update and driver checks have separate requirements. |
| M28 | CS2 package creation | Prepare reviewed event.cfg and optional cs2_video.txt. Record the manifest hash separately. Check rejection of unsupported commands. |
| M29 | Remote CS2 preset operations | With the approved package already on the station and games closed, apply, reset and restore event.cfg. Check the original file or absence is restored. |
| M30 | Fleet readiness | Run Check event readiness. Compare every registered seat, inspect PASS, REVIEW and FAIL, then recheck one and confirm reports expire after ten minutes. |
| M31 | Seat retirement | After local withdrawal, retire only the intended station. Reopen the dashboard and check the trust list. |
| M32 | Archive and resume | With sessions closed, seats withdrawn and retired, and the key unloaded, archive a test event. Restore its trusted archive and recheck the event fingerprint. |

## Station client · User

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| U01 | Standard desktop and UAC | Open the client as User. Confirm administrative changes are unavailable until Administrator tools opens an elevated instance via UAC. Cancel once. |
| U02 | Player verification | Run Verify player. Check the local standard account, automatic sign-in target, expected profile settings and no administrator rights. |
| U03 | Full shutdown and automatic sign-in | With work saved, use Full shutdown and power on manually twice. Confirm a responsive User desktop without a password prompt each time. |
| U04 | Chrome Home and startup | With Chrome closed, check both preferences. Open both settings pages from the client. Check the actual first page and Alt+Home after fully reopening. |
| U05 | Steam launch and startup | Launch Steam manually, then enable and remove Start with Windows. Cold boot after each change. Confirm the image startup command, Steam setting and StationDesk shortcut never produce duplicate launches. |
| U06 | Local CS2 launch | Sign in to Steam locally, launch CS2 from the client, reach the menu and verify the dashboard reports the game. |
| U07 | Local Epic and Riot launchers | Open each official launcher from the client. Confirm neither starts a match or requires stored StationDesk credentials. |
| U08 | Update preparation | Use Prepare updates and the individual Steam, Fortnite and VALORANT update controls. Confirm the expected official launcher opens and inspect its queue. |
| U09 | One-hour maintenance | Keep the client open. Check immediate and ten-minute cycles for up to an hour. Test manual stop and automatic stop when a game starts. |
| U10 | Apply CS2 video | With a signed-in local profile and CS2 closed after first launch, apply approved fields. Check resolution, refresh and GPU compatibility, and preserve device IDs. |
| U11 | Restore CS2 video | Restore the same active profile from its backup. Check that another account’s video settings remain unchanged. |

## Station client · Administrator

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| A01 | Machine-wide installation | Install on Windows with compatible Station Maintenance files. Check the Start and desktop shortcuts and the mode selected by actual privilege. |
| A02 | Physical console restriction | Confirm client setup is available on the physical station under the correct local account. An SSH or RDP session must not act as that console. |
| A03 | Finish Windows setup | Check local accounts, User sign-in and policy. Confirm cleanup only removes a matching deployment answer file and leaves unexpected files untouched. |
| A04 | User notifications | Verify, silence and restore User notifications. Confirm the Administrator profile, UAC and StationDesk announcements still work. |
| A05 | Review enrollment media | Choose the current public folder and wired adapter. Compare seat label, IP, MAC, reserved management addresses and full event fingerprint. |
| A06 | Guided enrollment | Run Set up, enroll and verify after confirming the seat. Check Windows setup, account policy, SSH, RDP, local verification and public identity export. |
| A07 | SSH access checks | Verify SSH on the enrolled Ethernet address. Confirm key-based access from approved sources and that a non-enrolled test source cannot connect. |
| A08 | Delayed SSH startup repair | Apply repair on a test seat if needed. After two full cold starts, check that SSH becomes available after the Ethernet address is ready. |
| A09 | RDP controls | Test, disable, then enable RDP for the enrolled management addresses. Check Network Level Authentication and certificate identity. |
| A10 | Public identity re-export | Verify the existing station and export again. Compare the full fingerprint before and after without enrolling again. |
| A11 | Management Wi-Fi approval | Close remote sessions, update the approved secondary address locally and verify both paths. Remove the secondary address and recheck Ethernet. |
| A12 | CS2 preset import | Use the independently recorded SHA-256 to import a reviewed folder. Confirm an incorrect hash prevents installation. |
| A13 | Local CS2 preset operations | Apply, reset and restore the installed event.cfg with the game closed. Compare the original file and verify another player’s files are unaffected. |
| A14 | Default CS2 preset | Test Make default on an idle pilot. Start CS2 and inspect the applied settings. Remove the default. Confirm a custom or edited autoexec.cfg survives. C02 covers installation on a fresh station. |
| A15 | Withdrawal | After closing remote sessions, withdraw the event locally. Confirm event SSH and RDP access are removed before retiring the seat on the server. |

## Shared features and diagnostics

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| S01 | Desktop interface and preview | Test navigation, resizing and scrolling across all seven pages. Open each preview and confirm simulated seats cannot perform live actions. |
| S02 | Package integrity | Check both releases against the build receipt. In a separate test copy confirm an altered listed asset is refused. |
| S03 | System readings | Compare CPU usage, free RAM, free disk, uptime and player session against Windows on the station and in the dashboard. |
| S04 | Display and graphics | Compare the GPU model, driver and active refresh rate with the PC. On supported NVIDIA hardware compare utilization and temperature with nvidia-smi. |
| S05 | CPU temperature input | Compare a recent HWiNFO CSV or compatible hardware-monitor WMI reading. Confirm unavailable readings appear as missing values. |
| S06 | Game frame measurements | With a separate PresentMon capture, compare FPS and mean and p99 frame times. Close the game and check stale readings disappear. |
| S07 | In-app alerts | Check low memory and disk, high temperatures, frame time, network quality and Steam sign-in warnings with safe test data. Review stale and offline states. |
| S08 | Charts and measurement export | Check the 60-sample chart and up to 240 samples in CSV. Reopen under the same seat and event and check recent history. |
| S09 | Game and launcher detection | Compare Steam, Epic, Riot, CS2, Fortnite, VALORANT and Vanguard states with default-path files, running processes and services. |
| S10 | Steam account signal | Compare signed-out and active Steam states. Confirm the operator still needs to check which account is active and online. |
| S11 | Version and update checks | Check CS2 version data against Valve when available. Compare offline, pending and missing results with each launcher. Check Epic and Riot updates there. |
| S12 | Hardware diagnostics | Check CPU, RAM, Windows volume health, device problems and display information against Windows and Device Manager. |
| S13 | Windows readiness | Review Windows build, image marker, TPM, Secure Boot, Windows RE, UAC, Chrome version and pending restart. Repeat privileged checks as administrator. |
| S14 | Network and service diagnostics | Check wired link speed, enrolled identity, SSH startup, Task Scheduler, Firewall, RDP and available policy checks. Review local results alongside the dashboard. |
| S15 | Event log summaries | Compare reported Windows critical events and OpenSSH critical/error counts with the last 24 hours in Event Viewer. |
| S16 | Diagnostics export | Run a local and a central report. Recheck one seat and confirm CSV details, time and status reflect the intended machine. |
| S17 | Activity records | Check successful, rejected and failed operations, recent session entries and CSV export. Confirm announcement text and credentials stay out of activity summaries. |
| S18 | In-app reference guides | Open the sensor and preset guides. Open the network guide on the management server. Check that the instructions are readable offline. |

## Gaps and design limits

| ID | Requirement | Acceptance criteria |
| --- | --- | --- |
| G01 | New client inside the deployment image | The Stage 18 builder still packages Field and SeatGames. Integrate the v4 client, its maintenance dependencies and shortcuts, and keep a single Steam startup mechanism. |
| G02 | Edit the CS2 endpoint on an existing event | The dashboard sets the address at event creation. An existing event with no endpoint cannot enable Join through an edit control. |
| G03 | Assign and validate one Steam account per seat | The existing Steam signal only reports activity. For an authorized event-account setup, map one unique account to each of PC-01 through PC-10. Detect a mismatch or require a clear manual check. Never expose recovery information. |
| G04 | Automatic recovery after Steam sign-out | Steam controls remembered sessions. On explicit sign-out, alert the operator, reopen Steam on request and guide official sign-in. Unattended recovery is outside the planned flow. Keep credentials and session tokens out of StationDesk. |
| G05 | Unattended patching of all games | Prefer dashboard-assisted updates through supported launcher functions. The current controls can request Steam Downloads and local launcher maintenance. Use manual updates where necessary. Full unattended patching is optional. |
| G06 | Publish a new preset to all PCs from the dashboard | A preinstalled event.cfg can already be applied remotely. New packages still need transfer and local import. The initial default belongs in the image or guided setup under C02. |
| G07 | Remote per-account video and default changes | Today, video is applied in the active local profile and an administrator enables autoexec. The initial default in C02 is a separate requirement. Remote per-profile edits are optional. |
| G08 | Automatic configuration of an existing Chrome profile | The client checks preferences and opens the relevant settings. Initial preferences for a fresh profile are a separate image step. |
| G09 | Automatic sensor installation and capture | Supply the optional temperature and frame-time providers separately. StationDesk reads available measurements. |
| G10 | Seamless transfer of open sessions between networks | Reconnect SSH, SFTP or RDP after a network change. Windows routes RDP and ICMP. Automatic source selection applies to new SSH requests. |
| G11 | Unattended enrollment and trust | The guided process keeps physical seat, address and fingerprint confirmation. New management addresses need local approval by design. |
| G12 | Persistent desktop wallpaper from the dashboard | Choose a JPG or PNG for all enrolled PCs or selected seats. Preview and confirm recipients. Save a protected local copy, refresh the signed-in User desktop and report each result. Keep the existing lock screen and restrictions. Test restart and full power-off with the management server disconnected. Retain the last working image on failure and allow restoring the original. |
