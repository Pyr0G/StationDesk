# Prepare an event PC

Start with the [release record](README.md), [ASAP setup guide](releases/v4.1.0-rc12.fix15/manuals/StationDesk-RC12-ASAP.pdf) or [full manual](releases/v4.1.0-rc12.fix15/manuals/StationDesk-RC12-Full-Manual.pdf). This checklist assumes you already have approved deployment media and a matching Client. Windows and games are separate inputs. To try the apps without media, use [Preview](../README.md#try-it-without-connecting-a-pc).

Keep the approved `Steam-Seats.csv` on the organizer’s laptop. Use the same public release on both sides. Check [account modes](../management/Studio/Games.md#choose-a-sign-in-mode) before publishing a seat list.

## Choose the installation method

- **Wired batch** — follow the [StationNet guide](releases/v4.1.0-rc12.fix15.stationnet.1/manuals/StationDesk-Network-Deployment.pdf) and [kit preparation steps](../deployment/Network/README.md). Leave the image drive on the laptop. After first boot, create or resume the event and export the public USB folder as described in section 1. Continue with section 3. StationNet and the local media menu use different option numbers.
- **Direct USB installation** — follow sections 1 and 2, then continue with section 3.

## 1. Prepare the laptop and media

1. Open the matching StationDesk Server. In **Deployment → Event and enrollment**, load the intended event key. Create a new event only for a new roster. Check the laptop’s reserved addresses and active management link.
2. Select **Export public USB folder** and choose the trusted USB drive. For network deployment the enrollment folder can sit beside StationNet on the WinPE key. Keep the drive under operator control. Loading the key alone does not export the folder. Identify the correct `Station-Enrollment-*` directory. Keep the private key, passphrase and seat CSV on the laptop.
3. Confirm the label, model, capacity and complete serial of the authorized blank internal NVMe or SATA disk. Meet the minimum capacity reported by the verified image receipt. Stop if the target has partitions, its identity is uncertain or backups are incomplete.

## 2. Install Windows from the local data SSD

1. Connect Ethernet and the native WinPE key. Leave the data SSD disconnected. Boot the key in UEFI mode with Secure Boot enabled. Wait for `wpeinit` to finish.
2. Remove the WinPE key. Connect the Ventoy SSD directly as the only USB disk. At the command prompt run `diskpart`, `rescan`, `list volume`, then `exit`. Find the exFAT Ventoy volume by label and size.
3. Run `E:\Event\Start.cmd` using the actual drive letter. Select **1 Inspect**. Match the source and eligible RAW target to the inventory. If anything differs, stop.
4. Choose **2 Deploy**. Allow the full image check to complete. Recheck the target before entering its full serial and the displayed `DEPLOY N` phrase. This authorizes partitioning and formatting the selected disk. Keep the drives connected until shutdown.
5. After **PASS Deployment verified**, run **3 Accounts** in the same session. Enter the assigned seat name twice and the administrator password twice locally. Wait for **Staged and verified**, then use **4 Power off**. Disconnect the SSD after shutdown and boot the internal disk.

## 3. Establish trust

1. Confirm automatic sign-in as **User**, the player picture and the correct seat name. Attach the trusted drive with the enrollment folder and open **StationDesk Client → Deployment → Open administrator tools**.
2. Under **Deployment**, review the public folder. Compare the full event fingerprint and laptop addresses with Server. Check the seat, Ethernet IP and MAC. Choose **Set up, enroll and verify** once. If only export failed, use **Verify and export**.
3. Run **Verify station**. Note the station fingerprint, IP and MAC locally. Close administrator tools and run **Management → Verify player** as User. Check for the returned seat JSON in the enrollment folder. Safely return the drive to the laptop.
4. In Server **Deployment → Event and enrollment → Trust stations**, choose **Inspect folder** for the returned folder or **Select identity** for one JSON file. Match the full **station** fingerprint, seat, IP and MAC before trusting it. Refresh **Overview** and confirm fresh readings for User.

## 4. Reach gameplay and hand over

Run **Diagnostics → Check event readiness**. Check restart status, graphics driver, refresh rate and wired link. Resolve blocking issues and confirm approved updates locally. Do not rely on a launcher file marker as proof of gameplay.

| Game | Discover the existing installation | Minimum play check |
| --- | --- | --- |
| CS2 | Steam library at `C:\Program Files (x86)\Steam`. Verify the approved Steam seat and list version in StationDesk. | Launch through StationDesk. Move and check audio on a practice map. |
| VALORANT | Riot parent `C:\Riot Games`. The game path ends in `VALORANT\live` once. Complete Vanguard setup and any required restart. | Move and fire in the Range. Check Vanguard is Running during play. |
| Fortnite | Epic parent `C:\Users\User\Epic Games`. Check Epic detects the existing Fortnite folder. | Spawn, move, listen and check textures after the first launch. |

If a launcher begins a sustained full download, pause it and check the library path. Handle genuine setup prompts locally. See [game setup and recovery](../management/Studio/Games.md) for details.

Sign out of the rehearsal accounts and close administrator windows. On Server, select the intended seat, choose **Management → Match protection → Protect** and confirm fresh **User** readings and **Protected**. An idle Steam sign-in reminder can be expected. Suppression only changes how an understood advisory counts in the current profile. Failures still count.

## 5. End the event

Remove remembered sessions, close launchers and remote sessions, then withdraw access locally using Client administrator tools. Restart and verify access is closed before retiring the matching identity on Server. Archive the event after the roster is retired. Keep real identities and logs out of the repository.
