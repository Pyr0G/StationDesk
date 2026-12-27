# 15-WinPE

**x64 Windows 11 Pro PL · Stage 14 source**

This is a VirtualBox capture and restore rehearsal. The scripts only partition new lab disks. Never attach physical drives or a disk that contains wanted data. An unrecognized disk can appear RAW. Create the blank VDIs yourself and confirm their paths and identifiers on the host.

| Local file in `Current/Inputs/Windows` | Purpose |
| --- | --- |
| `WinPE-amd64.iso` | Bootable x64 PE with Windows PowerShell, WMI, NetFX, Scripting, StorageWMI, DISM cmdlets, SecureStartup and matching English language packages. The deployed OS remains Polish. |
| `Windows14.wim` | Windows partition only, index 1. No seat name or event password added during capture. |
| `Source.ids` | Private GPT disk and Windows partition identifiers from a verified offline source copy. |
| `Stage15-Capture.iso` | Read-only capture tools with the private source identifiers. |
| `Stage15-Tools.iso` | Companion disc with capture, verification, apply and account scripts plus [post-boot checks](Test-LabBoot.ps1). It carries a pinned WIM hash. |
| `SHA256.txt` | WIM digest from capture. |
| `SHA256SUMS.txt` | Local checksums for the three ISOs, source record and WIM. |

The WIM contains the Windows installation, profiles, software and artwork. Store it privately. Keep logs, credentials, VM disks and Microsoft installation media outside Git. Keep a separate trusted copy of the expected hashes.

## Earlier lab observations

These notes describe an earlier isolated reference. Recheck every step against the current source, companion discs and intended test hardware.

Windows 11 Pro PL 10.0.26300.10251, x64, WIM index 1. DISM reported 212,384 files and 48,806 directories, with an uncompressed size of 45,547,492,897 bytes. The fast-compressed file is 16,228,333,130 bytes (15.11 GiB). The capture, metadata check and in-guest hash took about 23 minutes in this VM. Timings on event hardware will differ.

Keep each build’s checksums with its private media. Reusing an earlier WIM or ISO digest would not verify your newly generated files.

| Check | Observation |
| --- | --- |
| Capture source | Independent full copy. The reference and original sealed VM stayed powered off. The Stage 14 verifier returned the documented firmware warning. |
| Capture | The hypervisor logged SATA controller resets during both capture and restore. DISM completed its integrity checks. The SHA-256 from WinPE matched the read-only export and host read-back. |
| Restore | The WIM digest matched in PE before partitioning. DISM applied index 1 with integrity checks. Both profile hives and eight scripts matched the checks. Fresh EFI files, a readable BCD and a matching WinRE copy were verified. The corrected run took about 23 minutes including the hash and recovery setup. |
| First boot | `Stage.cmd` staged and verified `PC-06` in PE. A second pause and resume cleared a later stall at `Czekaj...`. After accepting the Polish license prompt, Windows automatically opened the branded `User` desktop. No manual account selection or player password was needed. |
| Operator checks | Administrator authentication through UAC worked. `Finish-Accounts.cmd` and all 46 Standard settings passed. Only the two intended accounts were enabled. `User` was outside Administrators. AC and battery display and standby timers were all zero. Secure Boot was on. WinRE was disabled in PE and enabled after setup on disk 0, partition 4. The cached answer matched the seat template and was removed. Elevated verification passed again. |
| Cold starts | With four virtual CPUs, both cold starts opened the player desktop automatically. The first passed standard checks after attaching the read-only test disc. The second stopped responding before the disc was attached. After two brief VirtualBox pause and resume cycles, `whoami` returned `pc-06\user`. This pair did not pass unassisted. |
| Repeat with two virtual CPUs | The same restored VM completed two full shutdowns and disk-only starts. Both signed in automatically. On each, `whoami` returned `pc-06\user` without pausing, restarting or adding a disc first. Standard account checks passed twice. The sign-in counter went from 9,999 after the finish step to 9,995 after four cold starts. The last session retained all 46 player settings and zero display and sleep timeouts. These two runs do not establish the cause of the stalls. |

