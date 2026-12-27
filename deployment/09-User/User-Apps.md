# User application inventory

**09-User · Windows 11 Pro PL · 20 December 2026**

The standard account had 87 main package registrations. Windows marked 45 as removable and 43 of those also appeared in the machine provisioning list. I verified the 45 names and versions twice, first in the signed-in profile and again from Administrator by targeting the same account. Both lists matched.

## How to use this list

- Revo runs under Administrator. Confirm the target profile before you remove an app. To remove an app only for `User`, use **Ustawienia → Aplikacje → Zainstalowane aplikacje** while signed into that account when the app allows this.
- Provisioning controls what new profiles receive. A removal for one account can leave the package provisioned. The copy in the VM at `C:\Users\Administrator\Downloads\User-Apps.txt` includes the provisioning flag and the remaining protected or framework records.
- A removable registration can be a placeholder, codec, dependency or Windows component. Treat this as an inventory. For example, `Microsoft.MicrosoftEdge.Stable` was registered and provisioned, while the usual Edge browser executable was absent. `Microsoft.WidgetsPlatformRuntime` was registered for `User` and absent from the provisioning list.
- No main package name containing `Copilot` appeared in the signed-in inventory. No apps were removed during this check.

## Desktop applications

| Scope | Application | Version |
|---|---|---|
| User | Epic Games Launcher | 0.139.0 |
| Machine | Google Chrome | 159.0.8154.113 |
| Machine | HWiNFO 64 | 8.60 |
| Machine | Logitech G HUB | 2026.8.1050085 |
| Machine | Microsoft Visual C++ v14 Redistributable (x64) | 14.52.37025.0 |
| Machine | Microsoft Visual C++ v14 Redistributable (x86) | 14.52.37025.0 |
| Machine | Steam | 2.10.91.91 |
| Verified separately by file path | Riot Client | Version unverified |

The desktop list covers per-user uninstall records and visible machine entries, excluding hidden child components. The Riot executable was present at `C:\Riot Games\Riot Client\RiotClientServices.exe`. Portable programs and launcher-managed content may have no uninstall record.

## Removable main package registrations

| Windows package ID | Version |
|---|---|
| `Clipchamp.Clipchamp` | 4.5.10920.0 |
| `Microsoft.ApplicationCompatibilityEnhancements` | 1.2511.9.0 |
| `Microsoft.AV1VideoExtension` | 2.0.7.0 |
| `Microsoft.AVCEncoderVideoExtension` | 1.1.23.0 |
| `Microsoft.BingNews` | 1.0.2.0 |
| `Microsoft.BingSearch` | 1.1.43.0 |
| `Microsoft.BingWeather` | 3.2.11.0 |
| `Microsoft.GamingApp` | 2605.900.13.0 |
| `Microsoft.HEIFImageExtension` | 1.2.36.0 |
| `Microsoft.HEVCVideoExtension` | 2.4.45.0 |
| `Microsoft.MicrosoftEdge.Stable` | 152.0.4191.66 |
| `Microsoft.MicrosoftOfficeHub` | 19.2506.56051.0 |
| `Microsoft.MicrosoftSolitaireCollection` | 4.25.4290.0 |
| `Microsoft.MicrosoftStickyNotes` | 4.0.6105.0 |
| `Microsoft.MPEG2VideoExtension` | 1.2.13.0 |
| `Microsoft.OutlookForWindows` | 1.0.0.0 |
| `Microsoft.PowerAutomateDesktop` | 1.0.2046.0 |
| `Microsoft.RawImageExtension` | 2.5.24.0 |
| `Microsoft.ScreenSketch` | 11.2307.64.0 |
| `Microsoft.StartExperiencesApp` | 1.380.0.0 |
| `Microsoft.StorePurchaseApp` | 22509.1400.2.0 |
| `Microsoft.Todos` | 0.176.7601.0 |
| `Microsoft.VP9VideoExtensions` | 1.2.20.0 |
| `Microsoft.WebMediaExtensions` | 2.1.38.0 |
| `Microsoft.WebpImageExtension` | 1.2.14.0 |
| `Microsoft.WidgetsPlatformRuntime` | 1.6.23.0 |
| `Microsoft.Windows.DevHome` | 0.0.0.0 |
| `Microsoft.Windows.Photos` | 24.24070.23002.0 |
| `Microsoft.WindowsAlarms` | 1.1.85.0 |
| `Microsoft.WindowsCalculator` | 11.2502.2.0 |
| `Microsoft.WindowsCamera` | 2025.2510.2.0 |
| `Microsoft.WindowsFeedbackHub` | 2.2607.201.0 |
| `Microsoft.WindowsNotepad` | 11.2605.34.0 |
| `Microsoft.WindowsSoundRecorder` | 1.1.86.0 |
| `Microsoft.WindowsStore` | 22506.1400.2.0 |
| `Microsoft.WindowsTerminal` | 1.24.11911.0 |
| `Microsoft.Xbox.TCUI` | 1.23.28005.0 |
| `Microsoft.XboxIdentityProvider` | 12.130.2510.6003 |
| `Microsoft.XboxSpeechToTextOverlay` | 1.123.11001.0 |
| `Microsoft.YourPhone` | 0.26062.148.0 |
| `Microsoft.ZuneMusic` | 11.2512.10.0 |
| `MicrosoftCorporationII.QuickAssist` | 2.0.56.0 |
| `MicrosoftWindows.Client.WebExperience` | 526.17301.80.9 |
| `MicrosoftWindows.CrossDevice` | 0.26062.105.0 |
| `MSTeams` | 26334.1703.5459.7547 |

## Refresh the list

Run the following read-only commands in Windows PowerShell while signed in as **User**.

```powershell
Get-AppxPackage -PackageTypeFilter Main |
    Where-Object { -not $_.NonRemovable -and -not $_.IsFramework } |
    Sort-Object Name |
    Select-Object Name, Version

Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
                 'HKCU:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
    Where-Object DisplayName |
    Sort-Object DisplayName -Unique |
    Select-Object DisplayName, DisplayVersion
```
