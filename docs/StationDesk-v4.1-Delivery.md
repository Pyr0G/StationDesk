# StationDesk 4.1 · Verification matrix

Use these checks for the exact Server, Client and image under review. Each row describes a task. No row implies a pass. The [acceptance criteria](StationDesk-v4-Acceptance.md) and [test definitions](StationDesk-v4-Tests.json) provide the matching IDs.

1. Confirm the [release identifiers](README.md), station label and target hardware before a pilot.
2. Start a new record for every candidate. Test one seat first and verify room-wide behavior on two distinct seats before expanding.
3. Attach evidence locally. Leave untested cases open. The release owner decides whether to proceed under R09.

**Control** identifies an application action. **Local step** requires someone at the station. **Pilot** requires an observation on the intended hardware. **Build** covers preparation or package validation. **Decision** belongs to the organizer. Resolve **Blocked** items before release.

## Requirements

| ID | Requirement | Work | Implementation and evidence to collect |
|---|---|---|---|
| T01 | Confirm the event sign-in model | Decision | Ask the organizer which Steam sign-in model is authorized. Choose individual, Event, Flexible or mixed sign-in by PC. Verify access, keep assignments off the image and clear sessions at handover. |
| T02 | Map the ten existing Steam accounts | Control | In Games → Play and sign-in, choose a mode for all seats or choose by PC. Event requires the assigned account. Flexible also allows a personal account outside the ten-account list. Player allows individual sign-in. PC-11 through PC-15 use player accounts. Review the list, digest and recipients before publishing. |
| T03 | First sign-in and recovery rehearsal | Local step | Complete sign-in on the player desktop. Verify the sign-out alert on an assigned PC, an account switch, recovery, removal of remembered player sessions and two full power cycles. |
| P01 | Collect clean game content on PC-01 | Build | The source preflight checks every byte of the three games, their manifest pins and the allowed destinations. Repeat collection if the approved files change. |
| P02 | Build and deploy one complete Windows image | Build | New-Windows18 assembles one image. Test-Windows18 remounts it. The deployment kit compares the image and game files before completion. A clean target is still required. |
| P03 | CS2 recognized by Steam | Pilot | Games shows Steam registration, pending updates and the Valve build. On a clean deployment test discovery, file verification and the menu. |
| P04 | Fortnite recognized by Epic Games | Local step | Games reads Epic registration and local files. Record launcher detection, repair and downloaded MiB. A full reinstall fails preload. |
| P05 | VALORANT recognized by Riot Client | Local step | Games reads Riot installation records and release data. Confirm recognition in Riot and repeat after restarting the PC. |
| P06 | Vanguard and local VALORANT launch | Local step | The image excludes previous Vanguard state. Let Riot provision it locally. Verify service, driver, restart, standard User launch and entry. |
| P07 | Repeat the update cycle for all three titles | Pilot | Use Games → Rehearsal to record each title, method, download, elapsed time and relaunch after reboot. Missing patch opportunities stay blocked. |
| C01 | Review the sanitized CS2 preset | Build | Use the [current event preset](../management/Presets/CS2/README.md) with 153 commands, 19 binds and 13 quality fields. Confirm right-handed play, jump on both Space and wheel down, previous weapon on wheel up and unchanged defaults for all other keys outside the 19 binds. |
| C02 | Apply the approved preset on a fresh deployment | Control | Default event.cfg and autoexec ship with the image. After the correct profile exists, StationDesk merges approved video fields while CS2 is closed. Review custom files and conflicts. |
| C03 | Check actual CS2 defaults after restarts | Pilot | Inspect the menus and Steam Cloud after two launches and a cold start. Restore the original and confirm a second profile is untouched. |
| D01 | Hardware inventory and update candidates | Control | Servicing → Hardware shows board and device IDs, provider, driver version and errors. Search by class or issue, compare hardware groups and export the inventory. |
| D02 | Offline storage and Ethernet support | Pilot | Match the signed storage and Ethernet packages to the actual equipment. Check that WinPE and installed Windows can both access the disk. Verify a wired link locally. |
| D03 | Vendor tools for detected hardware | Local step | Approved vendor tools require the correct platform and publisher. Both apps verified AMD Adrenalin, Intel and NVIDIA packages and rejected 24 wrong-product or digest checks. The AMD chipset installer and physical installation remain untested. This build bundles no vendor installers. |
| D04 | Approved driver packages and offline fallback | Control | Build a signed-driver ZIP using the exact Windows build and device ID. Validate the package and retain a previous version. Missing-driver recovery stays under local review. |
| D05 | Dashboard driver installation | Control | Servicing distinguishes driver offers, cached INF packages and local vendor actions. A confirmed eligible pilot and a post-install rescan precede expansion. |
| W01 | Scan Windows Update by station | Control | Scan Windows Update requests a station-side scan. Review KB, revision, classification, source, device and restart information. A failed scan leaves the state unresolved. |
| W02 | Separate software, drivers and firmware | Control | Windows software and hardware offers have separate reviews. Optional, preview, feature, firmware and uncertain matches stay out of routine installation. |
| W03 | Coordinate automatic Windows driver delivery | Control | The temporary driver exclusion saves its prior state and checks for external changes before restoration. Test both policy conflict and withdrawal. |
| W04 | Dashboard Windows update jobs | Control | Review individual changes and idle recipients. Job history retains results, progress and interruptions. Reconcile with Windows and rescan before approving the next step. |
| W05 | Pilot rollout, restart control and recovery | Pilot | Qualify one station per hardware combination, test cancellation, interruption, recovery and a separate restart. Validate the driver actually in use before expanding. |
| M01 | Installation and shortcuts | Pilot | Record approval for the exact build, installation, shortcuts and a live launch for both roles under the event policy. Use the preinstalled Client on player desktops. Stop if Windows blocks a file. |
| M02 | Event prerequisites | Control | Deployment checks operator context, PowerShell, OpenSSH and key agent. Test both missing prerequisites and a valid workstation. |
| M03 | Event creation | Control | Create an event under Deployment with reserved management addresses and an optional CS2 destination. Existing event data is separate from application files. |
| M04 | Event key lifecycle | Control | Use native OpenSSH prompts for a protected key. Verify fingerprint, load, unload and reload on a disposable event. |
| M05 | Public enrollment export | Control | Export the public enrollment folder to a new location. Confirm its fingerprint and review the public files before carrying it to a station. |
| M06 | Identity review and trust | Control | Review a single identity or a folder of returned identities, compare the physical labels and approve only matching addresses and fingerprints. |
| M07 | Identity conflicts | Control | Roster checks reject a conflicting hostname, adapter, address or identity. Retest against duplicate records without altering operational trust. |
| M08 | Roster and teams | Control | The roster assigns seats 01–05 to A, 06–10 to B and 11–15 to Extra. Confirm the physical room follows the same plan. |
| M09 | Selection and confirmations | Control | Inspection is separate from recipients. Review the selected seats, confirmation and final identity checks. Test deselection, cancellation and pending batches. |
| M10 | Live station cards | Control | Overview combines session, running applications, health, timestamp and CPU trend. Compare every state, including stale data and an unreachable seat. |
| M11 | Polling controls | Control | Refresh and Auto control polling. Verify a paused reading expires after two minutes and resumed polling updates the expected station. |
| M12 | Automatic network choice | Control | New requests choose the approved operating Ethernet route first and optional Wi-Fi second. Exercise both sources while stations remain wired. |
| M13 | Network quality | Control | Monitoring reports latency and loss from three probes. Check a network that permits SSH but blocks ICMP and review the Windows route. |
| M14 | Safe connection retry | Control | Only eligible reads may try another approved route. Disconnected actions keep their uncertain outcome for operator reconciliation. |
| M15 | Wi-Fi reservation changes | Control | Edit the reservation in Deployment. Repeat approval on the station, remove the reservation and verify the previous route closes. |
| M16 | Match protection | Control | Default protection requires recent idle permission. Play, stale contact and changed identities invalidate guarded work. Treat SSH and SFTP as privileged access. |
| M17 | Organizer announcements | Pilot | Review selected recipients, then test Polish text on consenting test stations. Verify visibility and confirm the message body is absent from exported activity. |
| M18 | Timed break | Pilot | Confirm protection refuses the break. Verify visible countdown, dismissal and automatic return at the player console. |
| M19 | Administrator PowerShell | Control | Launch a separate administrative SSH console for one trusted station. Compare host and account before running any administrative command. |
| M20 | SFTP transfers | Control | Open a separate SFTP session. Verify the destination and round-trip digest independently. Keep event keys outside transfers. |
| M21 | Remote Desktop | Pilot | Review the certificate retrieved over authenticated SSH before opening Remote Desktop. Confirm NLA and the console session after disconnection. |
| M22 | Remote restart | Pilot | A restart requires an idle target and explicit confirmation. Save work and check the new boot time and delayed SSH after a real restart. |
| M23 | Remote shutdown | Pilot | Test cancellation and separate typed shutdown confirmation. Power on locally and verify the correct physical seat returns. |
| M24 | Remote Steam and Downloads | Control | Games requests Steam or Downloads in the User session. Check what actually appears on the desktop. |
| M25 | Remote CS2 launch | Control | The CS2 request rechecks account, map, game state and the approved package before launching as User. Test wrong and matching accounts. |
| M26 | CS2 server Join | Control | Join requires the current destination at approval and execution. Missing or changed addresses block the request. Observe actual arrival in the test server. |
| M27 | Fleet game update review | Control | Games → Updates records per-seat registration, update status and check times. Epic and Riot may require action in the launcher. |
| M28 | CS2 package creation | Control | Build the reviewed full CS2 package from the approved folder. Confirm unsupported commands and invalid quality settings are refused. |
| M29 | Remote CS2 preset operations | Control | Apply, reset or restore the installed preset on idle recipients. Review the file, previous state and per-seat result after each change. |
| M30 | Fleet readiness | Control | Run event readiness, inspect an individual result and check expiry after ten minutes. Compare the roster with physical labels separately. |
| M31 | Seat retirement | Control | Close sessions and withdraw locally before retiring the matching roster entry. Test with disposable trust records. |
| M32 | Archive and resume | Control | With the event closed and key unloaded, archive and restore a test event. Confirm the fingerprint and protect the private archive. |
| U01 | Standard desktop and UAC | Control | Standard User sees player tools. Administrator tools requests UAC separately. Check cancellation and the actual account selected by Windows. |
| U02 | Player verification | Control | Verify player compares User, automatic sign-in and expected local policy. Inspect membership and confirm the player cannot perform administrator tasks. |
| U03 | Full shutdown and automatic sign-in | Pilot | Use full shutdown only on a saved test station. Confirm a responsive standard desktop and the intended automatic sign-in after two power cycles. |
| U04 | Chrome Home and startup | Control | Check Home and startup independently. Use supported Chrome settings if repair conflicts with an existing policy. Verify both after a full browser exit. |
| U05 | Steam launch and startup | Control | The startup helper checks for Steam already running. Review the single startup path and enable or remove startup, then count launches on the next boot. |
| U06 | Local CS2 launch | Control | Local CS2 launch uses the same seat and preset checks as remote launch. Confirm the player reaches the menu and the dashboard detects play. |
| U07 | Local Epic and Riot launchers | Local step | Open the Epic or Riot launcher at the physical station. Sign in there and remove player sessions after use. |
| U08 | Update preparation | Local step | Prepare updates opens supported launcher controls. Check the actual queues and take over where the launcher requires a decision. |
| U09 | One-hour maintenance | Control | Keep the Client open during maintenance. Verify the immediate and ten-minute cycles, manual stop, stop on play and one-hour expiry. |
| U10 | Apply CS2 video | Control | Close CS2 and apply video to the active Steam profile. Check the approved fields while preserving display, refresh, device and resolution values. |
| U11 | Restore CS2 video | Control | Restore the active profile backup and verify manual edits, switched accounts and a different player’s settings are protected. |
| A01 | Machine-wide installation | Control | Machine-wide setup includes a verified file tree, shortcuts, upgrade and rollback. Validate both installed roles and the compatible maintenance files physically. |
| A02 | Physical console restriction | Control | Station setup checks local console identity and elevation. Verify SSH and RDP cannot authorize physical enrollment. |
| A03 | Finish Windows setup | Control | Finish Windows setup removes the recognized deployment answer file. Check refusal of unexpected content and inspect the resulting system. |
| A04 | User notifications | Control | Read, silence and restore only the User notification setting. Confirm UAC, the administrator profile and organizer messages still work. |
| A05 | Review enrollment media | Control | Inspect enrollment media and the wired adapter. Compare the full event fingerprint and reserved addresses against a trusted physical record. |
| A06 | Guided enrollment | Control | Set up, enroll and verify combines setup, policy, SSH, RDP and public identity export. An interrupted export can be retried on the enrolled identity. |
| A07 | SSH access checks | Pilot | Check the enrolled wired address from both approved sources. Test denial from an unapproved source before relying on remote control. |
| A08 | Delayed SSH startup repair | Control | Check delayed SSH startup and repair it locally if authorized. Repeat after two cold boots on real wired hardware. |
| A09 | RDP controls | Control | Local controls inspect, disable and re-enable event RDP. Confirm the network rules, NLA and certificate using a disposable enrollment. |
| A10 | Public identity re-export | Control | Verify and export reuses the enrolled public identity. Compare fingerprints, including an export failure followed by a retry. |
| A11 | Management Wi-Fi approval | Control | An administrator separately approves the secondary management address on the physical station. Close sessions before changing it and retest. |
| A12 | CS2 preset import | Control | Local preset import requires a reviewed folder and independent digest. Test a changed file before applying the package. |
| A13 | Local CS2 preset operations | Control | Apply, reset and restore event.cfg with play stopped. Verify the original file or absence, including a different player profile. |
| A14 | Default CS2 preset | Control | Enable or remove the managed default. Protect existing custom autoexec files. Check the actual in-game result after restarting CS2. |
| A15 | Withdrawal | Pilot | Close remote sessions, withdraw access and verify policy restoration locally. Check both management paths are closed before dashboard retirement. |
| S01 | Desktop interface and preview | Control | The dashboard and elevated Client have eight pages. Standard User has seven. Preview isolates sample data. Review both sizes and all subviews in Gallery. |
| S02 | Package integrity | Control | Check the approved receipt and both ZIPs, payloads and manifests. Exercise installer refusal and repair on separate damaged copies. |
| S03 | System readings | Control | Compare CPU, free memory, storage, session and uptime on the dashboard and station with Windows readings at the same time. |
| S04 | Display and graphics | Pilot | Read the active display, graphics model and driver. Compare load and temperature where supported. Intel Arc does not qualify the NVIDIA path. |
| S05 | CPU temperature input | Local step | Use a supported temperature provider or recent CSV. Compare the source and station reading. A missing or expired value stays unavailable. |
| S06 | Game frame measurements | Pilot | Cache the approved capture tool and start a bounded capture. Compare FPS and mean and p99 frame times during actual play. Verify stale samples expire. |
| S07 | In-app alerts | Control | Check memory, disk, temperature, frame time, sign-in and network warnings. Verify stale readings cannot mask an offline station. |
| S08 | Charts and measurement export | Control | Monitoring shows the rolling chart and exports up to 240 samples with UTC times. Reopen the event and compare the selected station’s recent history. |
| S09 | Game and launcher detection | Control | Check the file, process, service and registration states for the three launchers, games and Vanguard. Verify each on a clean target. |
| S10 | Steam account signal | Control | Compare fresh readings for Steam closed, signed out, account changed and unknown. Check the expected profile only on assigned seats. Verify the online state and access inside Steam before play. |
| S11 | Version and update checks | Control | An explicit online check compares CS2 with Valve. Check Epic and Riot queues locally. For other games use the launcher status and confirm downloads, prompts, updates and restarts in that launcher. |
| S12 | Hardware diagnostics | Control | Review CPU, memory, volume health, hardware issues and active display against Device Manager and Windows diagnostics. |
| S13 | Windows readiness | Control | Check build, image marker, boot security, TPM, Windows RE, UAC, Chrome and restart state. Rerun privileged checks in the proper mode. |
| S14 | Network and service diagnostics | Control | Inspect wired link, identity, SSH startup, RDP, scheduler, firewall and policy. Compare the local and remote results. |
| S15 | Event log summaries | Control | Review Windows critical events and OpenSSH errors over the last day. Compare with Event Viewer and note unreadable logs. |
| S16 | Diagnostics export | Control | Export readiness on each side. Check UTC timestamps, seat, reading age, image marker and the separate installed Client manifest digest. |
| S17 | Activity records | Control | Activity records outcomes locally and exports CSV. Check successful, refused and failed jobs. Review logs for message and account redaction. |
| S18 | In-app reference guides | Control | F1 opens six offline topics in the same window family. Test search, clearing, keyboard access and return to the active page. |
| G01 | New client inside the deployment image | Build | The image stages the verified Client, one Steam startup, shortcuts, preset and compatible maintenance dependencies. Confirm the marker after deployment. |
| G02 | Edit the CS2 endpoint on an existing event | Control | Deployment → Save CS2 server edits or clears the existing destination. Check stale approvals, older clients and the server actually joined. |
| G03 | Assign and validate one Steam account per seat | Control | Keep a reviewed map separate from the image. Verify an assigned seat and a player seat at the same time. Check tamper refusal, a changed account, a closed launcher, explicit logout and stale data. |
| G04 | Automatic recovery after Steam sign-out | Decision | Confirm whether the organizer accepts assisted recovery after sign-out. Reopen Steam if needed and complete sign-in and Steam Guard manually at the station. Verify the alert clears after the next fresh reading. |
| G05 | Unattended patching of all games | Decision | Record which games may update through official launchers and who handles prompts and restarts. Confirm which steps require local intervention. Verify each permitted update and the next successful launch. |
| G06 | Publish a new preset to all PCs from the dashboard | Control | Preview and publish a new preset to idle recipients. Recheck the approved digest, per-seat commit, interruption recovery and rollback. |
| G07 | Remote per-account video and default changes | Control | Request the managed default or active-profile video changes over the authenticated link. Verify profile changes, play and custom files interrupt edits. |
| G08 | Automatic configuration of an existing Chrome profile | Control | Repair uses temporary User Chrome policies when supported. Existing external policy takes precedence. Check restoration and record manual remediation. |
| G09 | Automatic sensor installation and capture | Local step | Supply and verify a supported PresentMon package before testing transfer, timed capture and stop. CPU sensors require a supported local provider. Document any missing provider or accepted alternative. |
| G10 | Seamless transfer of open sessions between networks | Decision | Confirm that the organizer accepts explicit reconnection after a network change. Verify the new route and the last result before reopening SSH, a file transfer or Remote Desktop. Never blindly repeat a command. |
| G11 | Unattended enrollment and trust | Decision | Record the organizer’s decision on in-person trust confirmation. Check each label, wired adapter and displayed fingerprint before approving trust. Test changed keys and replacements. |
| G12 | Persistent desktop wallpaper from the dashboard | Control | Preview the picture and recipients, publish, verify the User refresh and restore the previous desktop. Check persistence after a cold start with Server offline. |
| R01 | Reconcile and freeze sources | Build | Compare the source snapshot, two archive digests, app manifests, approved preset and independent game and seat-list pins. Keep the receipt separately. |
| R02 | Protect source and destination | Build | Preserve the previous image, media and station. Test refusal of ambiguous targets, existing layouts, insufficient space, changed input and wrong hashes. |
| R03 | Verify the sealed image | Build | Check the saved image, remount read-only, verify game files, Client, startup, privacy and the offline receipt. Inspect an applied clean target separately. |
| R04 | Verify release media | Build | Verify the independent WinPE manifest and read back all files on the deployment drive against their hashes. Boot the native key with Secure Boot enabled. A file comparison alone cannot establish bootability. |
| R05 | Qualify the hardware | Pilot | Deploy to an explicitly authorized blank target for every hardware family. Complete account, UAC, boot, recovery, driver and peripheral checks. |
| R06 | Test two isolated seats | Pilot | Test both teams, protected seats, changed identity, lost contact and stale approval. Confirm actual recipients and inspect interruptions for duplicate actions. |
| R07 | Prove recovery | Pilot | On disposable identities test a failed update, driver recovery, preset restoration, replacement, withdrawal, retirement and archive restoration. |
| R08 | Rehearse the full roster | Pilot | Run ten seats and all planned extras. Measure deployment time and network load. Compare every physical label, actual game entry and Join. |
| R09 | Record the go or hold decision | Decision | The release owner reviews the exact build, Windows approval, physical tests, changes, defects, backup media and teardown rehearsal before deciding. The organizer’s five scope decisions leave R09 open. |