The first restore attempt stopped after partition creation. WinPE assigned `S:` to the EFI system partition but omitted that letter from both Storage cmdlets. The revised check resolves `mountvol S:\ /L` and verifies its volume GUID against the EFI partition on the intended disk, including the partition type, size, file system and label. The corrected run started on a new RAW VDI. The rehearsal used fresh firmware and boot files to check the Stage 14 firmware warning.

**Setup restart needed intervention.** On this four-vCPU VirtualBox VM, Windows loaded the new EFI boot manager and reached `Przygotowywanie`. At the restart the console stayed black. Both disk counters remained unchanged for several minutes. A brief pause and resume and a normal ACPI shutdown request had no effect. Only the disposable VM was powered off. A read-only check of the inactive VDI showed `IMAGE_STATE_SPECIALIZE_RESEAL_TO_OOBE` and confirmed that `Windows\Setup\StationProvision.xml` was absent. The VM was cold-started from the restored disk. This restart issue recurred from Stage 14. Its cause is unresolved. A forced power-off is unsafe on a real PC during setup.

## Build boot media

Install only the Microsoft [ADK Deployment Tools and matching WinPE add-on](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-install). This run used 10.1.26100.9457. From the repository root, use elevated x64 Windows PowerShell 5.1 and new paths. Allow room for the mounted boot image.

```powershell
$out = Join-Path $env:TEMP ('WinPE-output-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $out | Out-Null
$work = Join-Path $env:TEMP ('PE-' + [guid]::NewGuid().ToString('N'))
.\deployment\15-WinPE\New-WinPE.ps1 -Work $work -Output "$out\WinPE-amd64.iso"
```

[New-WinPE.ps1](New-WinPE.ps1) uses DISM and Oscdimg. It creates a DVD image with automatic UEFI boot and a normal PE command prompt. Nothing is formatted at startup. The work directory holds the servicing log, package inventory and boot files. Keep the ISO detached when starting the installed OS. The optional `-BootEx` switch selects the ADK's Windows UEFI CA 2023 boot files. Check firmware trust before choosing it. Only the default was rehearsed.

## Capture a disposable full copy

1. Preserve [14-Generalization](../14-Generalization/14-Generalization.md) and its parent reference. Make an independent **full** copy of the sealed checkpoint. Keep it powered off and disconnected. Set `$python` to the complete interpreter path from the Stage 14 environment. From the repository root, verify this copy on the host. A successful offline scan saves the private GPT identifiers to a new file in the existing `$out` directory.

```powershell
$clone = Read-Host 'Name of the powered-off capture copy'
$ids = Join-Path $out 'Source.ids'
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File .\deployment\14-Generalization\Test-Generalized.ps1 -VM $clone -Python $python -SourceIds $ids
```

   Stop on any failure. A return code of 2 requires separate review of the firmware log and boot test described in Stage 14. Do not treat the presence of the file as approval. Keep the record and both tools ISOs private. Always use the same record for capture and restore.

2. Create the read-only capture tools disc on the host. The offline test uses synthetic IDs and performs no partition operations.

```powershell
& .\deployment\15-WinPE\Test-LabIdentity.ps1
& .\deployment\15-WinPE\New-LabTools.ps1 -SourceIds $ids -CaptureOnly -Output "$out\Stage15-Capture.iso"
```

3. Keep the copied Windows disk detached until PE has booted. Use Secure Boot, a disconnected internal network, no shared folders and a brand-new 48 GiB dynamically allocated VDI. The rehearsal reserved a hot-pluggable SATA port using an empty stand-in disk. After PE starts, swap the stand-in for the copied Windows disk. Check that the only drives are the copy and the blank capture destination.
4. After `wpeinit` returns to the prompt, replace the boot disc with `Stage15-Capture.iso`. Verify its letter. The examples assume `D:`. Preview [Capture-Windows.ps1](Capture-Windows.ps1) in WinPE.

