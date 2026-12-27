# Windows 11 update review

**19 December 2026 · Windows 11 Pro PL 26H2 · Build 26300.9457 → 26300.10251**

Windows Update finished with no pending non-optional software updates and no restart required. Edge, OneDrive and Paint stayed removed. The O&O exports match byte for byte. None of the 128 monitored user and machine registry values changed.

## What to review before capture

The check below covers removable main packages registered to the Audit account whose names did not appear in the provisioning list for new accounts. Both reported status `Ok`.

| Package | Version | Observation |
| --- | --- | --- |
| `Microsoft.StartExperiencesApp` | 1.380.0.0 | Newly registered during this maintenance window. It appears in both installed-app views and counts as one new app. |
| `Microsoft.WidgetsPlatformRuntime` | 1.6.19.0 | Already installed before this maintenance window. Its version did not change. |

Keep both in place until you decide which features to retain. This check flags a possible [Sysprep issue documented by Microsoft](https://learn.microsoft.com/en-us/troubleshoot/windows-client/deployment/sysprep-fails-remove-or-update-store-apps). It cannot predict whether either package will actually block capture. Test generalization on a disposable clone before sealing the reference installation. If it fails, inspect the package named in `%WINDIR%\System32\Sysprep\Panther\setupact.log` and `setuperr.log` before changing anything.

The all-user inventory also recorded five packages with an additional pending-removal state, including `Microsoft.MicrosoftEdgeDevToolsClient`. The Edge browser executable is still absent. Check these registrations again before capture. No app was manually uninstalled during this run.

## Settings and software

| Area | Result |
| --- | --- |
| Privacy | All 339 O&O switches matched. The comparison uses the actual baseline after cleanup. It does not compare the VM to the earlier 341-switch profile. |
| Profile | All 82 current-user and 46 machine registry values matched. These results cover the Audit account. Test the future standard account separately. |
| Startup | No new startup commands. The separate check of the Default user Run key found no OneDrive setup entry. An existing OneDrive approval flag remains without a Run command. |
| Browsers | Both Edge Update scheduled tasks remained disabled. The Edge Update registration and WebView2 runtime 152.0.4191.66 remain. Continue maintaining WebView2 separately. |
| Applications | No new classic uninstall entries. No new provisioned package names. Paint and Copilot remained absent. Microsoft Office Hub was already staged and provisioned, with no registration for the Audit account. |
| Security | Defender real-time protection, tamper protection and all three firewall profiles reported enabled. |
| Power | Display timeout remained Never. Sleep was already set to 15 minutes on AC and 10 minutes on battery. Review sleep separately before using a station for events. |
| Tasks and services | Two enabled BitLocker PIN tasks appeared. Three new services use Manual startup and two prior manual services are absent. See the exact names below. |

## Windows Update

| Update | Item | Windows Update Agent result |
| --- | --- | --- |
| KB5143579 | December Windows 11 security update for build 26300.10251 | Succeeded |
| KB5137299 | December .NET Framework security update | Succeeded |
| KB5007651 | Windows Security platform 10.0.29700.1004 | Succeeded |
| KB2267602 | Microsoft Defender security intelligence 1.467.75.0 | Succeeded |
| KB890830 | Windows Malicious Software Removal Tool 5.148 | Succeeded |
| KB4052623 | Microsoft Defender platform 4.18.26110.10 | Succeeded on second pass |
| KB2267602 | Microsoft Defender security intelligence 1.467.78.0 | Succeeded on second pass |

The final online scan at 19:45 Warsaw time returned zero updates matching the non-optional software search. The run excluded driver updates, preview releases and feature upgrades. The installed KB inventory below uses Windows Quick Fix Engineering. It lists a different subset of servicing records from the update history above.

## VM state and verification

- The powered-off VirtualBox snapshot `04-Debloat` preserves the pre-update state with Revo Portable. The updated guest remains in Audit Mode with Revo on the desktop.
- Windows recorded shutdown during its second restart at 19:29. The VM stayed on a black screen for about ten minutes. After a normal shutdown request and checks showing no disk traffic, a VirtualBox reset allowed Windows to finish.
- DISM `/CheckHealth` reported no component store corruption. Windows reported a clean C: volume. The online Windows package inventory had no pending servicing states.
- While online, the Store automatic-download policy was set to 2 and the driver-exclusion policy to 1. After disconnecting the VM, both values were restored to their original unset state and verified before the second inventory. Pause Store updates again before reconnecting in Audit Mode.
- Both inventories completed without read errors. The comparison reproduced byte for byte on the laptop. The 48 differences below count inventory records across multiple scopes. They do not represent 48 installed programs.
- The archive contains the reusable script, guide, report, both JSON inventories and the two exported CFG files. Keep these records private. No licensed utilities are included.

## Reproduce the comparison

Extract the archive into a writable folder and run the following command in Windows PowerShell from that folder. Choose a new report filename on each run.

```powershell
.\Compare-WindowsBaseline.ps1 -Before .\Before.json -After .\After.json -Report .\Recheck.md
```

See `WindowsBaseline-Guide.md` for fresh captures on another installation.

## Windows baseline comparison

Compared 2026-12-19T17:56:00Z with 2026-12-19T18:47:40Z (UTC).

| Added | Removed | Changed | Unchanged |
| ---: | ---: | ---: | ---: |
| 10 | 4 | 34 | 1241 |

O&O exports contained 339 and 339 switches. Differences by ID and switch position total 0.

### AppX All users

| Item | Change | Before | After |
| --- | --- | --- | --- |
| Microsoft.AIFabric.CBS.1.6 | Changed | 1.6.951.100 X64 Installed | 1.6.955.100 X64 Installed |
| Microsoft.ECApp | Changed | 10.0.26100.9278 Neutral Installed | 10.0.26100.9818 Neutral Installed |
| Microsoft.LockApp | Changed | 10.0.26100.9278 Neutral Installed | 10.0.26100.10248 Neutral Installed |
| Microsoft.MicrosoftEdgeDevToolsClient | Changed | 1000.25128.1000.0 Neutral Installed | 1000.25128.1000.0 Neutral Installed,Installed(pending removal) |
| Microsoft.SecHealthUI | Changed | 1000.26100.9457.0 X64 Installed | 1000.29700.1004.0 X64 Installed |
| Microsoft.StartExperiencesApp | Added |  | 1.380.0.0 X64 Installed |
| Microsoft.Windows.NarratorQuickStart | Changed | 10.0.26100.1 Neutral Installed | 10.0.26100.1 Neutral Staged &#124; 10.0.26100.10068 Neutral Installed,Staged |
| Microsoft.Windows.ShellExperienceHost | Changed | 10.0.26100.8115 Neutral Installed | 10.0.26100.10068 Neutral Installed |
| Microsoft.WindowsAppRuntime.CBS.2 | Changed | 2.2.0.100 X64 Installed | 2.5.1.100 X64 Installed |
| MicrosoftWindows.61869720.Voiess | Changed | 1000.26100.9278.0 X64 Installed | 1000.26100.9278.0 X64 Installed,Installed(pending removal) |
| MicrosoftWindows.61869721.Livtop | Changed | 1000.26100.9278.0 X64 Installed | 1000.26100.9278.0 X64 Installed,Installed(pending removal) |
| MicrosoftWindows.61869722.Speion | Changed | 1000.26100.9278.0 X64 Installed | 1000.26100.9278.0 X64 Installed,Installed(pending removal) |
| MicrosoftWindows.61869836.InpApp | Changed | 1000.26100.9278.0 X64 Installed | 1000.26100.9278.0 X64 Installed,Installed(pending removal) |
| MicrosoftWindows.Client.CBS | Changed | 1000.26100.360.0 X64 Installed | 1000.26100.506.0 X64 Installed |
| MicrosoftWindows.Client.Core | Changed | 1000.26100.133.0 X64 Installed | 1000.26100.116.0 X64 Installed |
| MicrosoftWindows.Client.CoreAI | Changed | 1000.26100.9457.0 X64 Installed | 1000.26100.10248.0 X64 Installed |
| MicrosoftWindows.Client.FileExp | Changed | 1000.26100.10.0 X64 Installed | 1000.26100.13.0 X64 Installed |
| MicrosoftWindows.Client.OOBE | Changed | 1000.26100.55.0 X64 Installed | 1000.26100.61.0 X64 Installed |

### AppX Current user

| Item | Change | Before | After |
| --- | --- | --- | --- |
| Microsoft.AIFabric.CBS.1.6 | Changed | 1.6.951.100 X64 | 1.6.955.100 X64 |
| Microsoft.ECApp | Changed | 10.0.26100.9278 Neutral | 10.0.26100.9818 Neutral |
| Microsoft.LockApp | Changed | 10.0.26100.9278 Neutral | 10.0.26100.10248 Neutral |
| Microsoft.SecHealthUI | Changed | 1000.26100.9457.0 X64 | 1000.29700.1004.0 X64 |
| Microsoft.StartExperiencesApp | Added |  | 1.380.0.0 X64 |
| Microsoft.Windows.NarratorQuickStart | Changed | 10.0.26100.1 Neutral | 10.0.26100.10068 Neutral |
| Microsoft.Windows.ShellExperienceHost | Changed | 10.0.26100.8115 Neutral | 10.0.26100.10068 Neutral |
| Microsoft.WindowsAppRuntime.CBS.2 | Changed | 2.2.0.100 X64 | 2.5.1.100 X64 |
| MicrosoftWindows.Client.CBS | Changed | 1000.26100.360.0 X64 | 1000.26100.506.0 X64 |
| MicrosoftWindows.Client.Core | Changed | 1000.26100.133.0 X64 | 1000.26100.116.0 X64 |
| MicrosoftWindows.Client.CoreAI | Changed | 1000.26100.9457.0 X64 | 1000.26100.10248.0 X64 |
| MicrosoftWindows.Client.FileExp | Changed | 1000.26100.10.0 X64 | 1000.26100.13.0 X64 |
| MicrosoftWindows.Client.OOBE | Changed | 1000.26100.55.0 X64 | 1000.26100.61.0 X64 |

### AppX Provisioned

| Item | Change | Before | After |
| --- | --- | --- | --- |
| Microsoft.SecHealthUI | Changed | 1000.26100.9457.0 9 | 1000.29700.1004.0 9 |

### Defender

| Item | Change | Before | After |
| --- | --- | --- | --- |
| AMEngineVersion | Changed | 1.1.25080.5 | 1.1.26110.10 |
| AMProductVersion | Changed | 4.18.25080.5 | 4.18.26110.10 |
| AntivirusSignatureVersion | Changed | 1.437.1.0 | 1.467.78.0 |

### Installed KBs

| Item | Change | Before | After |
| --- | --- | --- | --- |
| KB5126052 | Removed | Present |  |
| KB5129195 | Removed | Present |  |
| KB5135565 | Added |  | Present |
| KB5137299 | Added |  | Present |
| KB5143579 | Added |  | Present |

### Scheduled tasks

| Item | Change | Before | After |
| --- | --- | --- | --- |
| \Microsoft\Windows\BitLocker\BitLocker PIN Protector Removal | Added |  | Enabled |
| \Microsoft\Windows\BitLocker\BitLocker PIN Protector Required | Added |  | Enabled |

### Services

| Item | Change | Before | After |
| --- | --- | --- | --- |
| IsoEnvBroker | Removed | Manual |  |
| IsoSessionCore | Added |  | Manual |
| perceptionsimulation | Removed | Manual |  |
| PlutonQcService | Added |  | Manual |
| wuappupsvc | Added |  | Manual |

### Windows

| Item | Change | Before | After |
| --- | --- | --- | --- |
| UBR | Changed | 9457 | 10251 |
