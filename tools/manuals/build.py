"""Build the three public operator manuals with Python 3.11+ and reportlab==4.4.9.

Run python tools/manuals/build.py from the checkout. The PDFs use standard PDF
fonts and require no downloaded artwork, local profiles, or operational data.
"""
import hashlib
import json
from io import BytesIO
from pathlib import Path

from reportlab.lib.colors import HexColor
from reportlab.lib.pagesizes import A4
from reportlab.pdfbase.pdfmetrics import stringWidth
from reportlab.pdfgen.canvas import Canvas

ROOT = Path(__file__).resolve().parents[2]
DEST = ROOT / "docs/releases/v4.1.0-rc12.fix15/manuals"
W, H = A4
LEFT, RIGHT = 39, W - 39
SPAN = RIGHT - LEFT
INK, TEXT, SLATE = "#172033", "#28394E", "#476078"
LINE, PALE, PAPER = "#CFDBE5", "#F0F5F9", "#FFFFFF"
RED, CORAL, ROSE = "#A93A1A", "#FF905F", "#FFF2EB"
TEAL, MINT = "#00665E", "#E6F6F2"
REG, BOLD, MONO = "Helvetica", "Helvetica-Bold", "Courier-Bold"


def words(text, width, size, face=REG):
    lines = []
    line = ""
    for term in text.split():
        trial = f"{line} {term}".strip()
        if line and stringWidth(trial, face, size) > width:
            lines.append(line)
            line = term
        else:
            line = trial
    if line:
        lines.append(line)
    return lines


