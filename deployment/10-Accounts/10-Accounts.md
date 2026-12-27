# 10 · Event accounts

## Account design

**Two operator steps are required.** Stage the accounts in WinPE, then run `-Finish` from the first `User` desktop. Confirm an unattended cold boot before handing over a station.

Apply a verified Windows image captured from a copy of [14-Generalization](../14-Generalization/14-Generalization.md) to the target PC. The original reference stays in Audit Mode at `13-PreCapture`. Keep the capture source sealed and free of seat settings. Use this revised `10-Accounts.ps1` from trusted WinPE media. The old copy installed inside the reference is still suitable for `-Finish` and `-Check`. Only the external staging step changed.

| Local account | Rights | How to sign in |
|---|---|---|
| `User` | Standard user | Automatic console sign-in with a blank password. Leave the local-only restriction for blank passwords enabled. |
| `Administrator` | Built-in administrator, SID ending in `-500` | Supply the private event password at the Windows elevation prompt or sign in manually. Never use this account for automatic sign-in. |

These are the two intended enabled accounts. Windows can retain disabled system accounts. There is no third maintenance user.

## Keep the event password private

Use the same strong, randomly chosen password for the current event only. Keep it in your password manager and use a different password for the next event. A disclosure on one station affects all stations. Keep deployment access restricted, use local elevation for maintenance and rotate the password on every affected PC before handing it over or returning it to service.

The script accepts an interactive password on each target. Its two masked prompts confirm the entry. It does not accept a password as a command-line parameter. No event password is stored in the reusable image or the script.

**The target disk holds a temporary plaintext copy.** The password is staged in `Windows\Setup\StationProvision.xml` on that PC only. The separate `Windows\Panther\unattend.xml` file contains no event password. The script limits access to SYSTEM and the local Administrators group. File permissions do not encrypt the disk or protect it against someone booting other media. Keep the PC under operator control until setup is complete. Never copy a populated file to the common ISO, WIM, network share, logs or source control. If provisioning fails, keep the target isolated and reapply the clean image before reuse. Treat any exposed event password as compromised.

## Stage the settings

1. Capture a clean, generalized Windows 11 Pro PL x64 image for OOBE with the existing `User` and `Administrator` profiles. Use a disposable build copy for generalization. Keep the source checkpoint intact. Exclude old answer files and any copies of the operator's portable tools.
2. Start the target with **64-bit WinPE with Windows PowerShell 5.1 support**. Apply the Windows image to a local NTFS volume. Finish the normal boot-file preparation. Stay in WinPE until the account step succeeds.
3. Identify the offline Windows partition using its volume label and contents. In the example, `W:` is the applied Windows partition and `D:` contains the script. Substitute the actual letters.
4. From the WinPE console, use a trusted copy of the script allowed by your PowerShell execution policy. The script runs as SYSTEM in WinPE.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\10-Accounts.ps1 -WindowsDrive W: -ComputerName PC-06
```

5. Replace `PC-06` with the unused physical seat label, `PC-01` through `PC-15`. If you omit the name, the script prompts for it. Check the disk and type the displayed label again to confirm. Check the roster for duplicates since WinPE cannot verify offline assignments. Enter the private event password twice and wait for confirmation. The script refuses to overwrite an existing answer.
6. Boot the installed Windows system. Complete any Windows license prompts you are authorized to accept. Do not release a PC to players until both account checks pass.

The script checks the offline Setup state for `IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE`. Its target gate rejects a normal running copy of Windows, an unsealed install or a missing user profile. With no parameters or with `-Preview`, it reports the intended sign-in account without writing files.

## Finish setup once on each station

1. Complete Windows setup and verify that Windows signs into `User` automatically without a credential error. If it fails, keep the station out of service, check the exact answer file and physical label, and reapply the image with the updated script. The blank player account never uses the event administrator password. If you rename a PC after setup, repeat `-Finish` from the `User` desktop and retest.
2. While on the `User` desktop, open **Windows PowerShell** using **Uruchom jako administrator**. Enter the event password in the Windows credential prompt for `.\Administrator`. This is also the check that administrative elevation works.
3. In the elevated window, run the following command from trusted media. This step sets the local computer as the sign-in domain and explicitly records an empty automatic sign-in password for `User`. It does not change either account's password.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\10-Accounts.ps1 -Finish
```

4. Check for **PASS** on each line. The elevated check verifies that only the two intended accounts are active, `User` is outside the Administrators group, the deployment password file has been removed and the cached Setup answer contains no Administrator password. Stop on any **REVIEW** result.
5. After setup completes and the elevated checks pass, remove this deployment's cached `C:\Windows\Panther\unattend.xml` if present. Confirm the exact file belongs to this deployment first. Do not delete the Panther folder or unrelated setup files. If the check reports retained credentials, isolate the PC, remove the sensitive file and change the event password on every station before public use.
6. Shut down and boot again. Confirm automatic sign-in to `User`. Prefer elevation from that session for routine work. If you sign in interactively as Administrator, recheck automatic sign-in afterward. Windows can change the last signed-in name.

