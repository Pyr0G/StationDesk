# 11 · Player restrictions

**Start the next build from `11-Restrictions`.** The Windows 11 Pro PL reference remains in Audit Mode. Use a disposable build copy for generalization. Keep `09-User` as the earlier recovery point. Stage 10 runs during deployment, so there is no need to enter an event password in the reference image.

## What changes for User

The selected `Standard` preset targets the local standard account `User` at `C:\Users\User`. The restrictions script makes no changes to machine policy, the Administrator profile, credentials, game files or automatic sign-in.

| Area | Behavior |
|---|---|
| Task Manager, Command Prompt and PowerShell | Available with the player's existing permissions. |
| File Explorer, Chrome and game launchers | Kept available. No restrictions on ordinary player files were added. |
| Windows Settings | Show display, advanced display, sound, volume mixer, mouse, typing and selected accessibility controls. Windows can still display navigation and search. |
| Control Panel | Request hiding 23 named items where present and restrict Add or Remove Programs. Leave mouse, keyboard, sound and vendor applets out of the block list. |
| Branding | Apply `C:\ProgramData\Branding\Active\Desktop.bmp` with Fill. Limit wallpaper, theme, color and appearance changes. Keep the existing lock screen configuration from stage 08. |
| Registry Editor | Set `DisableRegistryTools` to 2 and block both editor names in Explorer. This does not prevent scripts from changing ordinary, writable preferences. |
| Software installation | Set the user-side `AlwaysInstallElevated` policy to 0. Limit Explorer launches of `msiexec.exe`, `winget.exe`, `AppInstaller.exe`, `setup.exe` and `install.exe`. |
| Removable disks | Deny read and write for the removable disk class in the player profile. Leave USB controllers, mice, keyboards and headsets enabled. |

**The installer limit is a desktop control.** The player can still run programs with standard-user permissions. Applications with different filenames, software started by another process, portable apps and some per-user installations can still run. Do not rely on this policy to allow only approved software. An application allowlist would need separate testing with launchers, updates, anti-cheat and peripherals.

## Files already on the reference

The maintenance folder is `C:\Program Files\Station Maintenance`. Keep it writable only by trusted administrators and SYSTEM. Leave these files in place during capture.

| File | Purpose |
|---|---|
| `10-Accounts.ps1` | Existing deployment and first-boot account checks. |
| `11-Restrictions.ps1` | Preview, apply, verify or restore the player policies. |
| `Finish-Accounts.cmd` | Run the stage 10 finish step and then verify the 46 stage 11 settings. Contains no password. |
| `UserPolicy-Before.json` | Values saved automatically before the first application. Preserve this copy for rollback. Never substitute a backup from a different installation. |

## On each deployed PC

1. Apply the generalized image. Follow `10-Accounts.md` in WinPE with `10-Accounts.ps1 -WindowsDrive W:` using the actual offline Windows drive letter. Enter the event password privately. Keep the machine under operator control until the temporary credentials have been removed.
2. Finish Windows setup, set the final station name and reach the local `User` desktop. If prompted, select **User** and **Zaloguj**.
3. In the local maintenance folder, right-click **Finish-Accounts.cmd** and select **Uruchom jako administrator**. Use `.\Administrator` in the Windows credential prompt. This replaces the first-desktop command from removable media in stage 10. **Do not run this helper in Audit Mode.**
4. Check for passing account and policy results. The local wrapper has been staged for deployment. Its end-to-end check must be run after Windows setup. If either fails, withhold the PC from players. Follow the stage 10 checks for leftover Setup files and credentials.
5. Shut down completely, power on and confirm automatic sign-in as `User`. Check Administrator elevation and repeat the player tests below. Do this again if the computer name changes.

## Maintenance and recovery

Use 64-bit Windows PowerShell 5.1. On a new reference, first prepare the account, its profile and the branded wallpaper. Copy the three trusted scripts into the maintenance folder as Administrator. On this reference they are already installed. Leave `-Tools Standard` selected throughout.

### Inspect without changing policy