class Manual:
    def __init__(self, short, pages):
        self.data = BytesIO()
        self.c = Canvas(self.data, pagesize=A4, invariant=1, pageCompression=1)
        self.short = short
        self.title = "ASAP SETUP" if short else "OPERATOR MANUAL"
        self.total = pages
        self.n = 0
        self.c.setTitle(f"StationDesk 4.1 RC12 Fix 15 | {self.title}")
        self.c.setAuthor("StationDesk")
        self.c.setCreator("StationDesk manuals")
        self.c.setSubject("Public edition | Windows 11 | Field operations")

    def box(self, x, y, w, h, color):
        self.c.setFillColor(HexColor(color))
        self.c.rect(x, H-y-h, w, h, stroke=0, fill=1)

    def label(self, x, y, s, size=10, face=REG, color=TEXT, align="left"):
        length = stringWidth(s, face, size)
        if align == "right":
            x -= length
        elif align == "center":
            x -= length / 2
        if x < 1 or x + length > W-1:
            raise ValueError(f"Outside page {self.n}: {s}")
        self.c.setFillColor(HexColor(color))
        self.c.setFont(face, size)
        self.c.drawString(x, H-y, s)

    def paragraph(self, x, y, s, width, size=11.2, leading=15, color=TEXT):
        for line in words(s, width, size):
            if stringWidth(line, REG, size) > width:
                raise ValueError(f"Long word on page {self.n}: {line}")
            self.label(x, y, line, size, REG, color)
            y += leading
        return y

    def start(self, area, title, lead):
        if self.n:
            self.c.showPage()
        self.n += 1
        self.c.bookmarkPage(f"p{self.n}")
        self.c.addOutlineEntry(f"{self.n:02}  {title}", f"p{self.n}")
        self.box(0, 0, W, 50, INK)
        self.box(LEFT, 15, 22, 15, CORAL)
        self.box(LEFT+2, 17, 18, 11, INK)
        self.box(LEFT+10, 30, 2, 3, CORAL)
        self.box(LEFT+5, 33, 12, 2, CORAL)
        self.box(LEFT+5, 23, 3, 3, CORAL)
        self.box(LEFT+10, 21, 3, 5, CORAL)
        self.box(LEFT+15, 19, 3, 7, CORAL)
        self.label(LEFT+32, 31, "StationDesk", 15.5, BOLD, PAPER)
        self.label(RIGHT, 29, f"{self.title}     /     4.1 RC12 FIX 15", 9.5, BOLD, PAPER, "right")
        self.label(LEFT, 79, area.upper(), 9.3, BOLD, RED)
        self.label(RIGHT, 79, f"{self.n:02}   /   {self.total:02}", 10, BOLD, SLATE, "right")
        self.label(LEFT, 113, title, 25.5, BOLD, INK)
        end = self.paragraph(LEFT, 137, lead, SPAN, 11.6, 15.3, SLATE)
        if end > 187:
            raise ValueError(f"Intro too long on page {self.n}")
        self.box(LEFT, 791, SPAN, 0.7, LINE)
        self.label(LEFT, 811, "STATIONDESK    /    PUBLIC EDITION", 8.5, BOLD, SLATE)
        if not self.short and self.n > 1:
            self.label(W/2, 811, "Return to contents", 9.5, BOLD, TEAL, "center")
            self.c.linkRect("", "p1", (W/2-55, 20, W/2+55, 46), relative=0, thickness=0)
        self.label(RIGHT, 811, "F1    Open offline help", 9, REG, SLATE, "right")
        self.box(0, H-4, W*self.n/self.total, 4, CORAL)
        self.box(W*self.n/self.total, H-4, W*(1-self.n/self.total), 4, LINE)
        return max(172, end + 4)

    def note(self, title, body, warn=False):
        ink, fill = (RED, ROSE) if warn else (TEAL, MINT)
        self.box(LEFT, 693, SPAN, 80, fill)
        self.box(LEFT, 693, 3, 80, ink)
        self.label(LEFT+15, 714, title, 11.5, BOLD, ink)
        if self.paragraph(LEFT+15, 733, body, SPAN-30, 10.6, 13.8) > 777:
            raise ValueError(f"Callout too long on page {self.n}")

    def steps(self, area, title, lead, rows, note, warn=False):
        y = self.start(area, title, lead)
        heights = []
        for heading, body, *option in rows:
            h = 31 + 15.8 * len(words(body, SPAN-47, 11.35)) + 27 * len(option)
            heights.append(h)
        gap = (685-y-sum(heights)) / len(rows)
        if gap < -1:
            raise ValueError(f"Too much content on page {self.n} ({gap:.1f} per step)")
        for i, ((heading, body, *option), height) in enumerate(zip(rows, heights), 1):
            self.box(LEFT, y, SPAN, .68, LINE)
            point = y + 19 + gap*.35
            self.label(LEFT, point, f"{i:02}", 13.5, BOLD, RED)
            self.label(LEFT+45, point, heading, 13.2, BOLD, INK)
            end = self.paragraph(LEFT+45, point+18.5, body, SPAN-47, 11.35, 15.8)
            if option:
                self.box(LEFT+45, end-6, SPAN-45, 22, PALE)
                self.label(LEFT+53, end+9, option[0], 10.2, MONO, TEAL)
            y += height + gap
        self.note(*note, warn)

    def table(self, y, widths, headers, rows, height=28):
        widths = [v*SPAN/sum(widths) for v in widths]
        self.box(LEFT, y, SPAN, 24, INK)
        for i, row in enumerate([headers]+rows):
            x = LEFT
            if i:
                self.box(LEFT, y, SPAN, height, PALE if i % 2 else PAPER)
                self.box(LEFT, y+height, SPAN, .55, LINE)
            for k, width in enumerate(widths):
                if k < len(row):
                    face = BOLD if not i or not k else REG
                    size = 9.3 if not i else 10
                    if stringWidth(row[k], face, size) > width-12:
                        raise ValueError(f"Cell too long on page {self.n}: {row[k]}")
                    self.label(x+7, y+(16 if not i else height*.5+3), row[k], size, face,
                               PAPER if not i else TEXT)
                if i and k:
                    self.box(x, y, .5, height, LINE)
                x += width
            y += height if i else 24
        return y

    def save(self, suffix):
        if self.n != self.total:
            raise ValueError(f"{self.n} pages, expected {self.total}")
        self.c.save()
        path = DEST / f"StationDesk-RC12-{suffix}.pdf"
        path.write_bytes(self.data.getvalue())
        return f"{hashlib.sha256(self.data.getvalue()).hexdigest().upper()}  {path.name}\n"


def preparation(m):
    m.steps("01   /   Operator laptop", "Prepare the event laptop",
            "Use a compatible station with Station Maintenance or prepare your own verified Stage 18 media. Each public ZIP contains one app. Use Preview.exe for a simulated tour.",
            [("Check the two packages",
              "Place both ZIPs from one release in an empty folder. Open PowerShell there. Compare each SHA-256 with the approved value from a trusted source. Extract the packages to separate empty folders.",
              r"Get-FileHash -Algorithm SHA256 .\Server.zip, .\Client.zip"),
             ("Install Server under the operator profile",
              "Open the verified Server folder and run Install.exe. Check the role, path and digest. Start StationDesk Server and choose Deployment > Check prerequisites. Resolve every failed prerequisite."),
             ("Use the correct event",
              "Reuse the existing event. For a new one enter the reserved laptop Ethernet IPv4 and optional Wi-Fi IPv4. Leave the CS2 endpoint blank for practice. Choose Create event and enter a fresh passphrase twice in OpenSSH."),
             ("Load the key and export the public folder",
              "Click Load event key. Once loaded, click Export public USB folder and select a trusted data drive. Confirm the new folder contains Event.ini and operator_ed25519.pub. Keep the private key and roster on the laptop.",
              r"Station-Enrollment-YYYYMMDD-HHMMSS"),
             ("Identify the seat",
              "Match the seat label, wired address and MAC to the roster. A prepared image includes Client. On an existing compatible station, use Client's Install.exe as an authorized local administrator if needed, then skip to enrollment.")],
            ("Check application approval",
             "These packages are unsigned. If Windows blocks a file, stop and request a signed build or approval from your application control administrator. Keep Windows protections enabled."), True)


