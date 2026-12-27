# 14-Generalization

**Windows 11 Pro PL · Audit Mode reference**

| Copy | Checkpoint | Intended use |
| --- | --- | --- |
| Original reference | `13-PreCapture` | Reusable Audit Mode source for maintenance. Preserve this checkpoint. |
| Independent full clone | `14-Generalization` | Sealed source for offline capture. **Keep Windows powered off.** |

Use a fresh full copy of the sealed checkpoint for capture. Boot that copy directly into trusted x64 WinPE. A normal Windows boot starts the next setup phase. If that happens, discard that working copy and make a fresh one from the sealed checkpoint.

## What changed

Both cached Windows Setup files under `C:\Windows\Panther` contained an Audit Mode reseal instruction. An existing `unattend.xml` would also cause the [Stage 10 offline installer](../10-Accounts/10-Accounts.ps1) to stop. The preparation script verifies the two known SHA-256 digests, rejects unexpected answers and removes only `unattend.xml` and `unattend-original.xml` from the isolated clone. The original reference retains both files.

Windows Sysprep ran with `/generalize /oobe /shutdown` and no new answer file. The intended targets are physical PCs. No event password, operator key, seat name or enrollment was added.

## Earlier lab observations

These notes describe an earlier isolated reference. Test the current scripts and each new clone independently.

Windows shut down automatically. Sysprep wrote its success marker, and both `Windows\Setup\State\State.ini` and the offline SOFTWARE registry report `IMAGE_STATE_GENERALIZE_RESEAL_TO_OOBE`. This is a sealed source. No WIM has been captured.

| Check | Result |
| --- | --- |
| Disk and staging paths | Both GPT copies agreed. Four partitions, with Windows on NTFS partition 3. Both Administrator and User profile hives remain. The Stage 10 answer paths and provisioning path were clear. |
| Maintenance | All eight SHA-256 values matched the [Stage 13 manifest](../13-PreCapture/Reference.sha256). The player policy backup remains present. SSH startup disabled, RDP denied, no named event state files or SSH host keys in the checked paths. |
| Player | All 46 Standard restriction values and types matched. Game Mode and windowed optimizations were on. Recording, background capture and pointer acceleration were off. |
| Power | The active plan retained zero idle sleep and display timeouts on both AC and battery. Verify the effective plan again after deployment. |
| Files | The branding files, lock screen path and executables for Chrome, Steam, Epic, Riot, G HUB and HWiNFO64 were present. This checks presence only. |

### Firmware log and boot test

The successful run logged **four BCD firmware export errors** with status `c000000d` at 17:15:35. Sysprep recorded success and requested shutdown at 17:15:47. The Windows partition contains a readable BCD template, BCDBoot, Windows Boot Manager and the EFI loader.

A full four-vCPU test copy booted via UEFI. Windows logged a successful specialize phase (return 0), set `IMAGE_STATE_SPECIALIZE_RESEAL_TO_OOBE` and requested a restart. VirtualBox stalled on a black display during that restart. CPU use continued but read and write counters stopped. A normal shutdown request had no effect. Only the expendable test copy was powered off. A cold start then reached the Polish region screen with **Polska** selected. Setup was left at that prompt.

A **fresh two-vCPU full copy** with 8 GiB of RAM restarted automatically. It then stalled at the Polish wait screen (`Czekaj...`). The display stopped changing and the storage read and write counts stayed fixed. After a VirtualBox pause and resume, disk activity returned. Windows initiated another restart and displayed the blue `Witaj!` setup screen with Poland, Polish and the Polish programmer keyboard selected. On this test copy, the Windows servicing log then deferred driver staging and set a reboot marker. Verify servicing after the pilot's cold starts. No setup choices were submitted on either copy.

Neither trial demonstrated a complete unattended first boot. The host ran VirtualBox 7.2.16 with the Windows hypervisor present. The cause remains unconfirmed. Keep the four-vCPU reference and sealed source unchanged. The two-vCPU trial does not establish a workaround. Test the actual WIM on a separate target and verify reliable startup on physical pilot PCs before rollout. Never force a physical PC to power off during setup based on these VM results.

Capture the Windows partition only. Build the target EFI system partition using [BCDBoot](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/bcdboot-command-line-options-techref-di?view=windows-11) from the applied Windows directory. Follow the [single-WIM procedure](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/capture-and-apply-windows-using-a-single-wim?view=windows-11). Do not copy the VM's firmware variables or reuse its EFI partition. The verifier prints `REVIEW` and exits with code 2 for the recorded BCD error pattern, even when the offline file checks pass. Confirm boot on a separate copy for each new build.

## Reproduce from Stage 13

