# 09 · Standard player account

**Reference checkpoint** · Windows 11 Pro PL · 20 December 2026

The powered-off VirtualBox snapshot `09-User` preserves the configured local **User** profile before the operator's app cleanup. The main VM restarted in Audit Mode. Revo Portable and the operator's app inventory were added only after the snapshot. No game downloads, anti-cheat installation or online game sign-ins were part of this test.

## Reference profile

| Area | Observed result |
|---|---|
| Account | Local standard `User`, blank password, no membership in Administrators. Console-only restriction for blank passwords left in place. |
| Desktop | Branded wallpaper, dark theme, centered taskbar, no desktop icons. Quick access includes Downloads, Screenshots, Users and Recycle Bin. |
| Input and games | Enhanced pointer precision off. Game Mode on. |
| Chrome | The profile was configured for Chrome web links, Google search, managed startup and Home. Recheck defaults after deployment. |
| G HUB | Startup entry present, agent and tray running. Settings database writable by the standard account. Verify a physical Logitech mouse, DPI and profile persistence on the first PC. |
| Launchers | Steam, Epic Games Launcher and Riot Client were opened in the profile. No game launcher process was present at the final User check. Riot requested elevation during its earlier launch. Test an actual game and its anti-cheat on hardware before the event. |

## Privacy

I compared O&O ShutUp10's export from the standard account against the supplied 341-setting profile. The initial result was 283 matches across 335 shared IDs, with six absent IDs and four additional IDs. Reimporting the original configuration while signed in as User reported no changes. The two exports had identical SHA-256 digests.

I then checked the same policy paths under Administrator and the machine. With User signed out I filled only absent values in that profile. I left existing user values, account memberships and machine policies unchanged.

| Area | Added | Verified after writing |
|---|---:|---:|
| Cloud Content, including third-party Spotlight suggestions and use of diagnostic data for personalization | 2 | 2 / 2 |
| Search box and personalized website recommendations | 2 | 2 / 2 |
| Meet Now | 1 | 1 / 1 |
| Edge policies already present at machine level | 45 | 48 / 48 |
| **Total** | **50** | **53 / 53** |

The separate registry sample covered 16 current-user and 21 machine values, including clipboard, activity, search, capture, microphone and AI settings. These sample counts overlap with the policy comparison. Registry presence does not establish support for every policy on this Windows edition.

## Privacy after deployment

The first O&O export after generalization matched **329 of 335 shared IDs** and **336 of 339** entries in the post-update baseline. All 16 current-user and 21 machine checks still passed. Reimporting the original profile as User on the clone reported no changes.

| IDs | Observation |
|---|---|
| `C106` | Copilot removal was flagged differently. There was no matching main Copilot package in User's inventory, either before or after deployment. |
| `P033` | App diagnostics changed in the deployed export. User's consent value was already `Deny` before the second import. After the cold boot, the User value remained `Deny` while the machine-level `appDiagnostics` value read `Allow`. Reapply the machine setting in the administrative deployment step and verify both scopes. |
| `W001` | The peer-to-peer update toggle differed. The machine had `DODownloadMode=0`. |
| `E013`, `E014`, `E131` | Edge background and redirection flags differed in the post-update reference too. |
| `E123`, `E124`, `E128`, `E223`, `E224`, `E228` | The installed tool omitted these six source IDs. |
| `E116`, `E117`, `E216`, `E217` | Four additional Edge IDs appeared in this version. |

For a repeat check, sign into the intended profile and run O&O as that user. Use **Plik → Eksportuj ustawienia**. Compare ID and sign, ignoring comments and order. Review machine settings from an administrator session separately. The import summary alone missed differences here.

## Offline deployment test

I created one linked clone from the powered-off checkpoint and verified all network adapters were disabled. I ran Sysprep with `/generalize /oobe /shutdown` and the separate `09-User.xml` answer file on that clone alone. The Windows preparation screen stalled during a restart and required a VirtualBox reset. Windows continued, displayed its license terms, and reached the branded desktop without a password prompt after acceptance. The test required operator intervention.

| Check | Result |
|---|---|
| Setup | `IMAGE_STATE_COMPLETE`. The Polish first-run screens worked offline. |
| First sign-in | `C:\Users\User`, standard account, automatic sign-in enabled, the AutoLogonCount registry value read 9,999. |
| Administrative access | Only User was enabled. The answer file creates no maintenance administrator. |
| Browser | Actual HTTP and HTTPS links both opened Chrome despite a legacy HTTP record mentioning Edge. Managed startup URL persisted. Chrome prompted for the search engine again. I selected Google on the clone. A second HTTPS link also opened Chrome after a cold boot even though both legacy records then mentioned Edge. The site and cookie banner could not be tested offline. |
| Epic | The pinned shortcut resolved to the existing `C:\Users\User\AppData\Local\Epic Games\Launcher\EpicGamesLauncher.exe`. An earlier test used the wrong folder. |
| Login programs | G HUB agent, tray and updater were running after initialization. Steam, Epic and Riot were absent from the process check. |
| Profile | Branded desktop and launcher icons appeared. Dark mode, Game Mode and disabled pointer acceleration survived. |
| Cold boot | After a clean shutdown and power-on, Windows again signed into standard User without interaction. Administrator remained disabled. The pinned Chrome, Riot and Epic targets existed and Steam was present. The 48 Edge policy values and two Cloud Content policy names were present under User. |

## Before deploying to booth PCs

1. **Provide a separate administrator with a unique password per PC.** Test maintenance access from the standard session before rollout. Keep credentials out of the generic answer file. The reference VM uses built-in Administrator for Audit Mode. This test answer file alone leaves a deployed PC without an enabled administrator.
2. Finish app cleanup on the working reference. Use **User-Apps.md** for User-specific registrations and the VM's **User-Apps.txt** for provisioning status. Review the intended account before each removal. Never assume that removing an app from Administrator also removes it from User.
3. Remove the operator's portable Revo folder and app list before capturing the final build. Save a separate checkpoint after cleanup. Keep `09-User` as a rollback point.
4. Repeat the deployment test after cleanup. Verify the app diagnostics setting at machine scope, Chrome's first-run experience, the site cookie choice, display settings, real peripherals and launcher sign-in. Test game and anti-cheat startup on a physical pilot machine.
5. Test the final deployment medium and confirm a clean first boot on the pilot. This test used a linked virtual disk. No WIM or installation ISO was produced during this stage.

## Test answer file

`09-User.xml` targets an **existing** passwordless account named `User`. It sets Polish locale and keyboard, the Central European time zone, a generated computer name and finite automatic sign-in. It contains no product key or administrator credentials. Keep this as a test example until the administrative account and first-boot checks are complete.

- [Microsoft Learn · AutoLogon and administrative access](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-shell-setup-autologon)
- [Microsoft Learn · LogonCount](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-shell-setup-autologon-logoncount)
- [O&O · Current User and Local Machine](https://manuals.oo-software.com/ooshutup10/en/docs/features/overview/)