def install(m):
    m.steps("02   /   Optional Windows deployment", "Install on a blank disk",
            "Only use this page with an approved Event folder, independently verified media and a backed-up disk you have permission to erase. Neither ZIP includes Windows, games or WinPE.",
            [("Boot the native WinPE key   /   T0",
              "Connect Ethernet. With only the native WinPE USB key attached, start the clock at power-on and choose UEFI WinPE. Keep Secure Boot enabled. Wait for wpeinit to finish."),
             ("Find the data drive",
              "Remove the WinPE key. Attach the Ventoy SSD directly as the only USB disk. Run diskpart, rescan, list volume and exit on separate lines. Identify the exFAT volume by label and size. Substitute its letter for E below.",
              r"E:\Event\Start.cmd"),
             ("Choose 1 Inspect",
              "Ventoy must be SOURCE. Match the entire serial, model and capacity of the internal NVMe or SATA disk against inventory. Require ELIGIBLE blank RAW, at least 210 GiB, healthy and no partitions. Keep drives connected."),
             ("Choose 2 Deploy   /   T1",
              "Wait for the full image check. Recheck the target. Enter its complete serial including punctuation. Type the exact DEPLOY N phrase shown for that disk. This authorizes partitioning and formatting. Record T1 when you submit it."),
             ("Stage accounts and power off   /   T2",
              "After PASS Deployment verified, choose 3 Accounts in this session. Enter the seat name twice and local Administrator password twice. Wait for Staged and verified. Choose 4 Power off. Record T2. Once off, unplug Ventoy and boot the internal disk.")],
            ("Stop on any mismatch",
             "Never clear a disk to force eligibility. If verification or staging fails, stay in WinPE and record the error. Keep the drives connected until shutdown. Do not boot a partial installation."), True)


def enroll(m):
    m.steps("03   /   Station and laptop", "Establish two-way trust",
            "Check the event key at the physical station, then check the station key on the laptop. For an already enrolled seat use Verify station and review the existing identity first.",
            [("Confirm the player desktop   /   T3",
              "Check the standard User desktop, player picture and seat label. Open StationDesk Client. Record T3 when it responds. Insert the USB drive and choose Deployment > Open administrator tools. Approve locally."),
             ("Compare the event fingerprint",
              "In administrator tools select Deployment > Review public folder. Choose the folder exported for this event. Match the complete event fingerprint and laptop addresses with Server. Verify the seat, wired IPv4 and MAC."),
             ("Enroll once on the wired adapter",
              "Select Set up, enroll and verify and confirm. Read Latest result. Require successful verification and a returned identity such as PC-01.json. If only the export failed, use Verify and export on the existing identity."),
             ("Verify both local roles",
              "Choose Verify station. Keep the full station fingerprint, seat, IP and MAC available for comparison. Close administrator tools. As User choose Management > Verify player. Once both pass, safely return the USB drive to the laptop."),
             ("Trust the exact identity   /   T4",
              "On Server choose Deployment > Select identity. Open the returned JSON. Match the station fingerprint and every seat detail before clicking Trust and Confirm. Refresh Overview and check Monitoring > Session for fresh User readings. Record T4.")],
            ("Check readiness before play",
             "In Server > Diagnostics run Check event readiness. Resolve blocking faults and pending restarts. Confirm the wired link, services, GPU driver and refresh rate. After any restart, refresh the report and confirm the seat again."))


