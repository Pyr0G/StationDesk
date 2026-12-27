# Games and Steam assignments

Use **Games** to prepare an idle station. Review the selected PCs separately from the seat whose details are open. Pending requests can expire. Refresh after an account switch, restart, new build or interrupted request. Keep login names, credentials, codes and session files off all deployment media.

## Choose a sign-in mode

- In **Games → Play and sign-in**, use **Review Flexible for all** with the reviewed ten-account CSV. This is the default for PC-01 through PC-10. Each seat accepts its assigned event account or any account outside the ten listed profiles. It blocks other seats' event accounts. StationDesk cannot verify who owns an outside account. Use one account at a time and sign out at handover.
- **Choose by PC** opens a draft without changing the recipients or the published list. Choose **Event only** on any seat that requires its assigned account. Use **Reset draft to all Flexible** to restore the default. To mix **Player only** seats with Event only, start with **Set all to Event only**. Flexible requires all ten event profiles and cannot share a list with blank player assignments on playing PCs.
- **Review Event only** keeps each playing seat on its assigned profile. **Player sign-in for all** removes all profile comparisons. PC-11 through PC-15 always use player sign-in.
- Check the source SHA-256, proposed assignments and recipients. Choose **Confirm and recheck seats** to publish. Use matching Server and Client builds before publishing Flexible. To migrate an older list with different mode names, import the original two-column source and review a new list. A new draft or app upgrade leaves existing assignments in place until you publish.
- **Review CSV unchanged** preserves an explicit list. Use UTF-8 with header `Seat,PublicProfileURL` and one row per playing PC. Use distinct 17-digit SteamID64 values or numeric HTTPS Steam Community profile links. A blank profile means player sign-in. Keep IDs as exact text. Flexible lists add a third column `Mode` with `Flexible`, `Event` or `Player`. PC-01 through PC-05 are Team A. PC-06 through PC-10 are Team B.
- Keep the same reviewed version on all playing PCs. New versions block remote CS2 actions on stations with an older list until those PCs are updated. To change one seat, prepare a new list for the room. Include the current choices for every other PC. Check the recipients, assignment type on each PC and proposed checksum before publishing.
- The administrator can also use **Import seat CSV** with the approved version and digest. Files stay under `C:\Program Files\StationDesk Data\Seats` outside the application. Older versions and conflicting content at the same version are refused. Publish a new reviewed version to correct the list.

## Steam and CS2 launch

1. On the User desktop use **Start with Windows** to set up the managed startup entry if needed. The image includes it. The helper defers to Steam's own Run entry when present. **Remove startup** removes only the managed entry. Check Startup Apps and confirm one Steam session after each of two full cold starts.
2. Open Steam and complete its official sign-in and Steam Guard locally. Steam controls remembered sessions. After explicit sign-out, sign in again through Steam. StationDesk never stores or replays credentials.
3. In **Overview → Active alerts**, **Steam sign-in required** means the running Steam client reports no active account. **Steam closed** means you should reopen Steam before checking the saved session. Refresh after an account switch. **Event account** means the assigned profile is active. **Personal account** means a Flexible seat detected an outside profile. **Wrong account** blocks CS2. Confirm access in Steam. **Player sign-in** requires an active account for CS2 without comparing it to an event ID. If the list is stale, invalid or unknown, review it first. Sign in at the player PC. Administrator RDP opens a separate Windows session.
4. Choose **Launch CS2** to start the game. To join a match, leave CS2 closed, select the idle PCs on the management server and choose **Join**. Check the destination and recipients before confirming. The player session rechecks the Steam account before launch. Approve any Steam prompt on the station.
5. With Fix 12 or later on both apps, allow up to two minutes for the Client to confirm the connection. **Connected** means the CS2 log reported a connection to the requested address and port. Confirm that the map loads and the player can choose a team. **Check in CS2** means the connection is unconfirmed, including when an older Client only reports sending the request to Steam. Check the station before trying again. The Server sends each request once. Changing the event address requires a new request.

Valve venue guidance https://partner.steamgames.com/doc/sitelicense/licensees/gettingstarted?language=english

## Launcher recognition and updates

**Check selected** on the server or **Check updates** locally reads the game registrations. **Current** means Valve reported the checked CS2 version as current. **Installed** records file or registration evidence. **Review** flags an unresolved check. Confirm Epic and Riot patches directly in their launchers. Normal status reads use local information.

**Prepare launcher updates** or local **Prepare updates** requests missing launchers for detected installations. The launcher controls downloads, consent and login. Keep the User session open. Epic and Riot game starts remain local.

For additional games, **Play and sign-in** reports Steam, Epic and Riot launcher status. Use the official launcher at the idle player PC to choose the game and manage downloads, patches, permissions, queues and restarts. A running launcher cannot confirm that another game has finished downloading. The operator should check the queue, free space and actual launch. Mark the seat protected for play even when the game is outside the three monitored titles.

**Auto maintenance / 1 h** on the User desktop runs immediately and every ten minutes for one hour while the app stays open. It stops for play, a failed cycle or manual cancellation. A launcher may keep downloading after maintenance ends. Check queues and free space before opening the booth.

