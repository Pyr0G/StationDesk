"""Build the public StationNet field guide from the repository's manual layout.

Run python -B tools/manuals/network.py with tools/manuals/requirements.txt.
Inputs are static operator instructions. No connected media or event data is read.
"""
from hashlib import sha256

from build import BOLD, H, INK, LEFT, LINE, Manual, RIGHT, ROOT, SLATE, SPAN, TEAL

DEST = ROOT / "docs/releases/v4.1.0-rc12.fix15.stationnet.1/manuals"


def contents(m):
    m.start("Field guide   /   Windows x64", "Network deployment and USB enrollment",
            "Use StationDesk Server to send one approved Windows image over wired Ethernet. After first boot, use a trusted USB drive to enroll each station and verify its identity on the laptop.")
    m.label(LEFT, 194, "Choose where to start", 15, BOLD, INK)
    m.label(RIGHT, 193, "Select a row to jump to that page", 10, BOLD, TEAL, "right")
    rows = [
        ["02", "Once per event", "Prepare the laptop, receiver kit and WinPE USB drive."],
        ["03", "One pilot seat", "Load WinPE and test 2 GiB of multicast data in RAM."],
        ["04", "Each batch", "Start the sender and authorize each target disk locally."],
        ["05", "Each station", "Verify Windows, stage accounts and check first boot."],
        ["06", "Once per event", "Load the management key and export the public folder."],
        ["07", "Each station", "Enroll the PC, verify the player and trust its identity."],
        ["08", "Room record", "Mark each checkpoint for up to 15 seats."],
    ]
    m.table(208, [50, 133, 334], ["Page", "When", "Task"], rows, 34)
    for index in range(len(rows)):
        top = 232 + index * 34
        m.c.linkRect("", f"p{index + 2}", (LEFT, H-top-34, RIGHT, H-top), relative=0, thickness=0)
    m.label(LEFT, 507, "Keep these three fingerprints separate", 15, BOLD, INK)
    for i, (name, detail) in enumerate((
        ("Kit", "Compare the receiver manifest on Server and in WinPE before imaging."),
        ("Event", "Compare the laptop's event key with the key shown in Client before enrollment."),
        ("Station", "Compare the PC's identity with the returned USB record before trusting it."),
    )):
        y = 528 + i * 49
        m.box(LEFT, y, SPAN, 0.6, LINE)
        m.label(LEFT, y+23, name, 11.6, BOLD, TEAL)
        m.paragraph(LEFT+72, y+23, detail, SPAN-72, 10.9, 13.5, SLATE)
    m.note("Start with one spare PC",
           "Confirm backups and physical disk serials before authorizing any deployment. A PC already at the correct User desktop can start on page 6. A pending enrollment alone does not require imaging.", True)


def prepare(m):
    m.steps("Once per event   /   Operator laptop", "Prepare the kit and boot drive",
            "Use the StationNet-enabled Server built from the current source. The original Fix 15 release predates StationNet. Prepare approved Stage 18 media and a native WinPE drive as described in the source guide.",
            [("Check the deployment inputs",
              "Use your verified Windows18.wim with the matching Client, Station Maintenance and approved receiver kit. Keep the image drive on the laptop. For build commands and media checks, open this file in the source checkout.",
              r"deployment\Network\README.md"),
             ("Connect the deployment network",
              "Use an isolated wired LAN. Connect AC power and keep the laptop awake. Check the wired IPv4 address in Command Prompt. Keep addresses stable. Use distinct physical seat labels from PC-01 through PC-15.",
              "ipconfig /all"),
             ("Open StationDesk Server > Deployment > StationNet",
              "Open the live Server. Choose Kit.pin from the approved local batch, or verify the active kit against your record. A Server built with your receiver template also offers Create kit. Confirm once if a new kit is needed."),
             ("Export the receiver to your trusted WinPE drive",
              "Click Export to USB. Match the letter, model and capacity. Confirm replacement only after checking both fingerprints. Wait for USB kit verified, then safely eject the boot drive. Leave the image drive connected."),
             ("Keep one receiver kit for the event",
              "Kit.pin identifies the manifest. The separate session.key grants access. Keep the laptop batch and USB under staff control. If you change kits, export again, reload every receiver and repeat the RAM test.")],
            ("Two exports serve different purposes",
             "StationNet > Export to USB updates the StationNet folder on an existing boot drive. After Windows starts, Event and enrollment > Export public USB folder writes a separate folder for management."))