def play(m):
    m.steps("04   /   Required games", "Reach real gameplay",
            "Use the official launchers at the physical User desktop. Choose Client > Games > Play and sign-in. Test only the required titles. Exit one game before starting the next.",
            [("Publish the Steam plan before CS2",
              "Select the idle test seat only in Server. Choose Management > Set idle, then Games > Play and sign-in. For Flexible, select Review Flexible for all and the approved private Steam-Seats.csv. Confirm the digest, assignments and recipients. Click Confirm and recheck seats."),
             ("Counter-Strike 2   /   Steam library",
              "Use Open Steam and complete Steam Guard locally. Verify the Steam seat and list version. If Library offers Install, choose the library below and allow discovery. Once Play appears, use Launch CS2 in Client. Move and check audio on a practice map.",
              r"C:\Program Files (x86)\Steam"),
             ("VALORANT   /   Riot parent folder",
              r"Sign in with Remember me off. If asked, use Install Path and the parent below. Check VALORANT\live occurs once. Complete patches, Vanguard setup and requested restarts. Move and fire in the Range. Require Vanguard Running during play.",
              r"C:\Riot Games"),
             ("Fortnite   /   Epic parent folder",
              "In Epic Library choose Fortnite. If needed, select the existing parent below and let discovery finish. Staff should verify the publisher and setup path for any Easy Anti-Cheat prompt. Spawn into practice and check movement, audio and textures.",
              r"C:\Users\User\Epic Games"),
             ("Record each playable time",
              "Record when Play first appears and when control and sound work in each game. A launcher indicator alone cannot establish gameplay. Note restarts, errors and downloaded data.")],
            ("When discovery fails",
             "Pause a sustained full download without cancelling it. Verify the folder before retrying. For Invalid map, Stale list or Wrong account, check the approved list and actual Steam session before launch."), True)


def timing(m):
    m.start("05   /   Handover record", "Protect the seat and log the run",
            "Exit games and sign out of all rehearsal accounts. Close admin tools. On Server select only this seat, then Management > Match protection > Protect. Refresh Overview and check User.")
    m.label(LEFT, 191, "Seat ____________________      Date ____________________      Build ____________________", 11, BOLD)
    m.label(LEFT, 226, "Milestones", 15, BOLD, INK)
    m.table(239, [49, 336, 125], ["Mark", "Observation", "Elapsed  hh:mm:ss"],
            [["T0", "Power on with the native WinPE key.", "00:00:00"],
             ["T1", "Submit the confirmed DEPLOY phrase."],
             ["T2", "Choose Power off after verified staging."],
             ["T3", "Client responds on the User desktop."],
             ["T4", "Server shows fresh User readings."],
             ["T5", "The first required game shows Play."],
             ["T6", "First gameplay with movement and audio."],
             ["T7", "All required games pass. User is signed out of games and protected."]], 26)
    m.label(LEFT, 505, "Per-game times", 15, BOLD, INK)
    m.table(518, [104, 96, 93, 95, 117], ["Game", "Start setup", "Play", "First control", "Setup duration"],
            [["CS2"], ["VALORANT"], ["Fortnite"]], 30)
    m.label(LEFT, 659, "Result     READY  /  HOLD          Total _____________         Issue reference ___________________", 11, BOLD)
    m.note("Use one clock, including restarts and retries",
           "Setup duration is first control minus start setup. Total time is T7 minus T0. For a pre-imaged seat, start at T3 instead. Hold for any failed game, pending restart, repeated prompt or unresolved identity check.")


def index(m):
    m.start("Field guide   /   Contents", "Run a Windows event room",
            "Use the same public build on the operator laptop and compatible player PCs. Follow the setup path once per seat. Use the separate ASAP guide for a timed installation.")
    m.label(LEFT, 193, "Choose your route", 15.5, BOLD, INK)
    sections = [
        (2, "Prepare the laptop", "Check the packages and export the public key."),
        (3, "Optional Stage 18 media", "Deploy Windows only on an approved blank disk."),
        (4, "Connect each station", "Compare both fingerprints and verify fresh readings."),
        (5, "Start the required games", "Discover existing files and reach gameplay."),
        (6, "Steam and CS2", "Set sign-in rules, join a server and restore settings."),
        (7, "Riot and Epic", "Resolve launch prompts and verify anti-cheat."),
        (8, "Management", "Select recipients and control access during play."),
        (9, "Monitoring", "Check live charts and optional measurement sources."),
        (10, "Diagnostics", "Review risks, suppression and service recovery."),
        (11, "Servicing", "Qualify a pilot before updating more seats."),
        (12, "Feature checks", "Run the individual checks on pages 12-30."),
        (31, "Handover and decision", "Record timing, seat results and unresolved issues."),
        (34, "Close the event", "Withdraw access, retire seats and archive the event."),
    ]
    for i, (page, heading, body) in enumerate(sections):
        y = 207 + 33*i
        m.box(LEFT, y, SPAN, .65, LINE)
        m.label(LEFT, y+21, f"{page:02}", 11.4, BOLD, RED)
        m.label(LEFT+38, y+21, heading, 11.4, BOLD, INK)
        m.label(LEFT+204, y+21, body, 10.8, REG)
        m.c.linkRect("", f"p{page}", (LEFT, H-y-33, RIGHT, H-y), relative=0, thickness=0)
    m.label(LEFT, 662, "Select a row to open the corresponding page. PDF bookmarks cover each checklist.", 10.4, REG, SLATE)
    m.note("Before the first live run",
           "Preview uses sample data. For live use, supply your own authorized Windows 11 Pro environment, Station Maintenance files, launchers, games and event data. Back up the current installation and test on a spare seat first.")