- **CS2** uses app 730 in the default Steam library. Open Steam Downloads. Check CS2 properties, update priority and Installed Files. Verify integrity if discovery fails. An explicit version check can contact Valve at https://partner.steamgames.com/doc/webapi/ISteamApps#UpToDateCheck
- **Fortnite** looks first in `C:\Users\User\Epic Games\Fortnite` and then under Program Files. Confirm detection, Auto Update and Downloads in Epic Games Launcher. Review the installed launcher's scan options before accepting a new download. Epic guidance https://www.epicgames.com/help/c-32735058/a25489302
- **VALORANT** requires local registration and official Riot patching. On PC-01, choosing `C:\Riot Games` with the normal **Install Path** folder button produced `C:\Riot Games\VALORANT\live`. Check that the final path ends in a single `VALORANT\live`. Install Vanguard through Riot, complete the requested restarts and check background patch settings. Staff handle genuine installation and update prompts.

In **Rehearsal**, record discovery, a real patch, gameplay and the second launch after reboot against the actual seat and build. Enter time and downloaded data. A full replacement download fails preload. Mark unavailable tests blocked. Export observations separately from status. These records never mark the PC ready automatically.

## Prepare Riot after setup

Pilot **Fix 14** on PC-02 before using it on other seats. Install the approved Client update or deploy a rebuilt, verified image. Existing kits and images remain unchanged.

1. Finish Riot and Vanguard setup, including any required restart. Close VALORANT, sign out of Riot and choose **Exit** from the tray icon.
2. As the standard local **User**, open **StationDesk Client → Games → Play and sign-in → Prepare Riot**. Review the changes and confirm once. Stop for review if the Client reports an unfamiliar configuration.
3. Restart Windows. Check that Riot stays closed, then choose **Riot Client** in StationDesk. Sign in with **Remember me** unchecked, sign out, exit from the tray and relaunch. Check both launches for administrator prompts and verify gameplay as User. Hold the seat if a prompt recurs during ordinary use.
4. To roll back, close VALORANT and exit Riot fully. Select **Undo Riot setup** from the same menu.

Fix 14 checks for Riot Client `144.0.4.5436` and the Xbox Game Pass (XBGP) registration seen on PC-01. It removes only the recognized Riot startup entry for User. It changes the existing machine DWORD `State` from `3` to `1` only if two recent launches, including the latest, logged an elevation request for XBGP. Without that evidence it leaves state `3` and startup unchanged. Test a normal launch and record what happens.

The local undo record at `%LOCALAPPDATA%\StationDesk-RiotSetup-v1.txt` stores the seat and previous settings without account data. If a Riot update changes the build, registration or startup command, keep the record and review the new version before restoring anything. UAC, Vanguard and Steam stay unchanged. Riot launches as User.

On PC-01 the prompt stopped when the machine registration read `1`. The process that changed it is unknown. The PC-02 pilot tests whether directly applying this setting has the same effect.

## CS2 defaults and recovery

1. Use **Prepare preset** on the reviewed CS2 folder with `Player\event.cfg` and `Graphics\quality-only.txt`. Inspect the packaged settings, binds, quality controls and hash. The full event preset contains 153 settings, 19 binds and 13 graphics fields. Confirm the right hand, wheel switching, Caps Lock and F3 through F6 in a private match. F4 sends `!r` to chat.
2. Close games. Choose **Review and publish** for the selected idle PCs, or import the approved folder locally as Administrator. Check the package digest. **Roll back package** changes the available bundle. Check the active files separately.
3. **Apply / reset preset** writes the reviewed event.cfg. **Make default** manages an autoexec.cfg that runs it at startup. Custom startup files require review. The event image already includes both defaults. Use `exec event` in CS2 to reload the preset if needed.
4. With Fix 13 and the managed default on, sign in to Steam as the player and leave games closed. The User startup helper, the idle Client and StationDesk **Launch CS2** or **Join** can prepare video for the active Steam account. For a new profile, StationDesk creates a local CS2 video file from the approved quality settings. It never copies another player's profile. For an existing file it backs up the original and merges only approved quality fields, preserving display mode, resolution, refresh, aspect ratio and device settings. Server status checks are read-only.
5. To start CS2 directly from Steam, keep the Client open as the standard User. After each account switch, refresh **Games → Play and sign-in** and wait for **13 of 13 quality fields match** with the event preset. **New profile / video pending** means preparation is still needed. Alternatively use StationDesk **Launch CS2** or **Join** for a check before launch. The match count describes the local file. Check the actual video menu and 8x MSAA performance in game.
6. If you see **Missing video / review** or a change after application, check for local edits or a Steam Cloud conflict before using **Apply video**. **Restore video** opts that account out of automatic changes. **Restored / automatic video off** confirms the opt-out.
   A new file starts in borderless mode at the desktop size and refresh rate. StationDesk reads the local graphics adapter. If it cannot identify one active adapter, save video settings from CS2 once and close the game before retrying. When there was no previous video file, Restore removes only an unchanged StationDesk-created file. A later change by the game or player requires local review.
7. To undo the managed files, close CS2 and use **Remove default** before **Restore previous**. Check any files flagged as edited. Restoring a file cannot undo commands already executed in a running game. Verify settings again after restarting CS2.
