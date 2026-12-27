# Station artwork

## Change the pictures on one PC

1. Sign in as an administrator. Keep the player signed out during the change.
2. In `C:\ProgramData\Branding`, right-click `Change.cmd` and choose **Uruchom jako administrator**.
3. Choose the **desktop** first and the **lock screen** second. Use ordinary landscape JPG or PNG files. You can pick the same picture twice. Cancel either dialog to keep the current pair.
4. Sign in to `User`. Wait for the refresh, check the desktop and press **Win+L** to check the lock screen. If the account was already open, sign out and back in.

## Restore or refresh

- Run `Restore.cmd` as administrator to restore the two base pictures on this PC. Sign in again on other accounts.
- Run `Refresh.cmd` as the signed-in user to reapply the active pair immediately. The automatic sign-in log is `%LOCALAPPDATA%\StationBranding.log`.
- Leave `Base` and `Active` intact. Keep your own desktop and lock originals in `Base\Desktop.png` and `Base\LockScreen.png`. Uploaded artwork is required only during selection.

## Prepare the artwork

Aim for the monitor's native aspect ratio. Windows fills the screen and may crop edges. Keep the product and pricing away from the taskbar, the lock-screen clock and the screen edges. Use flattened RGB JPG or PNG images up to 64 MiB, 8192 pixels per side and 36 megapixels.

## Apply a pair by path

Run from an elevated Windows PowerShell console on the target PC.

```powershell
& 'C:\ProgramData\Branding\Set-StationBranding.ps1' -DesktopPath 'C:\Event\Desktop.jpg' -LockPath 'C:\Event\Lock.png'
```

This changes the pictures on this PC only. The Chrome Home button stays configured separately.