1. Start with the [audited, powered-off checkpoint](../13-PreCapture/13-PreCapture.md). In VirtualBox create a **full clone** of this snapshot with a new hardware UUID and a new NIC address. Verify its independent disk, isolated internal network, disconnected cable and absence of shared folders. Leave the reference off.
2. Before booting, record the **hardware UUID** and the one adapter’s **MAC** for the reference and the full clone from the VirtualBox host. For each VM, use its `hardwareuuid` and `macaddress1` fields in the output of `VBoxManage showvminfo "<VM name>" --machinereadable`. Check both pairs against your private inventory. Each UUID must be a hyphenated GUID. Use 12 hex digits without separators for each VirtualBox MAC, starting with 080027. Stop if either identifier is shared between the two machines.
3. Attach read-only media containing [Invoke-Generalize.ps1](Invoke-Generalize.ps1). Boot the copy into Audit Mode as the built-in Administrator. Cancel the initial Sysprep dialog. Keep the player signed out. The script compares the guest’s hardware UUID and MAC with the supplied clone identity. It checks both UUID byte orders and rejects the supplied reference identity. Confirm the full clone has an independent disk from the host, since Windows inside the guest cannot verify the VirtualBox disk chain.
4. In elevated x64 Windows PowerShell 5.1, preview first. Enter the values from the independent host inventory. Keep the identifiers out of public logs.

```powershell
$inventory = @{
    ReferenceUuid = Read-Host 'Reference hardware UUID'
    ReferenceMac  = Read-Host 'Reference MAC'
    CloneUuid     = Read-Host 'Full clone hardware UUID'
    CloneMac      = Read-Host 'Full clone MAC'
}
& D:\Invoke-Generalize.ps1 @inventory
```

   Verify that the preview completed on the disposable full clone and that the checkpoint and cached answers match. Use the same PowerShell window to apply the change.

```powershell
& D:\Invoke-Generalize.ps1 @inventory -Apply
```

5. Wait for automatic shutdown. If Sysprep fails, inspect `%WINDIR%\System32\Sysprep\Panther\setupact.log` and `setuperr.log` locally. Investigate the specific error before repeating the procedure on a fresh Stage 13 clone. Keep the logs out of Git.
6. Detach the ISO and check the standalone disk **before** creating a snapshot. Preserve the successful result as `14-Generalization`. Subsequent snapshots introduce differencing disks. To repeat the checks later, make a new full clone of the snapshot and leave it off.

## Verify from the host

Use a trusted checkout, x64 Windows PowerShell 5.1, VirtualBox and an isolated Python environment on the host. Run the following from the repository root. Set `$clone` to the offline VM name. The virtual disk must be on SATA port 0 and the empty DVD on SATA port 1.

```powershell
$clone = Read-Host 'Name of the powered-off full clone'
$envDir = Join-Path $env:TEMP ('verify-stage14-' + [guid]::NewGuid().ToString('N'))
& .\deployment\14-Generalization\Test-CloneIdentity.ps1
python -m venv $envDir
$python = Join-Path $envDir 'Scripts\python.exe'
& $python -m pip install --only-binary=:all: dissect.ntfs==3.16 dissect.regf==3.14 dissect.cstruct==4.7 dissect.util==3.24
& $python -B -m unittest discover -s .\deployment\14-Generalization -p test_vdi_reader.py
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File .\deployment\14-Generalization\Test-Generalized.ps1 -VM $clone -Python $python
```

[Test-Generalized.ps1](Test-Generalized.ps1) checks the VM state before and after the read. It exports the Stage 11 Standard preview to a temporary host file and removes that file on exit. [verify_seal.py](verify_seal.py) uses the [read-only VDI reader](vdi_reader.py) with NTFS and registry parsers. It does not mount Windows volumes or run programs from the guest. The reader accepts standalone VDI 1.1 images with conventional blocks, matching GPT tables and a single NTFS basic data partition. Exit code 0 means the offline checks passed. Code 2 means the seal checks passed with the known firmware errors and requires a separate boot test. For any other nonzero code, stop and inspect the failure. Use only a trusted, inactive source and keep VirtualBox from starting it during verification.

## Next steps

Follow the [Stage 15 capture guide](../15-WinPE/15-WinPE.md#capture-a-disposable-full-copy) to run host verification again on the specific full copy used for capture. The optional `-SourceIds` parameter saves both source GPT identifiers in a new private file, required to build the lab tools ISOs. Keep it outside Git.

Prepare x64 WinPE with PowerShell support, capture and verify a WIM, then apply it to a disposable disk. Check the [current external account script](../10-Accounts/10-Accounts.ps1) against that offline target before first boot. The seat confirmation prompt exercises the offline checks without requiring a password. Preview mode skips them. Stage credentials only on an individual deployment target. Verify first sign-in, recovery after two cold boots, effective power settings and the [management workflow](../../management/README.md) on two pilot PCs before rollout.

## Microsoft references

- [Sysprep command-line options](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/sysprep-command-line-options?view=windows-11)
- [Setup states and the next boot](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-states?view=windows-11)
- [Windows Setup answer files and caching](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-setup-automation-overview?view=windows-11)