def detail(m):
    m.steps("Games   /   Steam", "Choose a sign-in policy",
            "Confirm which profiles may play at each station. PC-01 through PC-05 form Team A and PC-06 through PC-10 form Team B. Extra seats PC-11 through PC-15 use Player sign-in.",
            [("Prepare a private UTF-8 list",
              "Use one row per playing seat. Store distinct 17-digit SteamID64 values as text or use numeric HTTPS Steam Community profile URLs. A blank assignment means Player. Keep credentials and session files separate.",
              "Seat,PublicProfileURL"),
             ("Choose the mode in Games > Play and sign-in",
              "Flexible permits the assigned account or a profile outside the ten-account list. It blocks other assigned profiles. Review Event only requires the assigned profile. Player sign-in for all requires an active session without comparing profiles."),
             ("Review before publishing",
              "Use Choose by PC for a mix. With the optional Mode column use Event, Flexible or Player. Flexible requires all ten event profiles. Check the version and recipients, publish and compare the list on every playing seat. Refresh after an account switch."),
             ("Check video and controls",
              "On a test profile close CS2 and confirm 13 of 13 quality fields match when using the supplied preset. Launch and check native resolution, refresh rate, right hand, jump on Space and wheel down, previous weapon on wheel up and 8x MSAA performance."),
             ("Join a match",
              "In Server > Deployment enter the approved private destination and port. Click Save CS2 server. With CS2 closed, select the idle seat in Games and choose Join. Wait up to two minutes. Verify the map and team selection in person before retrying.")],
            ("Restore the same profile",
             "Close CS2. Use Restore video for the active account. Use Remove default before Restore previous for managed startup files. Inspect any edited files individually. Reopen the game and check the actual menu values."))

    m.steps("Games   /   Riot and Epic", "Verify launcher recovery",
            "Complete official game and anti-cheat setup at the station. Test both launchers after a restart. Keep launcher updates separate from Windows servicing.",
            [("Check Epic discovery",
              "Check the installed launcher's scan options in Library settings. If discovery is still needed, select the existing parent and confirm the final path. Check Downloads or Pobierane. Record actual data transferred and the time to Play.",
              r"C:\Users\User\Epic Games\Fortnite"),
             ("Verify Fortnite beyond the lobby",
              "For a first-time Easy Anti-Cheat Service (EOS) prompt, have staff verify Epic Games as the publisher and the installer in Fortnite's EasyAntiCheat folder. Stop for unexpected prompts. Test movement and textures, exit normally, restart and repeat."),
             ("Recheck VALORANT",
              "Use Riot's Install Path folder button if needed. Let Riot complete repairs and Vanguard installation. Restart as requested. Sign in with Remember me off, enter the Range and check input, audio and Vanguard. Exit, sign out, then exit Riot from the tray.",
              r"C:\Riot Games\VALORANT\live"),
             ("If elevation returns on ordinary Riot launches",
              "On an authorized idle pilot, finish setup and exit Riot fully. In Client as User select Games > Play and sign-in > Prepare Riot. Check the proposed change. Stop for unknown versions or registration. A skipped change still needs a launch test."),
             ("Validate the result",
              "Restart, check that Riot stays closed and perform two ordinary launches as User. Sign out and exit the tray icon between attempts. For rollback, close the game and exit Riot fully before using Undo Riot setup.")],
            ("Record manual intervention",
             "Record discovery, repairs, patch bytes, launch time and the next launch after restart in Games > Rehearsal. Hold recurring approval prompts for investigation. Keep UAC and anti-cheat enabled."), True)

    m.steps("Management   /   Live seats", "Protect players during changes",
            "The focused station shows details. The highlighted recipients receive the action. Always compare both the selection and the final confirmation with your physical roster.",
            [("Start with one idle pilot",
              "Choose Clear, select one seat, then check its label, session and recent status. Confirm the player has finished, save work and close games. Under Match protection choose Set idle only for that seat."),
             ("Test an announcement and break",
              "Send a short rehearsal notice. Confirm it appears on the intended desktop, including accents. Test automatic return after a timed break. Start a second break and check that Esc dismisses it. Verify a protected seat refuses the break."),
             ("Check local personalization",
              "Preview a test wallpaper, send to an approved idle seat and check persistence. Use Restore original afterward. For Chrome, close the browser, review the User policy and verify actual startup and Alt+Home. The public default is https://example.org/ until customized."),
             ("Use remote tools deliberately",
              "Compare the Remote Desktop certificate before connecting. Return the player to the physical User session afterward. SSH and SFTP are separate administrator tools outside match protection. Close sessions and verify transferred files after a link change."),
             ("Restore protection",
              "Select the exact seats and choose Protect. Check fresh User readings and Protected. A game, stale data or a lost connection can also revoke idle permission. Recheck the state before any new action.")],
            ("Keep power actions supervised",
             "Check that work is saved. Review recipients and typed confirmations before restart or shutdown. When an action loses contact, check its actual outcome before sending another request."), True)

    m.steps("Monitoring   /   Both applications", "Read a live graph",
            "Choose the same seat in Client and Server. Compare timestamps and units before interpreting a change. The dashboard normally polls every 30 seconds.",
            [("Check the session and source",
              "Refresh Monitoring and confirm User and the expected game. Open Measurement sources. Compare CPU, free RAM, disk, graphics and uptime with Windows. A dash means the reading is unavailable."),
             ("Inspect the trend",
              "Collect several samples at idle and under game load. Compare the low and high values with plotted points. Hover near the line to read the sample. Check the color fill and gaps in both applications. Do not infer a temperature of zero from missing data."),
             ("Check temperatures",
              "Use an approved HWiNFO CSV or compatible local hardware monitor. Compare the reported CPU package or die temperature with the provider. Confirm availability again under the standard User and on Server."),
             ("Check frame measurements",
              "PresentMon is optional and supplied separately. Follow F1 > Sensors for the approved provider and capture method. Compare FPS, mean frame time and p99 in a supported game. Close it and check that old readings expire."),
             ("Export the evidence",
              "The plot covers 60 samples. CSV can include up to 240 points. Check the station and event on export. Check a reboot or lost connection against a fresh reading before treating a historical point as current.")],
            ("What a frame sample can tell you",
             "A menu can generate frames. Check motion, sound, textures and input on the physical display. Compare a busy section of gameplay to a quiet one, then retain only the observations required for the event."))

    m.steps("Diagnostics   /   Fix 15", "Investigate a review",
            "Choose Diagnostics > Run diagnostics in Client. In Server choose Diagnostics > Check event readiness. Check the report time and compare the selected seat across both applications.",
            [("Read the entire report",
              "PASS covers the evidence shown. REVIEW needs investigation. Resolve every FAIL before play. Compare registered labels against the room inventory. Deep reports expire after ten minutes and live readings become stale after two."),
             ("Check SSH startup",
              "The 24-hour count may include a boot-time bind failure. A recovered result requires matching startup errors, recovery on the same address within two minutes and a verified current sshd listener. For other cases inspect OpenSSH/Admin locally."),
             ("Compare Vanguard with actual play",
              "Running requires both the driver and service. Standby can pass with VALORANT closed when the driver is loaded and the enabled service stopped cleanly. If the game runs without verified protection, stop play and review Riot setup."),
             ("Suppress only a known advisory",
              "Record the reason and select Suppress beside an eligible REVIEW. The choice affects the named PC in the current Windows profile only. The test still runs, its result remains in reports and failures always count."),
             ("Check the reversal",
              "Choose Restore and rerun diagnostics. Compare fresh local and central reports and any live warnings. Resolve new hardware, display, restart or security issues before approving handover.")],
            ("A missing reading needs a separate check",
             "A tray icon alone cannot confirm the driver and the service. A successful SSH poll cannot explain every logged error. Preserve the evidence locally and investigate any unresolved condition."))

    m.steps("Servicing   /   Idle pilot", "Qualify a hardware group",
            "Schedule maintenance outside play. Start with one approved test seat per hardware combination, a local operator and a known working recovery package.",
            [("Save the baseline",
              "Close games, launchers and maintenance. Keep Ethernet connected and User signed in. Choose Servicing > Hardware inventory and export the board revision, IDs, driver versions and device faults privately."),
             ("Scan Windows Update",
              "Check source, policy, KB, revision, classification, deadlines and matching device. Repeat an expired, failed or incomplete scan. Give firmware, storage, network, interactive or uncertain updates to the local operator."),
             ("Approve the pilot",
              "Set only the pilot idle. Compare the proposed revision with the inventory. Check the approved publisher and hash of any offline package. Retain the previous driver. Check History and wait for a definite result before approving a restart."),
             ("Reconcile after a restart",
              "Refresh Overview, rescan, and check the driver actually in use. Recheck faults, wired access, display refresh, audio, input, gameplay and anti-cheat. Perform two full cold starts. Verify automatic User sign-in and management each time."),
             ("Expand only after a pass",
              "With fresh evidence, use Confirm physical pilot checks. Review the matching recipients in Roll out to selection. Pause rollout on failure. An installation already in progress may finish. Reconcile before resuming.")],
            ("Keep Windows deadlines in view",
             "Windows can enforce its own restart deadlines. If you used Exclude drivers temporarily, use Restore driver policy after maintenance and verify the effective setting again."), True)


