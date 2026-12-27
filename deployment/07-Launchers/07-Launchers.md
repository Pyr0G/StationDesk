# 07-Launchers | Gaming station checklist

**Target** — Each of the 10–15 Windows 11 Pro PL PCs can run Counter-Strike 2, Fortnite and VALORANT under the standard local account `User`. Get the first 10 CS2 seats ready for 5v5 first.

**Status** — Planned. The last verified snapshot is `06-Software`. Check items only after testing. No game accounts belong in the Windows image.

## 1. Prepare the launchers

- [ ] Use a disposable copy of `06-Software` to test the [Steam](https://store.steampowered.com/about/?l=polish) and [Epic Games](https://store.epicgames.com/pl/download) installers. Record installer versions and publishers. Leave both clients signed out. Disable automatic startup and optional promotions where available.
- [ ] Reboot and check that each client opens under a standard account without an administrator prompt. Check the first launch again after applying the planned player restrictions. If a client fails, put its installer in the first-boot package and retest on hardware.
- [ ] Include the [official VALORANT installer](https://playvalorant.com/pl-pl/download/) in the first-boot package for every station. Install Riot Client, VALORANT and Vanguard on native Windows. [Riot does not support Vanguard in VMs](https://support.riotgames.com/en-us/riot/performance/error-van-138/).
- [ ] Apply only the tested changes to the reference VM. Keep `06-Software`. After a clean shutdown, save `07-Launchers` with no signed-in sessions, account files or player downloads.

## 2. Prepare the event SSD

Keep the Windows image, installers and game files in separate folders on the Ventoy SSD. Refresh game data before departure. Keep a second copy of the installers on the laptop.

| Launcher and game | How to prepare and test |
| --- | --- |
| Steam · Counter-Strike 2 | Test restoring current game files from the SSD, then verify them in Steam. For updates, [Steam LAN transfers](https://help.steampowered.com/en/faqs/view/46BD-6BA8-B012-CE43) require both clients online, compatible transfer settings and an idle, up-to-date sender. Finish transfers before the match. |
| Epic Games Launcher · Fortnite | Test the exact launcher build on a freshly deployed PC. [Launcher Preview supports scanning installed games](https://www.epicgames.com/help/c-32735058/a25489302). If it misses the files, time a [normal Epic installation](https://www.epicgames.com/help/c-39719500/a20224238?lang=en-US). Count any remaining download in the setup estimate. [Fortnite needs native Windows for this test](https://www.epicgames.com/help/c-34254770/c-38015632/can-i-run-fortnite-on-windows-parallels-or-other-non-native-operating-systems-on-pc-a25107496). |
| Riot Client · VALORANT | Test the official installation on the first physical PC. Budget for a full download until file reuse works on a second clean PC. Restart after Vanguard installation. Check [TPM 2.0 and UEFI Secure Boot](https://playvalorant.com/en-us/specs/) on Windows 11 and resolve any [additional Vanguard checks](https://support.riotgames.com/en-us/riot/performance/vanguard-security-requirements/). |

## 3. Prove the setup on two PCs

Use the first available physical station to test the full process. Repeat on a second fresh station before estimating the rest of the booth. Record the second PC's internet usage separately from SSD and LAN traffic.

| Game | First PC minutes | Second PC minutes | Second PC internet GB | Pass under User |
| --- | --- | --- | --- | --- |
| CS2 | | | | Join the local server and play a round |
| Fortnite | | | | Enter a playable session |
| VALORANT | | | | Enter the Practice Range after reboot |

- [ ] Verify the monitor refresh rate, game audio and mouse DPI under `User`. Confirm that all three games start without elevation after the final restrictions are applied.
- [ ] Sign out of each launcher, restart and verify the next player cannot resume the previous session. Keep installed game files. Check that the player reset restores the expected settings.
- [ ] Estimate remaining internet traffic by multiplying the measured GB per fresh PC by the number of unprepared PCs. If time is tight, finish CS2 on ten stations first, then complete Fortnite and VALORANT on every seat.
- [ ] If the laptop hosts the CS2 server, finish bulk transfers before the first match. Test 1v1, 2v2 and 5v5 before opening the booth.