```bat
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\Capture-Windows.ps1
```

5. Verify the two disk numbers and the offline Windows letter. Only after a successful preview, run [Capture.cmd](Capture.cmd) from the same disc.

```bat
D:\Capture.cmd
```

The script verifies the original GPT identifiers, both user hives, the recovery image and the sealed setup state. It refuses existing setup answers or enrollment files. It initializes only the blank 48 GiB VirtualBox disk and creates the NTFS volume `STAGE15`. DISM captures `V:\Capture\Windows14.wim` using fast compression, `/CheckIntegrity` and `/Verify`. It reads index 1 and computes SHA-256. Successful capture requests shutdown. If the run stops, inspect the log, preserve any needed evidence and use a new blank disk for a clean attempt.

## Export and build the companion disc

Use a powered-off standalone capture VDI. Retain the capture VDI until the restore test is complete. The exported WIM alone does not provide the labeled virtual volume used by the lab scripts. The exporter verifies source and destination bytes and refuses existing output names. It uses the [read-only disk reader](../14-Generalization/vdi_reader.py) and the [Stage 14 Python environment](../14-Generalization/14-Generalization.md). Set `$python` to the full path of its Python executable. Leave the capture VDI detached from any running guest.

```powershell
$store = Read-Host 'Full path to the powered-off capture VDI'
$stage = '.\deployment\15-WinPE'
& $python -B -m unittest discover -s $stage -p test_export_capture.py
if ($LASTEXITCODE) { throw 'Export tests failed' }
& $python -B "$stage\export_capture.py" $store $out
if ($LASTEXITCODE) { throw 'Export failed' }
$hash = (Get-FileHash "$out\Windows14.wim" -Algorithm SHA256).Hash
if ((Get-Content "$out\SHA256.txt" -Raw -ErrorAction Stop).Trim() -ne "$hash  Windows14.wim") {
    throw 'Missing or mismatched capture digest'
}
& "$stage\New-LabTools.ps1" -SourceIds $ids -Output "$out\Stage15-Tools.iso" -ExpectedSHA256 $hash
$names = 'WinPE-amd64.iso', 'Stage15-Capture.iso', 'Stage15-Tools.iso', 'Windows14.wim', 'Source.ids'
$names | ForEach-Object {
    "$( (Get-FileHash -LiteralPath (Join-Path $out $_)).Hash )  $_"
} | Out-File "$out\SHA256SUMS.txt" -Encoding ASCII -NoClobber
```

[New-LabTools.ps1](New-LabTools.ps1) packages the [external account script](../10-Accounts/10-Accounts.ps1), the [Stage 13 manifest](../13-PreCapture/Reference.sha256) and the lab scripts. The companion disc also includes the private source record and [identity checks](LabIdentity.ps1). Rebuild the companion disc after changing scripts or recapturing the WIM. Use a fresh output name.

## Restore to a new test VM

For a later test using the exported WIM, supply a standalone 48 GiB GPT VirtualBox disk with a single NTFS volume labeled `STAGE15`. In a trusted lab, copy the verified `Windows14.wim` and `SHA256.txt` into its `\Capture` directory. Check both against the trusted digest. This run used the capture VDI directly. Never attach a host drive to the VM.