def closeout(m):
    m.steps("Closeout   /   After all live checks", "Withdraw and archive safely",
            "Complete live tests and evidence exports before removing access. Keep the station under local supervision until you have verified that remote access has ended.",
            [("Restore the player environment",
              "Save work, finish pending jobs and export the required reports privately. Restore managed defaults, video, wallpaper and temporary policies. Sign out of Steam, Riot and Epic and remove only authorized rehearsal sessions. Close launchers, Chrome and remote sessions."),
             ("Withdraw at the physical station",
              "Open Client > Administrator tools > Deployment > End of event > Withdraw access. Check the seat and confirm. Read the result. If necessary resolve the listed issue and use Retry previous event cleanup. Restart with Ethernet connected."),
             ("Verify closure from both sides",
              "At the restarted PC confirm OpenSSH SSH Server is stopped and disabled and Remote Desktop is off. With the station online, check that the previously approved laptop cannot connect by SSH or RDP. A timeout alone is inconclusive."),
             ("Retire the exact identity",
              "On Server choose Deployment > Registered stations. Compare the label and fingerprint, click Retire and confirm. Repeat only for withdrawn seats. Reopen the dashboard and verify an empty roster."),
             ("Close the event on the laptop",
              "Choose Deployment > Unload key, then Archive event. Verify the event is inactive and the protected local archive exists. Keep separate operational evidence. Use Restore archive only for a trusted interrupted event with verified hosts.")],
            ("Keep archived data private",
             "Back up the protected archive under your retention policy. Never publish keys, identities, seat lists or live evidence. Reimaging a seat changes its identity. Verify both fingerprints before using the replacement."))