def pilot(m):
    m.steps("One pilot seat   /   Laptop and WinPE", "Check multicast before disk writes",
            "This uncapped test can fill the LAN. Use an isolated network with one pilot. The test sends generated data and leaves the Windows image and target disk alone.",
            [("Laptop   /   Wait for READY",
              "Select the laptop's wired IPv4 address and tick only the pilot seat. Under Recipients click Multicast 2 GiB and confirm. Check READY and the intended seat. Leave the Server window open."),
             ("PC   /   Use the one-time UEFI boot menu",
              "Boot the native x64 WinPE USB with Secure Boot enabled. Wait for wpeinit. Run the command below using the USB's actual drive letter. E: is an example.",
              r"E:\StationNet\Load.cmd"),
             ("PC   /   Compare the complete kit SHA-256",
              "Check it against Server. After RAM kit verified, remove the USB drive and press Enter. The menu runs from RAM. Leave all external disks disconnected from this station."),
             ("PC   /   Choose 6 Test multicast 2 GiB",
              "Enter the physical seat label. Check the PC's wired IPv4 against ipconfig. Press Enter for laptop discovery or type its wired IPv4. On this approved LAN, type YES for temporary WinPE rules. Check the discovered sender."),
             ("Both   /   Require a passing result",
              "Look for PASS RAM multicast uncapped and the 2048 MiB result. Check repairs and rejected packets. If temporary rules were used, check Temporary rule removed after the test. Keep the PC in WinPE.")],
            ("If the test stops",
             "Check the selected adapter, seat, kit fingerprint, cabling and approved firewall policy. Repeat the test before attempting multicast. Keep the same Server session, kit and Ethernet address after a pass."), True)


def deploy(m):
    m.steps("Each batch   /   Laptop, then every target PC", "Start the sender and confirm each disk",
            "For a first deployment select just the pilot. For a batch, load the same kit on each PC as on page 3. Remove the USB from every target after RAM verification. Assign each seat only once.",
            [("Laptop   /   Choose the batch before starting",
              "Select only the intended seats. Under Send Windows choose Windows18.wim from the approved Event folder. Leave TCP only clear for automatic multicast. Set the approved Mbps cap or choose Uncapped on an isolated LAN."),
             ("Laptop   /   Click Review and start sender",
              "Check the image, wired IPv4, recipients, transport and rate. Confirm. Wait for the full source SHA-256 check to pass and READY to appear before selecting Deploy Windows on a PC."),
             ("Each PC   /   Choose 2 Inspect local disks",
              "Require one eligible, healthy RAW internal NVMe or SATA disk. Compare the number, model, capacity and full serial with the physical inventory. Confirm the disk meets the kit's staging requirement and backups are complete."),
             ("Each PC   /   Choose 3 Deploy Windows",
              "Enter its seat and wired IPv4. Press Enter for automatic transport and again for discovery. Use YES for approved temporary rules. Check the sender address and probe result. Expect multicast + TCP repair on the tested path."),
             ("Each PC   /   Authorize only the verified target",
              "Recheck the label, disk number and full serial. Type the full serial locally. Only if approved, type the displayed DEPLOY N phrase with the actual disk number. This partitions and formats that disk before the image arrives.")],
            ("Stop on any mismatch",
             "Do not clear a protected disk to force eligibility. If a target is missing, uncertain or unexpectedly using TCP, investigate before confirming it. The sender waits for all selected seats to join."), True)


def first_boot(m):
    m.steps("Each station   /   WinPE to Windows", "Verify the installation and first boot",
            "Keep power, Ethernet and the laptop's image source connected. Stay with each station until accounts are staged. Transfer completion is only the first checkpoint.",
            [("Laptop   /   Track JOINED and each transfer",
              "Check the joined count. UDP identifies multicast. TCP repairs can fill missing data while multicast continues. TCP unicast sends an individual copy. At 100% acknowledged, wait for the station's local readback result."),
             ("PC   /   Wait for PASS Deployment verified",
              "Check the staged image SHA-256 and temporary rule removal. Allow image checks, DISM application and installed file checks to finish. Require the local PASS message for the correct seat before continuing."),
             ("PC   /   Choose 4 Stage accounts",
              "Stay in this WinPE session. Confirm the assigned physical seat when prompted. Enter the event Administrator password twice locally. Keep it private. Check for Staged and verified and option 5."),
             ("PC   /   Choose 5 Power off",
              "Wait until the PC shuts down completely. Leave the boot USB disconnected. Start Windows Boot Manager on the internal disk. Keep the station under staff control through setup and automatic restarts."),
             ("PC   /   Check the User desktop",
              "Confirm automatic sign-in and the player picture. Open Command Prompt and run the two commands below. For the PC-01 example, expect PC-01 and pc-01\\user. Keep User signed in and Ethernet connected.",
              "hostname && whoami")],
            ("Interrupted deployment",
             "Keep an incomplete station in WinPE. Record the last message and isolate the seat for recovery. Do not retry, clear the target or boot a partially installed disk. A successful sender result alone cannot confirm setup."), True)