1. Use a new x64 VirtualBox guest with its own UEFI firmware and TPM, Secure Boot on, an isolated internal NIC with the cable disconnected and no shared folders. Attach only a newly created **128 GiB RAW VDI**, the 48 GiB capture VDI and the bootable ISO. Do not attach the sealed source, a physical disk or the capture VM's Windows copy.
2. Start from the boot ISO. Wait for the `X:\Windows\System32` prompt, then replace the ISO with `Stage15-Tools.iso`. Verify the disc letter and the capture volume label. The example uses D for the disc.
3. Run **only** `D:\Apply.cmd` to apply the image. [Apply-LabImage.ps1](Apply-LabImage.ps1) first checks WinPE, VirtualBox, UEFI, the disk layout and the SHA-256 digest pinned on the trusted disc. It initializes the blank target, creating a 512 MiB EFI partition, 16 MiB Microsoft reserved partition, Windows and a 2 GiB recovery partition. It does not erase existing partitions. A failure after initialization leaves a partial disk. Replace it with a new blank VDI.
4. Require the explicit `PASS Image applied` message. DISM must complete its integrity checks, both profiles must exist, eight maintenance hashes must match and the image must still be sealed. BCDBoot builds a fresh UEFI store. The procedure copies and checks WinRE and stages its recovery path. Confirm `reagentc /info` again after Windows setup.
5. In **the same WinPE session**, run `D:\Stage.cmd`. The [account wrapper](Stage-LabAccounts.ps1) compares the new GPT disk and Windows partition identifiers against the sealed source, then checks the target pair and image hash against the RAM-only marker from this apply. The current [Stage 10 installer](../10-Accounts/10-Accounts.ps1) verifies the target again. Enter the unused seat name twice, then the temporary lab password twice at the masked prompts. Wait for `Staged and verified`. A failure after a possible write requires a fresh deployment. Keep the disk under administrator control because a temporary file contains the password until first boot.
6. Run `wpeutil shutdown`. Disconnect both the tools disc and capture VDI. Boot only the newly installed disk and complete authorized Windows setup prompts. Never save a snapshot containing a staged password.
7. Follow [the sign-in procedure](../10-Accounts/10-Accounts.md) from the first standard `User` desktop. Elevate `C:\Program Files\Station Maintenance\Finish-Accounts.cmd` as the built-in Administrator. Confirm the account and policy checks before testing two full shutdowns and unattended cold starts. Verify that the shell responds each time. Check power settings, player restrictions and WinRE before releasing any seat.

## Check the deployed session

Reinsert the companion ISO after Windows starts. Leave the capture VDI detached. Confirm the DVD drive letter. From the first player desktop, run the following in elevated x64 Windows PowerShell **after** the Stage 10 finish step. Substitute the actual test seat.

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File D:\Test-LabBoot.ps1 -Seat PC-06
```

[The read-only checker](Test-LabBoot.ps1) validates the current console, local account state, domain, 46 player settings and AC/DC display and sleep timeouts. Its elevated checks include Secure Boot, GPT partition types and the registered Windows recovery path. It leaves setup files untouched. If a cached answer remains, follow the [Stage 10 cleanup instructions](../10-Accounts/10-Accounts.md) and rerun the elevated checks. Never print the provisioning file or password.

For each cold start, shut down with `shutdown.exe /s /t 0` and wait for complete power-off. Start from the Windows disk without entering any credentials. Run the same command **as the signed-in User** to check the standard token and responsiveness. The account script correctly reports partial coverage in that context. Finish with elevated verification. Registration alone does not exercise a recovery boot.

## Limits

These lab scripts deliberately recognize the project VM disks. For physical PCs, identify each target by inventory and serial number, rehearse a separately reviewed disk layout and use the current external account script with the correct offline drive letter. Never infer the target from a disk number alone. Test on two real pilot PCs before rollout.

## Microsoft references

- [WinPE PowerShell packages](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-adding-powershell-support-to-windows-pe?view=windows-11)
- [Capture and apply a single Windows partition](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/capture-and-apply-windows-using-a-single-wim?view=windows-11)
- [UEFI and GPT layout](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/configure-uefigpt-based-hard-drive-partitions?view=windows-11)
- [BCDBoot](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/bcdboot-command-line-options-techref-di?view=windows-11) and [REAgentC](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/reagentc-command-line-options?view=windows-11)