# Split by test ID so an added or missing test cannot silently shift a heading.
SECTIONS = [
    ("T01", "P03", "Sign-in and game inventory"),
    ("P04", "C03", "Launchers and CS2 defaults"),
    ("D01", "W01", "Drivers and hardware"),
    ("W02", "W05", "Windows servicing"),
    ("M01", "M08", "Server setup and identities"),
    ("M09", "M16", "Targeting and live connections"),
    ("M17", "M24", "Messages and remote actions"),
    ("M25", "M32", "Game control and event closure"),
    ("U01", "U06", "Player desktop and Steam"),
    ("U07", "A02", "Launchers and permissions"),
    ("A03", "A09", "Local setup and access"),
    ("A10", "A15", "Identity and preset recovery"),
    ("S01", "S06", "Interface and sensor sources"),
    ("S07", "S12", "Alerts, charts and game signals"),
    ("S13", "S18", "Readiness and evidence"),
    ("G01", "G06", "Event workflows"),
    ("G07", "G12", "Recovery and personalization"),
    ("R01", "R04", "Release and media integrity"),
    ("R05", "R09", "Hardware and room rehearsal"),
]


def checks(m):
    tests = json.loads((ROOT / "docs/StationDesk-v4-Tests.json").read_text(encoding="utf-8-sig"))
    ids = [row["id"] for row in tests]
    if len(set(ids)) != 120 or len(ids) != 120:
        raise ValueError("Check the feature inventory against the manual")
    pos = 0
    for first, last, title in SECTIONS:
        rows = tests[pos:ids.index(last)+1]
        if not rows or rows[0]["id"] != first:
            raise ValueError(f"Check section {title}")
        pos += len(rows)
        area = f"Feature checks    /    {first} - {last}"
        y = m.start(area, title,
                    "Use an authorized pilot. Record P for pass, F for fail or B for blocked. Leave untested cases blank. Keep supporting evidence private. Save withdrawal and archive checks for the end.")
        m.label(LEFT, y+8, "SEAT OR BUILD   ___________________________          DATE   ______________          LOG   ____________", 9.7, BOLD, SLATE)
        y += 24
        x, width = LEFT+40, SPAN-91
        size = 11.25
        while size > 9.7:
            leading = size*1.25
            heights = [30 + leading*len(words(row["test"], width, size)) for row in rows]
            gap = (735-y-sum(heights))/len(rows)
            if gap > .25:
                break
            size -= .15
        if gap < 0:
            raise ValueError(f"Check section too large: {title}")
        for row, h in zip(rows, heights):
            m.box(LEFT, y, SPAN, .65, LINE)
            point = y+16+gap*.29
            header = row["name"].strip()
            head_size = min(11.9, width/stringWidth(header, BOLD, 1))
            if head_size < 10:
                raise ValueError(f"Shorten title: {header}")
            m.label(LEFT, point, row["id"], 10.6, BOLD, RED)
            m.label(x, point, header, head_size, BOLD, INK)
            m.paragraph(x, point+leading+2.5, row["test"], width, size, leading)
            m.box(RIGHT-33, point-10, 32, 25, LINE)
            m.box(RIGHT-32, point-9, 30, 23, PAPER)
            y += h + gap
        m.box(LEFT, 737, SPAN, .65, LINE)
        m.label(LEFT, 765, "Retest / issue reference   _______________________________________________________________", 10.4, REG, SLATE)
    if pos != len(tests):
        raise ValueError("Missing tests at end of checklist")


