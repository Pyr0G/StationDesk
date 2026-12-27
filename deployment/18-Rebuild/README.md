# Stage 18 · StationDesk media

The public release supplies the applications and build tools. It does **not** supply an installable Windows image. This workflow requires a licensed, approved Windows base and operator payload compatible with the source checks. The archived compatibility hashes identify specific revisions. For a different base, qualify it and review the corresponding pins and verification logic before building. Never substitute unverified values to get past a failed check.

For seat setup, see the [operator checklist](../../docs/operations.md). Keep the native WinPE key separate from the data SSD. Verify every new installer against an independently retained private image receipt and the matching [app release](../../docs/README.md). See [readback](#prepare-the-data-ssd) below.

## Local workspace

Git ignores `Current` at the repository root. Keep this folder private. Only its `Event` subfolder belongs on the data SSD. Keep the installer pins separate from the drive.

| Inside `Current` | Purpose |
| --- | --- |
| `Event` | Complete installer backup, including the final WIM, its game file list and both manuals |
| `Apps` | Current paired application packages, release receipt and archives |
| `Inputs\Windows` | Sealed `Windows14.wim` for base creation, Windows-only `Windows18.wim` for the game build, WinPE and capture tools |
| `Inputs\Operator` | The original manifest and the 12 files that `Get-Payload18` reads to validate the Windows base |
| `Inputs\Games` | The six game inventories and their independently pinned input record |
| `Receipts` | The offline build record and published checksums |
| `Tools` | wimlib, PresentMon with its license and the signing tools |

Use `Event\Windows18.wim` for installation and `Inputs\Windows\Windows18.wim` as the starting point for the build below. The operator subset supplies fixed files required by the base validator. It cannot run as a separate dashboard. Keep real seat assignments, the operator kit, hardware recovery files and rehearsal logs outside this tree.

## Build prerequisites

The source repository supplies the code and templates. A full rebuild requires the private Windows base, its original operator payload, two licensed game collections, approved component hashes and the matching Client. An installed player station is unsuitable as a capture source.

Treat every build as a new candidate. Retain the previous verified installer and a separate backup.

## Recover the existing game inputs

Skip this section for a fresh collection. To recover two existing game collections, retain your approved inventory as `Current\Inputs\Games\GameInputs.json`, its six companion manifests, the `GameFiles.sha256` file and the Client defaults. Record the three expected SHA-256 digests separately from the copy you intend to verify.

```powershell
$catalogPin = Read-Host 'Approved GameInputs.json SHA-256'
$gamesPin = Read-Host 'Approved GameFiles.sha256 SHA-256'
$client = Read-Host 'Approved original Client manifest SHA-256'
python -B tools\restore_game_inputs.py --catalog-sha256 $catalogPin --games-sha256 $gamesPin
if ($LASTEXITCODE) { throw 'Stop and review the game records.' }
```

Verify the original installer with its own matching tools and receipts first. Mount its verified Windows image index 1 **read-only**. Use an existing private parent and a new destination outside the mount and original backup.

```powershell
python -B tools\restore_game_inputs.py --catalog-sha256 $catalogPin --games-sha256 $gamesPin --client-sha256 $client --mount C:\Build18\Mounted --output C:\Build18\Sources
if ($LASTEXITCODE) { throw 'Stop and inspect the staging directory.' }
```

Dismount the read-only image without saving changes. The Client supplies the two managed CS2 defaults. Continue with [Prepare the build](#prepare-the-build).

## Collect fresh inputs only if needed

The workflow requires two complementary folders, GameContent and GameAssets, with three independent manifest pins each. A new collection needs a fresh inventory and both verified sets. The original collector alone cannot supply the additional assets.

1. Keep PC-01 on its existing Windows installation. Do not deploy the pilot over the source station. Use the standard local **User** desktop.
2. Use authorized download accounts in the official launchers on PC-01 only. Epic and Riot require separate accounts, even if they accept the same email alias. Keep recovery access for updates and complete MFA locally. Sign out after verifying the downloads. Keep passwords, recovery codes, account profiles and sign-in state off the transfer drive and out of the WIM.
3. Download each title to a fresh directory. Prefer the paths shown below. Let the official clients finish updates and verification or repair. Close them before first play and before collecting files. Do not use a personal game library.
4. On trusted transfer media put **Collect-Games.cmd**, **Collect-Games.ps1** and **GameContent.ps1** together. Connect the data SSD with space for all three titles. As User, open **Collect-Games.cmd**, check each source folder and select the existing destination folder. Confirm the clean installations and click **Collect all three games**.
5. Keep the window open through verification. Save the new content folder name and the three SHA-256 manifest values in a separate trusted build record. Incomplete folders are unsuitable for a release. Retry into a new folder. Do not mix builds.
6. Supply the reviewed CS2 video, viewmodel, HUD, radar and bind settings separately. Do not share the Steam account directory. Keep passwords, tokens, server secrets and unrelated personal settings out of the files. Confirm the video settings on the actual event monitors before making them defaults.

| Title | Default installation folder on PC-01 |
| --- | --- |
| CS2 | `C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive` |
| VALORANT | `C:\Riot Games\VALORANT\live` |
| Fortnite | `C:\Users\User\Epic Games\Fortnite` |

The collector accepts runtime files and game archives. It excludes launcher state, account folders, local player settings, workshop content, temporary data and installed anti-cheat services. Treat the intermediate folders as trusted build inputs. The deployment uses **one Windows18.wim**. No separate game package is needed in WinPE.

## Shared stations

Confirm public-use and deployment permissions with the organizer before distributing game files. For CS2, review [Valve's PC Café models](https://partner.steamgames.com/doc/sitelicense/licensees/gettingstarted) and [the free commercial bundle](https://store.steampowered.com/bundle/9846/PC_Caf_Essentials_F2P/). Ordinary players use their own accounts. Dedicated station accounts require specific authorization outside Valve's VR arcade model. Never distribute a master account.

The three-game build adds a Steam startup entry only to the local **User** profile. The Windows-only base has no such entry. The builder recognizes the original pilot sign-in guide by SHA-256, updates it on the working copy and checks the new guide and startup command again after commit. The entry invokes the StationDesk startup and Steam publisher checks, skips an existing Steam process in that session and passes no credentials. Keep Steam's own startup toggle off to avoid two startup paths. There is no background login loop.

Use the [Steam mobile QR code](https://help.steampowered.com/en/faqs/view/7EFD-3CAE-64D3-1C31) on the player's own phone. At each change of player, sign out, remove any remembered accounts and confirm each used launcher requires a fresh login. If another player's session is still available, hold the seat for staff. Restarting Windows or seeing a Steam process in the dashboard does not verify sign-out.

Keep the CS2 tournament preset separate from practice commands and server rules. Check monitor modes on the target hardware. Leave personal Steam Cloud profiles alone. Use [Games](../../management/Studio/Games.md) for the approved preset, first-profile video, backups, restore, map publication and evidence. Keep the assignment CSV separate from the Client. Never put it in Windows18.wim.

## Prepare the build

Use an approved checkout, 64-bit Windows PowerShell 5.1 and Python 3.11 or newer on Windows. The DISM steps require elevation. Work on a private fixed NTFS volume with short paths and no existing mounts. Allow twice the combined size of the source WIM and staged files plus 8 GiB. Add an operating margin for your collection. The intermediate-base preparation needs 55 GiB. Never capture the live player PC. Keep all WIMs, raw games, receipts, identities and logs out of Git.

Use [Install and repair](../../management/Studio/Packaging.md) to build the two applications in one run with the approved preset. Verify both archives, manifests and payloads against the independent release digest. Keep the matching original Field build inputs for compatibility with the sealed pilot. Use StationDesk Client after deployment.

From the repository root, with the candidate already extracted, check that the source records match the build under review.

```powershell
$ErrorActionPreference = 'Stop'
$root = (Get-Location).Path
$current = "$root\Current"
$apps = "$current\Apps"
$releasePin = Read-Host 'Independent Release.json SHA-256'
& .\tools\Test-StudioRelease.ps1 -Release $apps -ReceiptSHA256 $releasePin
$client = ((Get-Content "$apps\Release.json" -Raw | ConvertFrom-Json).Applications | Where-Object Role -eq Client).ManifestSHA256
$inputRecord = "$current\Inputs\Games\GameInputs.json"
$catalogPin = (Read-Host 'Independent GameInputs.json SHA-256').ToUpperInvariant()
if ((Get-FileHash -LiteralPath $inputRecord).Hash -cne $catalogPin) { throw 'Review the source inventory first.' }
$inputs = Get-Content -LiteralPath $inputRecord -Raw | ConvertFrom-Json
$main = @{}
$extra = @{}
foreach ($game in $inputs.Games) {
    $main[$game.Game] = $game.MainSHA256
    $extra[$game.Game] = $game.AdditionalSHA256
}
$kit = @{
    Kit = "$current\Inputs\Operator"
    KitHash = '3A693C36AF84448C59FAFD64A65393A0E67A27D209BC32C3337177245F1E7F41'
}
```

Run the app and image tests before using a new source revision. Upgrade and rollback tests require an independently pinned older release supplied separately. A real driver test requires a reviewed driver archive. Add `-PreviewWindows` on a desktop where the executables are approved.

```powershell
& .\tools\Test-StationDesk.ps1 -Release $apps -ReceiptSHA256 $releasePin
```

## Seal and assemble

Use a new private work directory under a pre-existing, access-controlled parent. The following example starts from the approved original pilot only. `New-StationBase18.ps1` validates the pilot digest, removes narrowly identified lab launcher caches from a disposable copy, checks protected locations and exports one fresh index. Save the clean intermediate and independent digest. Reuse an existing clean intermediate only after verifying its independent digest.

```powershell
$private = 'C:\Build18'
$seal = & .\deployment\18-Rebuild\New-StationBase18.ps1 @kit -Source "$current\Inputs\Windows\Windows18.wim" -Work "$private\Seal"
$seal | Format-List
```

In this example both source collections are staged under `C:\Build18\Sources` using their original folder names. Never point either root at a complete player profile. The package digest below covers `Client\SHA256SUMS.txt`. Supply the entire Client folder.

```powershell
$build = @{
    Source = "$private\Seal\Clean18.wim"
    BaseHash = Read-Host 'Independent Clean18.wim SHA-256'
    Work = "$private\Candidate"
    ContentRoot = Join-Path "$private\Sources" $inputs.MainFolder
    AssetRoot = Join-Path "$private\Sources" $inputs.AdditionalFolder
    ManifestHashes = $main
    AssetHashes = $extra
    StudioRoot = "$apps\Client"
    StudioManifestSha256 = $client
}
$proof = & .\deployment\18-Rebuild\New-Windows18.ps1 @kit @build
if ($proof.Status -cne 'Verified offline' -or $proof.BaseOnly -or !$proof.IncludesGameAssets -or !$proof.PrivacyChecked -or $proof.StudioManifest -cne $client) { throw 'Stop and inspect the offline verification.' }
$receipt = "$private\Candidate\Build-Receipt.json"
if (Test-Path -LiteralPath $receipt) { throw 'Keep existing evidence.' }
[IO.File]::WriteAllText($receipt, ($proof | ConvertTo-Json -Depth 8))
Get-FileHash -LiteralPath $receipt
$proof | Format-List
```

The builder verifies source bytes, destinations, one User startup, shortcuts, Client integrity, privacy and defaults on the working image. It saves with integrity checking, remounts read-only and writes `GameFiles.sha256` beside `Windows18.wim`. Check all six source digests again and use the minimum disk size reported by your verified receipt.

## Prepare the data SSD

Record the WIM, Client, receipt and game-list hashes outside the SSD. Use an existing empty local staging parent. The normal copy requires space for another WIM.

```powershell
$wimPin = Read-Host 'Approved Windows18.wim SHA-256'
$proofPin = Read-Host 'Independent Build-Receipt.json SHA-256'
python -B tools\build_event18.py --wim "$private\Candidate\Windows18.wim" --sha256 $wimPin --client-sha256 $client --receipt $receipt --receipt-sha256 $proofPin --games "$private\Candidate\GameFiles.sha256" --output "$private\Media\Event"
if ($LASTEXITCODE) { throw 'Staging failed.' }
```

When retrieving the verified WIM from another build host, a single local copy can be used. Place only `Windows18.wim` under `Media\Ingest`. Change `--wim` to that file and add `--link-staged`. This option shares the same NTFS file between Ingest and Event. Keep both names read-only in use. They do not constitute independent backups.

Stage the resulting Event in a new directory on the approved Ventoy exFAT data SSD. Verify the complete file set and every byte, including the WIM, against the independently recorded manifest digest. Only then publish the folder as `\Event`. Leave any existing release intact. Keep the native WinPE key separate. Never place the private operator event, enrollment credentials, player accounts or local diagnostic logs on distribution media.

For the independent readback, point `--root` at the actual copy. Use the original private receipt and the media digest printed by the builder. Perform this check before adding the manuals. The verifier regenerates the small files from the reviewed templates, rejects missing or extra entries and streams the complete WIM. It never executes a media script.

```powershell
$mediaPin = Read-Host 'Independent Event manifest SHA-256'
$copy = Read-Host 'Full path to the copied Event folder'
python -B tools\verify_event18_copy.py --root $copy --media-sha256 $mediaPin --receipt $receipt --receipt-sha256 $proofPin --wim-sha256 $wimPin --client-sha256 $client
if ($LASTEXITCODE) { throw 'Do not publish this copy.' }
```


To include the two public PDFs, copy the [verified manuals](../../docs/releases/v4.1.0-rc12.fix15/manuals) to the media root next to the 15 generated files. Leave the PDF checksum list off the drive. Repeat the command with the same independent hashes and add `--with-manuals`. The verifier now requires exactly 17 files.

## Create a rehearsal worksheet

Generate a new worksheet for the approved app pair and offline receipt. Verify physical outcomes on the intended machines and leave untested cases open. Keep exported observations private. Organizer decisions and physical results are independent.

```powershell
python -B tools\build_stationdesk_review.py --apps $apps --release-sha256 $releasePin --receipt $receipt --receipt-sha256 $proofPin --wim-sha256 $wimPin --games "$private\Candidate\GameFiles.sha256" --output "$private\Media\Rehearsal.html"
if ($LASTEXITCODE) { throw 'Review the candidate inputs.' }
```

## Rehearse on an approved blank PC

Keep setup roles separate. Use the standard operator account on the management PC to install Server after Windows approval. Client is already installed on the image. The restricted **User** profile blocks `Install.exe`. Use the installed Client for player and enrollment workflows. Reserve separate Client installation and repair for authorized maintenance with administrator approval. If application control blocks a file, stop and resolve publisher approval before proceeding.

1. Confirm application policy, firmware, network reservations, actual hardware and backup status. Match the physical label, storage model and full serial to the ticket. The target must be an explicitly authorized empty RAW disk. A formatted or in-use disk is ineligible. Stop for any discrepancy. This procedure never includes clearing PC-01.
2. Start the verified native key in UEFI mode with Secure Boot enabled. Wait for wpeinit. Remove the key and connect the data SSD. Identify the exFAT volume with DiskPart `list volume` and `exit`. Run `E:\Event\Start.cmd` using the actual letter.
3. Check every disk at the console. The installer accepts additional internal NVMe or SATA disks. The Ventoy SSD must be the only USB disk. Leave W, S and R free. When multiple internal disks are visible, enter the number of the intended **ELIGIBLE** disk at inspection, even if only one is blank. Enter cancels. There is no default. An independent Deploy.cmd asks again. A single internal disk keeps the original flow. Check the physical model, capacity and full serial before confirming. Type the exact serial and then **DEPLOY N**, replacing N with the displayed disk number. The wizard never clears an existing layout. Stop on any ambiguity or hardware change. Keep all drives connected until shutdown. Assign one unused PC-01 through PC-15 label and use the masked local password prompts. Wait for all checks and account staging in that same WinPE session. Power off, detach the data SSD and use the UEFI boot menu to start the newly deployed disk if another disk could boot. Confirm the Windows disk serial matches the selected target and check that other disk layouts are intact.
4. Confirm the standard User desktop and launch **StationDesk Client**. Compare the image marker and package digest. Open **Administrator tools**, approve UAC and use **Deployment**. Review the public enrollment folder, wired adapter, seat, reserved addresses and complete management fingerprint. Run **Set up, enroll and verify**. After an export failure, reuse the enrolled identity with **Verify and export**.
5. On the [Server dashboard](../../management/Studio/README.md), open Deployment, review returned identities and compare every physical label, fingerprint, IP and adapter before trusting the station. Test both authorized sources, limited RDP and delayed SSH after two full cold starts. Verify boot, sound, Ethernet, TPM, Windows recovery, UAC, intended refresh, User notifications, wallpaper and Chrome startup and Home.
6. Pilot Windows and drivers on each hardware class in **Servicing**. Resolve device errors and pending restarts, then rescan. Keep approved offline recovery copies at the console. Do not rely on remote administration until storage and the wired adapter work locally.
7. Check assignment permissions. In **Games → Play and sign-in**, use **Choose by PC** and **Review mixed list** for a mixed event. Verify the derived assignments, list hash and recipients before publishing. Use the whole-room option only when all seats share the same sign-in model. Check explicit Steam logout and recovery on assigned seats. Complete official Steam, Epic and Riot sign-ins locally. Verify launcher discovery, any real patches, startup, play and restart. For additional games check the launcher status, handle prompts and restarts, then confirm completion in the launcher. Use **Rehearsal** to record manual steps, downloaded bytes and time. A full reinstall fails the preload test. Verify the actual CS2 preset, profile restoration and Join on a test server.

   **Pilot Riot setup on a spare before expanding.** RC12 Fix 15 includes the Fix 14 Client changes. Register VALORANT locally, let Riot install Vanguard and complete the required restarts. Staff handle genuine setup and update prompts.

   - Sign out of Riot and choose **Exit** from its tray icon. As the standard local **User**, open **StationDesk Client → Games → Play and sign-in → Prepare Riot** and confirm once. Follow the [Riot checks and rollback instructions](../../management/Studio/Games.md#prepare-riot-after-setup). Stop for review if the registration is unfamiliar.
   - Restart Windows. Confirm Riot stays closed at sign-in, then open **Riot Client** through StationDesk. Sign in without remembering the account, sign out, exit from the tray and relaunch. Check both launches for administrator prompts. Hold the seat if a prompt recurs. To roll back, close Riot fully and select **Undo Riot setup** in the same menu.

8. Test two distinct stations including protected play, cable changes, announcements, interruption and recovery. Expand only after those checks pass. Use the complete offline worksheet for the actual roster and extra seats. Keep each candidate's evidence and holds separate.

At handback, sign out and remove remembered player sessions. Close remote administration, withdraw access locally and verify it is closed. Retire only that station on Server. Unload the event key and test archive recovery separately.