For a later read-only check, use the following command. The standard desktop check reports the current session. Elevate as Administrator for group membership and deployment file checks. Registry values alone cannot prove that automatic sign-in works. Always observe a full power cycle.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\10-Accounts.ps1 -Check
```

The answer file requests 9,999 automatic sign-ins. Plan to reimage well before that count runs out. The administrator password is separate from the empty password for `User`. Do not enter the event password in a `User` prompt or set it as a Winlogon registry value.

## How this works

Windows uses the confirmed seat label for both the computer name and the local sign-in domain. The language is Polish, with the Polish programmer keyboard and Warsaw time zone. The specialize pass verifies the built-in Administrator identity, sets the event password, removes the temporary file and enables that account. The script checks the command lengths against Windows Setup's 259-character limit. The AutoLogon settings target the existing standard `User` account. The answer omits the Password element entirely. Keep it absent even though the local player password is blank.

Apply the answer file on each destination after imaging. Do not run this step against the reference VM. Audit Mode continues to use its own sign-in behavior. Keep the final pilot offline until the Administrator and automatic sign-in checks succeed.

## WinPE rehearsal on 20 December 2026

[Stage 15](../15-WinPE/15-WinPE.md) exercised the current external installer on a freshly applied WIM in real WinPE. `PC-06` signed in as `User` after the Polish license prompt. Administrator authentication through UAC worked. The temporary password file was gone and the matching cached answer was removed. The four-vCPU VM stalled during setup and again after sign-in. Two repeat cold starts with two virtual CPUs reached a responsive standard desktop without intervention. Test the actual hardware before rollout.

## First sign-in correction · 20 December 2026

Two disposable copies of `12-Management` used the final computer name as the local sign-in domain. The accounts and password policies stayed the same.

| Test | Result |
|---|---|
| PC-01 with an explicit empty password element | Windows showed an incorrect credentials error. The Security log recorded an interactive failure for the local User with substatus `0xc000006a`. Selecting User manually worked. |
| PC-06 with the password element omitted | After the license screen Windows reached the User desktop without input. No interactive User failure appeared in the test window. UAC elevation, account verification and all 46 player restrictions passed. |
| PC-06 cold starts | Two full power cycles reached the desktop automatically. The VM stopped responding to input after the second sign-in. A third cold start with the other test VMs off reached a responsive desktop. Explorer opened the signed-in profile at `C:\Users\User`. The cause of the stall remains unconfirmed. |
| Setup interruption | VirtualBox stalled during the PC-06 restart before the license screen. That disposable guest needed a reset. This limits the comparison. Never reset a physical PC mid-update based on this test. |
| Script checks | The generated PC-06 XML matched the successful test. All 15 supported names produced the expected settings. Ten invalid names were rejected. A normal running Windows installation was refused as a staging environment. |

The pilot supplied the generated answer to Sysprep on each disposable copy. The WinPE staging command and the physical installation media still need a rehearsal on real hardware. Test two cold boots on each pilot PC before releasing it.

## Earlier verification before the correction

One isolated VirtualBox clone of the `09-User` checkpoint was used. The tests used disposable passwords. The clone's own differencing disk was reset to the original checkpoint between clean setup attempts. No changes were made to the reference VM.

| Test | Result |
|---|---|
| Initial setup | A restart in Windows preparation stalled and required a VirtualBox reset. The Polish license prompt needed operator input. The first automatic sign-in after setup returned a credential error for `User`. Selecting the local `User` tile worked with no password. |
| Administrator | The second disposable password approved a real UAC elevation from the standard desktop. The elevated process was the built-in account with RID 500. |
| Account separation | Only `User` and `Administrator` were enabled. The Administrators group contained only Administrator. The local-console restriction for blank passwords remained enabled. |
| Staging files | The script's XML and access checks passed. The file writer rejected an overwrite. The temporary password file was gone after setup. The cached answer contained no populated Administrator password. |
| First full power cycle after `-Finish` | Windows reached the branded desktop without input. The identity check showed a non-elevated local `User` session. The automatic sign-in counter decreased from 9,999 to 9,998. |
| Second full power cycle | The test disc was disconnected. Windows again reached the branded desktop automatically. `whoami` confirmed the local `User` identity. |

**Scope of the test.** The clone used the script's generated answer and protected file writer, with the answer supplied to Sysprep. The operator ran the same `-Finish` step documented here. The WinPE staging command and the physical deployment medium still need a pilot on one booth PC. The setup reset occurred in VirtualBox. Do not treat it as a routine step or reset a physical PC while Windows is applying updates.

**Before opening the booth**, check both cold boots on the pilot, verify the event password through UAC and test the actual peripherals and game launchers. If automatic sign-in still fails after `-Finish`, keep the station out of service and check the local account name, computer name and last interactive sign-in.

## Microsoft documentation

- [How Windows Setup finds answer files and handles sensitive values](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-automation-overview?view=windows-11)
- [Windows Setup command length and execution context](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-deployment-runsynchronous-runsynchronouscommand-path)
- [Automatic sign-in and the last interactive logon](https://learn.microsoft.com/en-us/troubleshoot/windows-server/user-profiles-and-logon/turn-on-automatic-logon)
- [Automatic sign-in count](https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/unattend/microsoft-windows-shell-setup-autologon-logoncount)
- [Add Windows PowerShell to WinPE](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-adding-powershell-support-to-windows-pe?view=windows-11)
