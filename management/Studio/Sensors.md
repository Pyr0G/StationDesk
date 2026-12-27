# Station sensor setup

Unavailable values appear as dashes. A running provider alone cannot prove healthy gameplay. Compare measurements against the actual game and physical display on an approved pilot before the event.

## Automatic frame capture in Fix 10

Use the Client package that includes the signed Intel PresentMon 2.6.1 x64 console and its license. On an enrolled PC, Client setup configures capture during installation or upgrade. On a new station, completing enrollment in the Client configures it. Check the setup result for a monitoring warning even if enrollment succeeded.

1. Sign in to Windows as the local **User**. A SYSTEM task starts PresentMon at sign-in. If User is already signed in when setup completes, capture starts immediately. You can close the StationDesk window.
2. Open **Monitoring** and check **Measurement sources**. The **StationDesk capture** row should change from **Automatic / waiting** or **Automatic / starting** to **Automatic / active**. On the desktop, FPS can still be blank.
3. Enter gameplay in CS2, VALORANT or Fortnite. After a few seconds, refresh **Monitoring**. Check **PresentMon** for the game name and sample count, then compare FPS, average frame time and p99 with gameplay. Close the game and start another supported title. Capture stays active across games while User remains signed in.

Frame capture is limited to the main game processes. Steam, Epic and Riot launchers, the Windows desktop and other games produce no frame measurements. Game menus can produce samples. StationDesk uses up to 240 recent frames from one process and swap chain, ignoring rows more than ten seconds old. FPS and mean frame time require ten valid frames. P99 requires 100. P99 is the frame time at or below which 99% of the measured frames finished.