def event(m):
    m.steps("Once per event   /   Operator laptop", "Export the management identity",
            "A new Windows desktop can still be pending in Server. Imaging installs the PC. Enrollment connects the station to the intended event and lets Server verify its identity.",
            [("Check the laptop's management link",
              "Open Deployment > Event and enrollment. Click Check prerequisites. Require OpenSSH, SFTP and the authentication agent. Confirm the reserved Ethernet IPv4 on the laptop and any approved Wi-Fi reservation.",
              "ipconfig /all"),
             ("Review the existing event or create one",
              "If Event workspace shows the intended event, reuse it. Otherwise, for a new event enter the reserved Ethernet IPv4. Clear unused Wi-Fi and CS2 fields. Include only approved management addresses and the intended CS2 endpoint."),
             ("For a new event, click Create event > Confirm",
              "Enter a new nonempty passphrase twice in the OpenSSH prompt. Keep it separate from station Administrator credentials. Store it privately. Keep the event private key on the laptop."),
             ("Load the event key",
              "Choose Load event key and enter the passphrase locally. If Unload key is already visible, leave it loaded. Check the management link, saved addresses and CS2 destination. Keep the full event fingerprint handy."),
             ("Export the public folder to USB",
              "Connect a trusted USB drive. Click Export public USB folder and select the drive root. If using the WinPE key, leave its StationNet folder intact. Note the new folder name, then safely eject the drive.",
              "Station-Enrollment-YYYYMMDD-HHMMSS")],
            ("Keep the USB under staff control",
             "The enrollment folder carries public event files and returned station identities. A WinPE drive also holds the private receiver key. Never give it to players or publish its contents."))


def trust(m):
    m.steps("Each station   /   Windows Client, then laptop", "Enroll, verify and trust the seat",
            "Use the same public event folder for the batch. Keep station identities in a private operator record. Check each seat locally before accepting it on the laptop.",
            [("PC   /   Check Ethernet and open administrator tools",
              "At the User desktop, confirm the wired IPv4 and MAC address. Insert the USB without rebooting. Open StationDesk Client > Deployment > Open administrator tools. Approve with the local Administrator credentials.",
              "ipconfig /all"),
             ("PC   /   Check the event before enrollment",
              "Choose Deployment > Review public folder. Select the exported Station-Enrollment folder. Compare the full event fingerprint, laptop addresses and any CS2 endpoint to Server. Match the seat, wired IP and MAC."),
             ("PC   /   Enroll once and verify",
              "For the matched adapter choose Set up, enroll and verify > Confirm. Then click Verify station. Record the full station fingerprint, seat, IP and MAC from Station identity. If already enrolled, verify the existing identity first."),
             ("PC   /   Verify the player and return the identity",
              "Close administrator tools. As User choose Management > Verify player. Check the USB folder for the seat file, such as PC-01.json. If only export failed, use Verify and export in administrator tools. Safely return the USB to the laptop."),
             ("Laptop   /   Trust each matching identity",
              "Under Deployment > Event and enrollment > Trust stations, click Inspect folder. Select the returned folder. Compare all four station details with your record. Only for a full match, click Trust for that seat and confirm.")],
            ("Finish at Overview > Refresh",
             "Check Online, the User session and the expected management link. If Review appears, inspect diagnostics before clearing the station for play. A successful trust check does not establish game readiness."))


def worksheet(m):
    m.start("Room record   /   One line per physical seat", "Track deployment and enrollment",
            "Mark each completed checkpoint. Use P for pass, F for failure, H for hold and a dash for unused seats. Record detailed exceptions in a private log. Keep credentials and hardware identifiers off this sheet.")
    m.label(LEFT, 196, "Batch  _____________________     Date  ________________     RAM test  ________________", 11, BOLD, INK)
    m.table(216, [58, 60, 67, 55, 60, 52, 50, 51, 65],
            ["Seat", "Disk", "Image", "Install", "Account", "Boot", "Client", "Trust", "Online"],
            [[f"PC-{i:02}"] for i in range(1, 16)], 24)
    m.paragraph(LEFT, 624,
                "Disk covers authorized inspection. Image covers transfer and readback. Install requires the local deployment PASS. Account requires verified staging. Boot requires the correct User and hostname. Client covers both local checks. Trust requires a fingerprint match. Online requires fresh readings.",
                SPAN, 10.8, 14.2, SLATE)
    m.note("Keep exceptions visible",
           "A failed or held checkpoint stays open until it has been checked again. Keep the affected seat out of service. Complete the separate physical and gameplay checks before admitting players.")


def generate():
    DEST.mkdir(parents=True, exist_ok=True)
    m = Manual(short=False, pages=8)
    m.title = "NETWORK DEPLOYMENT"
    m.c.setTitle("StationDesk | Network deployment and USB enrollment")
    m.c.setSubject("Public edition | Stage 18 | StationNet and station trust")
    for page in (contents, prepare, pilot, deploy, first_boot, event, trust, worksheet):
        page(m)
    if m.n != m.total:
        raise ValueError(f"Expected {m.total} pages, got {m.n}")
    m.c.save()
    path = DEST / "StationDesk-Network-Deployment.pdf"
    data = m.data.getvalue()
    path.write_bytes(data)
    record = f"{sha256(data).hexdigest().upper()}  {path.name}\n"
    (DEST / "Manuals.sha256").write_text(record, encoding="ascii", newline="\n")
    return record


if __name__ == "__main__":
    print(generate(), end="")
