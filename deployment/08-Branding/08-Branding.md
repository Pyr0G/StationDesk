# 08-Branding

Use local artwork that you have permission to display. The source distribution leaves the desktop and lock-screen pictures to the operator. Supply flattened PNGs as `Base\Desktop.png` and `Base\LockScreen.png` in the protected branding folder for Restore.

## Change one station at an event

1. Sign the player out and sign in as an administrator on the target PC. Open `C:\ProgramData\Branding` in File Explorer. Paste the path in the address bar if ProgramData is hidden.
2. Right-click `Change.cmd` and choose **Uruchom jako administrator**.
3. Pick the **desktop** first and the **lock screen** second. Pick the same file twice if the artwork is shared. Cancel either dialog to leave the existing pair intact.
4. Sign in as `User`. Verify that the desktop advertises this PC and the product, configuration and price are readable at native resolution. Press **Win+L** and check the screen with the clock visible.
5. If the logo is missing from the lock screen, use the desktop for promotion until the lock-screen test passes. Keep that station on the checklist for follow-up.

Use flattened landscape JPG or PNG files up to 64 MiB per file, 8192 pixels on either side and 36 megapixels. Match the monitor's aspect ratio. Keep essential text away from the top-center clock, the taskbar and the edges. Windows fills the screen and may crop the picture.

## Restore or refresh

| Tool in `C:\ProgramData\Branding` | Purpose |
| --- | --- |
| `Restore.cmd` | Run as administrator to select the original pair. Sign in again on other accounts. |
| `Refresh.cmd` | Run in the affected user's session to refresh the desktop. This does not fix a missing lock-screen logo. |
| `Readme.md` | Contains the offline instructions available on each PC. |

The station keeps its own copies. You can disconnect the source drive or share after the command finishes. Leave `Base` and `Active` intact. Keep the two original PNG files in `Base`. The two Windows display files are a desktop bitmap and a separately named lock JPEG. Older station JPEGs can remain on disk after changes.

### Apply a pair by path

Run in elevated Windows PowerShell on the target PC. Substitute the actual local paths for this station.

```powershell
& 'C:\ProgramData\Branding\Set-StationBranding.ps1' -DesktopPath 'C:\Event\PC01\Desktop.jpg' -LockPath 'C:\Event\PC01\Lock.png'
```

## Check a new station

Sign in as the player, check the desktop and lock Windows. Verify the pictures on the actual display. Check a second sign-in and exercise Restore on a spare station before the event.

## Browser checks

1. Complete Chrome first-run prompts as the player. Close Chrome completely.
2. Launch Chrome from the taskbar and test **Alt+Home**. Both actions should open the configured event home page. The default is https://example.org/.
3. Review managed settings in Chrome at `chrome://policy`. If machine policies are ignored, verify the player profile settings directly.
4. Sign out and clear any saved sessions before handover. Keep account and payment information off the station.

## Lock-screen follow-up

Retest after Windows setup and activation on a pilot PC. Windows 11 Pro has limitations on enforced lock-screen pictures. The tests do not establish whether Audit Mode, activation or another setting caused the blank background. The device image path is a local registry setting. Treat it as unverified until the live screen shows the logo. See [Microsoft background settings](https://learn.microsoft.com/en-us/windows/configuration/background/) and [Personalization CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/personalization-csp).

In the normal player session, check the selected JPEG and the sign-in log.

```powershell
$key = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'
$picture = Get-ItemPropertyValue -Path $key -Name LockScreenImagePath
Get-Item -LiteralPath $picture | Select-Object FullName, Length
Get-Content -LiteralPath "$env:LOCALAPPDATA\StationBranding.log"
```

The log records the selected path. Confirm the result with **Win+L**. The account sign-in prompt has a separate background setting. Keep the desktop as the primary advertising surface until the lock screen passes.