Allow at least 1 GiB free on `C:\` at startup. Capture stops if free space falls below 512 MiB. For **Interrupted**, **Failed** or **Provider changed**, check disk space, the User session and the approved Client package. Close games and rerun Client setup to repair a missing task. Station withdrawal removes the managed task during cleanup. Check any cleanup warning locally.

The Client records frame timings for the three games through Windows ETW. It streams complete rows into `Current.csv` and `Previous.csv` under `C:\Program Files\StationDesk Data\Sensors\Automatic`. Each file holds at most 64 MiB. A new capture keeps the last file until its first complete row arrives. Only summaries and capture status go to the Server. Raw rows can include process IDs and swap chain addresses. Keep them private and review retained files after withdrawal.

## Pause, resume or use a manual capture

Close all games first. On the Server, select the station and choose **Management** then **Set idle** after confirming the player has finished. Open **Servicing** then **Frame capture**. A local administrator can also use these controls in the Client.

- **Stop capture** pauses automatic capture until **Start capture** or the next User sign-in. Confirm **Automatic / paused** in **Monitoring**. To resume, keep User signed in and choose **Start capture** before launching a game.
- On older or manual stations showing **Not cached**, use **Cache PresentMon** on the Server with an approved package. Caching alone leaves the station in manual mode. Once **Ready**, choose **Start capture** before launching the game. Allow at least 3 GiB free.
- Manual capture runs for ten minutes or until you choose **Stop capture** while idle. Each new run replaces the previous managed `C:\Program Files\StationDesk Data\Sensors\PresentMon.csv`. Archive it first if needed. After a lost connection, refresh the status before retrying. Leave unrelated ETW sessions running.

[Intel PresentMon console and license](https://github.com/GameTechDev/PresentMon/releases/tag/v2.6.1)

## Intel CPU and NVIDIA GPU setup

1. Install the approved graphics driver. In **Monitoring**, refresh and check the GPU model and both GPU sources. On a PC with Intel integrated graphics and one NVIDIA GPU, StationDesk prefers the NVIDIA card and reports the refresh rate of the active display.
2. Compare the GPU readings with `nvidia-smi` during gameplay. A supported NVIDIA driver supplies load and core temperature independently. For Arc and other GPUs, or when an NVIDIA value is missing, StationDesk checks the busiest Windows GPU engine and the temperature reported by the Windows display driver. Some drivers do not expose temperature. Duplicate adapters with identical PCI model IDs cannot be distinguished reliably by this probe.
3. Use a CPU sensor provider as described below. Verify CPU package temperature on one event PC in each hardware group, both as the player and through the Server. Leave unavailable readings open for review. The PresentMon console supplies frame timing separately.

## CPU temperature with HWiNFO64

Check the [HWiNFO license terms](https://www.hwinfo.com/licenses/) for the event before use. Commercial use of HWiNFO64 Pro requires an Engineer or Corporate license. The non-Pro commercial evaluation lasts 14 days. Install the approved HWiNFO64 package separately.

1. On the physical PC, open the Client's **Monitoring** page. In **Session**, choose **Copy log path** and then **Open HWiNFO64**. These buttons are available only in the Client. The launcher checks the publisher signature on `C:\Program Files\HWiNFO64\HWiNFO64.exe` or `C:\Program Files\HWiNFO\HWiNFO64.exe`. Have an administrator review the Windows UAC prompt. If HWiNFO64 is already running, open **Sensors** from its notification area icon.
2. Choose **Sensors-only**. Use English sensor labels, Celsius and a polling interval of one or two seconds. Use a comma or semicolon separator, the local 24-hour clock and a date such as `23.12.2026` or `2026-12-23`. The reader accepts ANSI or UTF-8 logs and decimal commas or points.
3. In the HWiNFO sensor window, select **Start Logging** manually. Paste `C:\ProgramData\StationDesk\Sensors\HWiNFO.csv` into the file name field and save. Leave logging active. The Client buttons only open the program and copy the path.
4. Refresh **Monitoring** on the Client and Server. Under **Measurement sources**, check **CPU temperature** for **HWiNFO**. Compare the reading with **CPU Package**, **CPU (Tctl/Tdie)**, **CPU (Tdie)** or **CPU Die (average)**. The CSV reader takes the highest matching value from the last complete row and rejects readings older than 15 seconds.

Automatic capture setup prepares `C:\ProgramData\StationDesk\Sensors` for manual logs. If a folder warning appears, ask an administrator to check ownership and permissions before logging. Use ordinary local folders without links. Limit write access to administrators and SYSTEM, with read access for the standard User. HWiNFO logs can grow beyond the PresentMon limits and include additional hardware details. Stop logging in HWiNFO before archiving the file and keep it private.

Minimize Sensors to keep recording in the background. After a restart, start HWiNFO logging manually again.

The automatic sensor worker checks the protected Sensors folder at capture startup and every 24 hours while running. Cleanup requires both creation and last write to be more than seven days old. It only recognizes HWiNFO and HWiNFO64 CSV logs with sensor data, including numbered and dated copies such as `HWiNFO (1).csv` and `HWiNFO-20261226-090000.csv`. It skips subfolders, links, read-only files, files in use and unrelated data. The standard filenames stay protected whenever HWiNFO is open. Completed logs that need longer retention belong outside this folder. This cleanup does not cap or rotate an active HWiNFO recording.

For HWiNFO64 7.33 or later, you can also enable **Shared Memory Support** in HWiNFO settings and leave Sensors running. StationDesk checks this feed before the CSV. If both readers have access, you can monitor CPU temperature without logging. Non-Pro shared memory switches off after 12 hours. Use the manual CSV steps if a reader lacks access or the feed expires.

StationDesk also checks local WMI from a running LibreHardwareMonitor or OpenHardwareMonitor instance. Only CPU package and die readings qualify. On single-adapter PCs, these providers and HWiNFO can fill missing GPU measurements. Sensor checks leave monitor settings unchanged.

## Management latency

The Server measures its own path to the station. The Client allows IPv4 echo requests only on the enrolled Ethernet adapter and IP from the registered management addresses. A zero means all three pings returned. If no pings return, the Server times a TCP connection to the enrolled SSH port and leaves a gap in ICMP loss. See **Measurement sources** for the method. Check in-game network telemetry separately for the path to a match server.

## External frame capture and timing

For an independently approved capture, pause managed capture first. Check again after each User sign-in because automatic capture resumes. Archive the previous external capture before starting another. PresentMon 2.6.1 can lock its own output file until capture ends. Use managed capture for live readings. For offline review, add these arguments after the quoted path to the signed Intel console in a shortcut.

    --process_name cs2.exe --process_name VALORANT-Win64-Shipping.exe --process_name FortniteClient-Win64-Shipping.exe --qpc_time --output_file "C:\ProgramData\StationDesk\Sensors\PresentMon.csv" --no_console_stats --timed 600 --terminate_after_timed

[Intel console command reference](https://github.com/GameTechDev/PresentMon/blob/v2.6.1/README-ConsoleApplication.md)

1. Start the shortcut with permission to capture ETW events and write to the log folder. If required, use **Run as administrator**. Leave the capture running.
2. Start one game locally and enter gameplay. If the external writer allows concurrent reads, refresh the dashboard and verify FPS, mean frame time and the 99th percentile against the active capture.
3. The client matches the live executable and process ID, separates swap chains, and uses the busiest recent stream. It accepts up to 240 valid intervals from the last ten seconds. FPS is 1,000 divided by mean frame time in milliseconds. It reports FPS and mean time after ten intervals, and the nearest-rank 99th percentile after 100.
4. Close the game or end the capture. After the last readings expire, refresh and check that frame data clears. A historical sample may remain visible in charts. For longer sessions adjust the capture duration and plan disk space.

The CSV requires `Application`, `ProcessID`, `SwapChainAddress`, `CPUStartQPC` and an interval column. The reader prefers `MsBetweenPresents`, then `FrameTime` or `MsBetweenAppStart` for other PresentMon versions. These are application timings. Monitor refresh, displayed frames and input latency are separate measurements.

## Readiness and privacy

**SSH errors and critical events** counts the last 24 hours on the station. A startup bind error and its matching fatal error can pass only if each pair came from the same sshd process at boot, the same address began listening within two minutes of that boot, and the current sshd service owns the only port 22 listener on that address. The administrator check verifies the enrollment address. The player check requires one matching active Ethernet address. Unrelated errors, missing evidence and uncertain recovery stay in review. The dashboard retains the count and recovery result. Event contents stay on the PC.

**Vanguard** shows **Running** when the driver and service are running. **Standby** means the vgk driver is running, the enabled vgc service stopped cleanly, and VALORANT is closed. Both states pass. A missing, disabled or failed component needs review. The Vanguard row follows live readings between readiness checks. A running game without confirmed protection triggers a separate live warning even if the player previously suppressed a Vanguard advisory.

The image label comes from a single line of up to 63 letters, digits, spaces, dots, underscores, plus or minus signs in `C:\Program Files\StationDesk\ImageVersion.txt`, starting with a letter or digit. Set it in the approved image build. A missing or malformed label produces **Unknown**. Verify the release hash through the deployment process.

**Account active** means the local User's Steam process ID matches its active-process marker with a nonzero active account. **Sign-in required** means the matching marker is zero. **Running** means the process is visible but the marker is unavailable or inconclusive. Confirm authentication and online access in Steam. The sensor does not read login files, return account identifiers or store credentials.

On a **Flexible** seat, **Event account** means the assigned Steam profile is active. **Personal account** means the active profile is outside the ten reviewed event profiles. This check cannot establish personal ownership. **Wrong account** means a different seat's event profile is active. StationDesk checks again before launching or joining CS2.

Game checks report default-path file presence and running processes. Validate each installation in its own launcher. Check the physical monitor and test actual gameplay after driver changes. A healthy Vanguard service and driver alone do not guarantee VALORANT can enter a match.