```powershell
Set-Location -LiteralPath 'C:\Program Files\Station Maintenance'
.\11-Restrictions.ps1 -Mode Preview -Tools Standard
.\11-Restrictions.ps1 -Mode Verify -Tools Standard
```

`Preview` lists the intended entries. `Verify` compares them with the current values. Run verification as the signed-in standard `User` or from an elevated administrator session. A pass verifies the stored settings. Check the actual desktop and devices separately.

### Apply or repair

Sign out the player and run the following in elevated Windows PowerShell. Review any existing differences first. Reapplying resets the 46 managed entries to their configured values and keeps the original backup.

```powershell
Set-Location -LiteralPath 'C:\Program Files\Station Maintenance'
.\11-Restrictions.ps1 -Mode Apply -Tools Standard
.\11-Restrictions.ps1 -Mode Verify -Tools Standard
```

### Undo this stage

Sign out the player. From elevated Windows PowerShell, restore the original settings with the matching local backup.

```powershell
Set-Location -LiteralPath 'C:\Program Files\Station Maintenance'
.\11-Restrictions.ps1 -Mode Restore -Tools Standard
```

Wait for `PASS Restore`. Restore checks the saved values directly. A subsequent `Verify` compares against the restricted configuration and will normally report differences after rollback. If a newer value conflicts with both versions, inspect it before proceeding. Never delete the backup to clear an error. Restart Windows after either apply or restore to retest the session and removable disks.

To change the artwork without relaxing the policy, use the stage 08 administrator process to replace the active picture at the same path. Sign the player out and back in, then check the desktop and lock screen separately.

## Verification record

### Reference VM

| Test | Result |
|---|---|
| Apply, restore, reapply and verify | All 46 settings passed. The sampled Administrator policies remained unchanged. No temporary profile mount remained. |
| Non-elevated player session | The signed-in local `User` passed all 46 checks. Task Manager, Command Prompt and PowerShell opened. |
| Desktop and policies | The branded desktop appeared. The background settings link did not open personalization. Windows refused write access to the active bitmap, `10-Accounts.ps1`, `Finish-Accounts.cmd` and the sampled Explorer, System and removable disk policy keys. |
| Installer and Registry Editor | Windows displayed its restrictions message when launching `msiexec.exe /?` and `regedit.exe` from Run. No installation was attempted. |
| Player controls | Display, advanced display, Windows mouse settings, and classic mouse and keyboard properties opened. Control Panel showed a reduced list of 15 items on this VM. |
| Applications | Steam, Epic, Riot and Chrome executables were present. The G HUB agent was running and the player settings database was writable. The games were not launched. |
| Cleanup | The temporary Revo Portable folder and `User-Apps.txt` were removed from the Administrator Downloads folder. The test disc was ejected before the powered-off checkpoint. |

### Required pilot on a physical station

- [ ] Run the complete deployment and local finish procedure. Verify exactly the two intended enabled accounts and a cold boot to `User`. Confirm that elevation requires the event password.
- [ ] Verify restrictions again after generalization, final drivers and launcher updates. Check that the Administrator desktop retains its maintenance controls.
- [ ] Connect a test flash drive. Verify that `User` cannot read or write it, and that an operator can still maintain the PC. Test the actual external SSD enclosure separately. Fixed disks, phones and other device classes may behave differently.
- [ ] Test G HUB DPI changes, keyboard controls, microphone, headset, volume mixer and the NVIDIA Control Panel. Set native resolution and the intended refresh rate, then verify both in Windows and on the monitor. On the tested build, `ms-settings:advanceddisplay` opened this page. The virtual adapter could not validate the physical modes.
- [ ] After activation, test wallpaper and theme protection again. Check the lock screen separately. Verify that an administrator can replace the event artwork.
- [ ] Start the launchers and installed games as `User`. Check game updates, anti-cheat, controlled CS2 configuration access and closing a hung game with Task Manager. Perform installations needing elevation during maintenance.

## Microsoft references

- [Explorer launch restrictions](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-shellcommandpromptregedittools)
- [Settings page visibility](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-settings)
- [Removable storage policies](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-removablestorage)
