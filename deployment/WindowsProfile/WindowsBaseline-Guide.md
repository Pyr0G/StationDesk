# Windows baseline comparison

Use this before and after Windows maintenance to see which settings or programs changed. The script reads the system and writes the files you name. It does not import privacy settings, change policies, install updates or remove software.

## Capture

1. Place `Compare-WindowsBaseline.ps1` in a writable folder. Open **64-bit Windows PowerShell 5.1** as administrator in that folder. Use the same Windows account both times. Supplying another administrator's credentials inspects that administrator's settings.
2. For the full O&O comparison, open O&O ShutUp10 and choose **File → Export settings** (**Plik → Eksportuj ustawienia**). Save `Before.cfg` in that folder. Use an actual export of the machine's current settings.
3. Run the first command before maintenance. After Windows finishes updating and restarting, export `After.cfg` and run the second command. Run the third to generate the report.

```powershell
.\Compare-WindowsBaseline.ps1 -Capture .\Before.json -OOCfg .\Before.cfg
.\Compare-WindowsBaseline.ps1 -Capture .\After.json -OOCfg .\After.cfg
.\Compare-WindowsBaseline.ps1 -Before .\Before.json -After .\After.json -Report .\Changes.md
```

If scripts are restricted, use a trusted local copy and follow your organization's PowerShell policy. For a standard Windows installation, a process-scoped invocation is sufficient for a locally created script.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\Compare-WindowsBaseline.ps1 -Capture .\Before.json -OOCfg .\Before.cfg
```

Use new output filenames for subsequent runs. The script refuses to overwrite an existing report or capture. Comparison can run without elevation.

## Compare exports separately

You can omit `-OOCfg` for both captures and supply the two exports later. The pair below overrides embedded O&O values for that comparison.

```powershell
.\Compare-WindowsBaseline.ps1 -Before .\Before.json -After .\After.json -BeforeCfg .\Before.cfg -AfterCfg .\After.cfg -Report .\With-Privacy.md
```

To audit the latest machine against a desired O&O profile, replace only the first CFG path with the desired profile and give the report a different name. The Windows comparison will still cover the two JSON capture times.

## Read the results

| Section | What to check |
| --- | --- |
| Windows and Installed KBs | Edition, feature release, build and revision. The KB list uses Windows Quick Fix Engineering, which does not enumerate every servicing action. |
| Programs, AppX and Presence | Compare classic applications, packages installed for the current account, all-user package states, provisioning for future accounts, and common executable paths. Staged files can remain after an uninstall. |
| Startup and scheduled tasks | Review new Run and RunOnce values, startup-folder entries, approval flags and task enablement. Startup command lines are hashed. An approval flag alone does not launch a program. |
| Services | Review changes to configured startup modes. A service running temporarily does not count as a startup change. |
| Profile.HKCU and Profile.HKLM | Current account and computer-wide registry values are separate. An unset value can have a Windows default. Check effective policy before restoring values. |
| Power | Plan identifier and power timeouts in seconds. Zero means Never for the listed timeouts. |
| Defender and Firewall | Check real-time protection and the three firewall profiles. Engine and signature versions normally change. |
| O&O | A plus sign enables the named O&O action. If that action disables a Windows feature, a plus sign means the feature is disabled. Compare stable IDs across exports. |

Review coverage notes first. The comparison omits failed sections so failed reads cannot masquerade as removals. Differences are observations and do not establish which installer caused them. The script does not check every Windows preference, the offline Default user hive, physical peripherals or real gameplay. Test a new standard account on a pilot PC, including first-sign-in setup, Quick Access, audio and game launchers.

Keep inventories private. They can identify software, custom task names and a pseudonymous account and computer combination. Store clean copies outside the deployment image.

## Reference image maintenance

- Save an offline rollback snapshot before updating. Keep automatic Microsoft Store app updates paused in Audit Mode to reduce the risk of a per-user package mismatch during Sysprep.
- Install required Windows quality and security updates. Check for pending restarts, then disconnect before restoring temporary maintenance policies.
- Export fresh O&O settings and compare before changing anything. Review additions and reversions individually. Reconnect in Audit Mode only after checking the temporary Store policy again.
- Remove any personal portable utilities, license files and their backups before final image capture. Leave them in the maintenance VM only while needed.

[Microsoft guidance on Store apps and Sysprep](https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/sysprep-fails-remove-or-update-store-apps) · [O&O profile export](https://manuals.oo-software.com/ooshutup10/en/docs/common-features/profiles-and-export/)
