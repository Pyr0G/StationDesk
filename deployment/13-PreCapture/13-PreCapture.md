# 13-PreCapture

**Stage 13 · Windows 11 Pro PL 26H2 · Build 26300.10251 · 20 December 2026**

The reference is a reusable Audit Mode checkpoint. Use a disposable copy for the generalization rehearsal. Stage 13 does not capture an image, enter an event password or enroll a station.

## Changes since 12-Management

- The active plan now sets automatic idle sleep to **Never** on AC and battery. Previous values were 15 and 10 minutes. Display timeouts were already Never. Both power overlays remained Best performance. A battery-powered station can drain while idle.
- Removed the verified 217,432,400-byte Epic Games Launcher setup file from the player's temporary folder. Kept the installed launcher and its profile.
- Removed the build account's 804-byte PowerShell command history from the reusable image without reading its contents. No Windows event logs were cleared.
- Preserved the original Windows Store provisioning, applications, player restrictions and maintenance scripts. Automatic Store downloads stay paused for image preparation. Keep the reference offline.

## Checkpoint record

| Check | Result |
| --- | --- |
| Source | `12-Management` |
| Destination | `13-PreCapture` |
| Isolated linked clone | 109 checks passed after cleanup. No unresolved review results. |
| Reference | 109 checks passed after a full shutdown and cold start. Zero outstanding review results. |
| Power state at checkpoint | Shut down in Audit Mode. Virtual Ethernet cable disconnected and optical drive empty. |

## Audit findings

| Area | Evidence and limits |
| --- | --- |
| Profiles and elevation | Local standard `User` and the built-in Administrator. No extra ordinary profiles. Blank passwords restricted to console use. UAC and secure desktop enabled. The stage 11 verifier matched all 46 player restrictions. |
| Desktop and software | Verified base and active artwork, lock-screen file references, Chrome, Steam, Riot, Epic, G HUB, HWiNFO64 and the x86/x64 VC++ runtimes. Verified Chrome, Riot and Epic shortcut targets. The Epic link is profile-relative. Check Steam's visible pin and the lock screen in the player session on hardware. |
| Autostart and gaming | G HUB has a player Run entry. No Steam, Epic, Riot or OneDrive player Run entry. The Administrator Steam entry had startup approval byte 03 and no running Steam process. Game Mode and windowed game optimizations on for User. Capture, background recording and pointer acceleration off. |
| Security | Defender antivirus, real-time monitoring, behavior monitoring and tamper protection enabled. All three firewall profiles enabled. RDP denied. Machine policy disables solicited assistance even though the local preference is on. |
| Management | All eight maintenance files matched the checkpoint manifest. SSH disabled and stopped, with no listener on TCP 22, event rule, host keys, event authorization or player action tasks. No event enrollment files. |
| Servicing | No reboot or pending package markers. DISM CheckHealth reported healthy. System volume reported healthy and fully decrypted. Both Edge updater tasks remain disabled. Maintain WebView2 separately. |
| Privacy and staging | No extra entries detected in the checked desktop, download and personal folders. Empty Screenshots and Captures directories are normal. Both Chrome profiles reported zero account entries. No flagged password fields in the two inspected Windows Setup files. No named SSH, game account or cloud profile markers. These checks cover known paths and metadata only. |
| Remaining hardware work | Test WinPE staging, elevation, two responsive cold starts, graphics, Steam, anti-cheat, physical peripherals, event access and withdrawal on two real PCs before expanding. |

### How to interpret the baseline

[Stage 05](../WindowsProfile/WindowsUpdate-Changes.md) predates branding and the standard account. The comparison uses 46 machine and 82 user-scope values from that checkpoint. The saved CSV includes only those settings.

- Machine matched 45 of 46. The Store auto-download policy is 2 during preparation. It was already set when this stage began.
- Administrator matched 81 of 82. The wallpaper changed at stage 08.
- User matched 70 of 82 against the earlier Administrator settings. Differences cover wallpaper, accent colors, taskbar alignment, recent items, lock-screen widgets and the explicit gaming settings. The individual player checks cover the intended gaming and privacy values.

The offline Windows Update cache reoffered **KB5143579**. The update ID and revision match the successful installation record. Windows lists the hotfix, the corresponding cumulative package is installed and the running build matches [Microsoft's KB5143579 release](https://support.microsoft.com/en-us/servicing/os/windows-11/2026/12/kb5143579-windows-11-24h2-25h2-26h2-security-update). This is an offline inventory. Recheck live updates in a controlled maintenance window before an event.

Two main packages are registered outside the provisioning list. `Microsoft.StartExperiencesApp` 1.380.0.0 and `Microsoft.WidgetsPlatformRuntime` 1.6.23.0 both reported OK. Retain them unless a disposable [Sysprep test](https://learn.microsoft.com/en-us/troubleshoot/windows-client/setup-upgrade-and-drivers/sysprep-fails-remove-or-update-store-apps) identifies a specific blocker. Avoid updating Store apps in Audit Mode.

## Repeat the audit

Use trusted read-only media containing this directory. Run **only in the isolated reference copy**, as the built-in Administrator in x64 Windows PowerShell 5.1, with the player signed out. Close the Sysprep dialog using Cancel. Keep all supporting files together.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\Test-PreCapture.ps1
```

The script verifies the maintenance file hashes before invoking the installed restriction verifier. It temporarily mounts the offline player registry hive and unloads its own mount on exit. Exit code 2 flags items for review. A failed preflight or interrupted run requires investigation. Look for an explicit `END Stage 13` summary and check the information lines. Keep diagnostic output off the image. This audit samples the configured settings. It does not rerun the earlier 341-item O&O comparison, launch the games, test interactive sign-in, or inspect personal content for sessions in every application.

To reproduce the two cleanup actions and sleep settings on a **disposable copy of 12-Management**, run the preview first. The apply script checks the VM, Audit Mode, player state, SSH, the management script hash, file paths, installer hash and original history length. Stop if anything differs. The existing stage 13 checkpoint already contains these changes.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\Set-PreCapture.ps1
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\Set-PreCapture.ps1 -Apply
```

Rerun the audit after a full restart. Do not copy deployment keys, inventory reports, guest logs or boot media into Git.

## Next stage

Clone `13-PreCapture` and rehearse generalization on that copy only. Use the [corrected external stage 10 script](../10-Accounts/10-Accounts.ps1) from WinPE for each real seat. The older account helper inside the VM still supports the finish and check operations. The [stage 12 enrollment procedure](../../management/README.md) belongs on the deployed PCs. For rollback, make a clean copy of stage 12 instead of overwriting newer work.