def matrix(m):
    m.start("Records   /   Station matrix", "Verify each physical seat",
            "Enter P, F or B per check. Mark unused seats in the final column. Match physical labels to the roster, and complete each row after checking the actual station.")
    m.table(184, [56, 49, 48, 57, 48, 59, 59, 66, 75],
            ["Seat", "Boot", "Link", "Local", "CS2", "Riot", "Epic", "Protect", "Log"],
            [[f"PC-{i:02}"] for i in range(1, 16)], 27)
    m.paragraph(LEFT, 643,
                "Boot covers two full cold starts. Link covers fresh User readings and both identity checks. Local covers the screen, input, audio and restarts. Confirm gameplay for each required title. Protect covers sign-out and match protection.",
                SPAN, 10.9, 14.5)
    m.note("Record the exception separately",
           "Reference the exact check ID, seat and observation in the private event log. Document any agreed exclusions. A protected seat still needs all required physical checks before handover.")


def decision(m):
    m.start("Records   /   Release decision", "Document the room test",
            "Complete one worksheet per pilot. Reference evidence by internal log ID. Leave personal information, credentials, actual hardware identifiers and network addresses off shared copies.")
    m.label(LEFT, 191, "Seat or group  _____________________     Build  _____________________     Date  ______________", 11, BOLD)
    m.label(LEFT, 232, "Game discovery and recovery", 15, BOLD, INK)
    m.table(244, [89, 134, 117, 172], ["Game", "Discovery / repair", "Patch size / time", "Launch after restart"],
            [["CS2"], ["VALORANT"], ["Fortnite"]], 37)
    m.label(LEFT, 420, "Issues and retests", 15, BOLD, INK)
    m.table(433, [91, 187, 111, 121], ["Check / seat", "Observed behavior", "Action", "Retest / log"],
            [[], [], []], 37)
    m.label(LEFT, 606, "Approvals", 15, BOLD, INK)
    m.label(LEFT, 633, "Decision    GO  /  HOLD          Approval reference ____________________          UTC ______________", 10.7)
    m.label(LEFT, 661, "Recovery media reference _______________________         Last verified ______________________", 10.7)
    m.note("Hold if evidence is missing",
           "Reconcile all 120 checks with your agreed scope. Require explicit acceptance for manual fallbacks. Resolve blockers and repeat failed tests. A successful single-seat rehearsal cannot establish full-room readiness.", True)


def build():
    DEST.mkdir(parents=True, exist_ok=True)
    records = []
    for short in (True, False):
        m = Manual(short, 5 if short else 34)
        if not short:
            index(m)
        preparation(m)
        install(m)
        enroll(m)
        play(m)
        if not short:
            detail(m)
            checks(m)
        timing(m)
        if not short:
            matrix(m)
            decision(m)
            closeout(m)
        records.append(m.save("ASAP" if short else "Full-Manual"))
    from network import generate
    generate()
    (DEST / "Manuals.sha256").write_text("".join(records), encoding="ascii", newline="\n")


if __name__ == "__main__":
    build()
