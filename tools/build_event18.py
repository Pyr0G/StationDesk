"""Stage a new Event folder from the reviewed single-index Windows image.

The command line requires the Client, game list and a pinned offline receipt.
Staging does not publish media or change disk partitions.
"""

from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import uuid

if __package__:
    from . import event18_receipt
else:
    import event18_receipt

ROOT = Path(__file__).resolve().parents[1]
MEDIA = ROOT / "deployment" / "16-DeploymentMedia"
FIELD_PE = ROOT / "management" / "Field" / "PE.ps1"
FIELD_PE_PIN = "5B49BB3CD51CA1E502B3A22C919E251411B13AEB114D691E010F2A8E45925D66"
WINDOWS_ONLY_PILOT = "2F031332F38357A71990CAFA3D27D1BE11A1BCED0F9AD5B0C891897AD8D704C5"
GIB = 1 << 30
BUFFER = 4 << 20
WORKING_GIB = 32
PARTITIONS_GIB = 4
ORIGINAL_WIM = "C6F41BFDA6DF5F0985D55CB29E8F9E062ED1634CEE9F6C9305D8383BFE6AFE3A"
# Fail closed on changes to the deployment, account and integrity templates.
PINS = {
    "Deploy-Station.ps1": "BF811C08ACF4C960788A07B191DC9B4EC15B41BCD8B77AE336144CABF40AC6A9",
    "Target.ps1": "2C435747CBDE1DC5961821CC9369C18C21FFF32C1CD1AB063E49E5C6750D13D1",
    "Test-StationBoot.ps1": "E4772D5326F972FF56356CFDFC161A6AD55949491CB61A19E39FE2831B82E68E",
    "Reference.sha256": "501C014F8C1750C73C3D1E7A35C6B7CCFA56D8AEA0033D8E308CB63DA9199855",
    "10-Accounts.ps1": "7EA418699724CC08FFA3EC592F6FD5249ADCD99FA264A50BDA2F9089941A8802",
    "Inspect.cmd": "9B6A11D7EBFDFC134DF2C67AC1238A15FD7F036B0D17022AA34FB48C3E2B2F04",
    "Deploy.cmd": "021284E3633A7220CA8EF1544C82417E7910F35BBEE39384E67AB7CBDCF10B01",
    "Accounts.cmd": "29F3B807E1FB9CD7EA0D0E093C0584D5F5D954D8B73DCC423F8709F90C3A7DEF",
}


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest().upper()


def check_path(path: Path, *, directory: bool = False) -> os.stat_result:
    if ".." in path.parts or (os.name == "nt" and (
        not re.fullmatch(r"[A-Za-z]:", path.drive)
        or any(":" in p or p.endswith((" ", ".")) for p in path.parts[1:])
    )):
        raise ValueError(f"Expected a plain local path: {path}")
    for part in (*reversed(path.parents), path):
        meta = part.lstat()
        if stat.S_ISLNK(meta.st_mode) or (
            getattr(meta, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
        ):
            raise ValueError(f"Link or junction: {part}")
    if not (stat.S_ISDIR if directory else stat.S_ISREG)(meta.st_mode):
        raise ValueError(f"Unexpected file type: {path}")
    return meta


def read_templates() -> dict[str, bytes]:
    files = {}
    locations = {
        "Target.ps1": MEDIA.parent / "18-Rebuild",
        "10-Accounts.ps1": MEDIA.parent / "10-Accounts",
        "Reference.sha256": MEDIA.parent / "13-PreCapture",
    }
    for name, pin in PINS.items():
        path = locations.get(name, MEDIA) / name
        check_path(path)
        data = path.read_bytes()
        if digest(data) != pin:
            raise ValueError(f"Review the changed deployment source before adapting {name}")
        if name.endswith(".cmd"):
            data = data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
        files[name] = data
    return files


def read_expanded_bytes(wim: Path) -> int:
    if os.name != "nt":
        raise ValueError("Build on Windows with the DISM PowerShell module.")
    ps = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    # Pass the path as data. The WIM was already checked against the supplied SHA-256.
    script = r"""
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
Import-Module "$PSHOME\Modules\Dism\Dism.psd1"
$images=@(Get-WindowsImage -ImagePath $env:EVENT18_IMAGE)
if ($images.Count -ne 1 -or $images[0].ImageIndex -ne 1) {throw 'Expected only image index 1.'}
$info=Get-WindowsImage -ImagePath $env:EVENT18_IMAGE -Index 1
[Console]::WriteLine([uint64]$info.ImageSize)
"""
    result = subprocess.run(
        [str(ps), "-NoProfile", "-NonInteractive", "-Command", script],
        env={**os.environ, "EVENT18_IMAGE": str(wim)}, capture_output=True, timeout=300,
    )
    if result.returncode or not result.stdout.strip().isdigit():
        raise ValueError("Cannot verify a single WIM index with DISM. Check the image and Windows administrator access.")
    return int(result.stdout.strip())


def required_gib(expanded: int) -> int:
    if type(expanded) is not int or not 0 < expanded <= (1 << 63) - 1 - 37 * GIB:
        raise ValueError("Invalid expanded image size")
    return max(128, (expanded + GIB - 1) // GIB + WORKING_GIB + PARTITIONS_GIB)


def guide(minimum: int, sha256: str, client: str = "", *, player_picture: bool = False) -> bytes:
    text = rf"""Event18   Windows 11 Pro PL   Single-image pilot
================================================
Use the trusted native WinPE key in UEFI mode with Secure Boot enabled.
After wpeinit finishes, replace the key with the operator's Ventoy SSD.
Use diskpart, rescan, list volume, exit. Replace E below with the exFAT
Ventoy letter. Never select, clean or format a disk in DiskPart.

Choosing a destination
Leave only the Ventoy USB and internal NVMe/SATA disks connected. The
destination must be an authorized, healthy, empty RAW disk with no partitions
and at least {minimum} GiB. Keep W:, S: and R: free. No existing layout is cleared.
With multiple internal disks, type the ELIGIBLE disk number at inspection,
even if just one qualifies. There is no default. Enter cancels. Check the
physical model, capacity and full serial. A single internal disk still
requires the full serial and DEPLOY confirmation. Do not change connections.
If another disk can boot, select the newly deployed disk in the UEFI boot
menu for first startup. Stop if the disks cannot be distinguished.

Guided setup (recommended)
Run E:\Event18\Start.cmd. Confirm each step in its dialog, or use the
console prompts if the dialogs are unavailable. Read the inspection result
before approving deployment. The console still asks for the full serial,
DEPLOY confirmation, PC label and password. The station GUI is already in
the image. Shut down only after accounts and station tools are verified.

Manual setup (use instead of the guided steps)
1. Run E:\Event18\Inspect.cmd. Compare the internal model, full serial and
   size with your inventory. An independent Deploy.cmd asks for the disk
   number again on a multi-disk PC. RAW does not establish permission.
   Confirm backups and explicit authorization for the physical target.
2. Run E:\Event18\Deploy.cmd only after verifying the media and target.
   Verify the full serial again and type the requested confirmation.
   Leave all disks connected. The complete WIM is checked before writing.
3. After PASS, run E:\Event18\Accounts.cmd in the same WinPE session.
   Assign an unused PC-01 through PC-15 label. Enter the local Administrator
   password only at the two masked prompts. Wait for Staged and verified.
   Keep the station under administrator control through setup and cleanup.
4. Run wpeutil shutdown. Disconnect the SSD after power-off.

After either procedure
   Start Windows and complete authorized setup prompts. On the User desktop run
   C:\Program Files\StationDesk Field\Field\Station.cmd as Administrator.
   Check Windows, drivers, display refresh and network reservations. Verify
   the event key and each laptop IP before enrollment. Test the trusted
   laptop connection, automatic sign-in after two cold starts and each game
   on physical hardware. Use the launcher to verify files and finish updates.

Stop on any error. Never boot an incomplete installation. Preserve the error
for operator review. Do not clear an existing disk or weaken firmware trust.

Expected Windows18.wim SHA-256
{sha256}
"""
    if client:
        text = text.replace("Single-image pilot", "StationDesk 4.1 single-image candidate")
        text = text.replace(
            r"C:\Program Files\StationDesk Field\Field\Station.cmd as Administrator.",
            "StationDesk Client from Start and choose Administrator tools. Verify\n"
            "   the image marker, client and game files before physical enrollment.",
        )
        text += f"\nExpected StationDesk Client manifest SHA-256\n{client}\n"
    if player_picture:
        text = text.replace("Event18", "Event")
        text += "\nCheck the StationDesk picture for local User after setup. Other accounts keep their own pictures.\n"
        text += (
            "\nFix 14 | After Riot and Vanguard setup and required restarts, sign out and exit\n"
            "Riot from the tray. As User open StationDesk Client > Games > Play and sign-in\n"
            "> Prepare Riot. Review once, then restart. Check two launches without elevation.\n"
            "Use Undo Riot setup there if needed. Keep genuine installer prompts enabled.\n"
        )
    return text.replace("\n", "\r\n").encode("ascii")


def applied_games(pin: str, count: int, length: int) -> str:
    """Verify installed bytes once before publishing the applied disk marker."""
    if not event18_receipt.HEX.fullmatch(pin) or count <= 0 or length <= 0:
        raise ValueError("Incomplete installed game verification data")
    return r"""    if ($FullGames){
        $list=Join-Path $PSScriptRoot 'GameFiles.sha256'
        if (([IO.File]::GetAttributes($list) -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileHash -LiteralPath $list).Hash -cne '__PIN__'){throw 'Installed game list changed.'}
        $rows=[IO.File]::ReadAllLines($list)
        if ($rows.Length -ne __COUNT__){throw 'Incomplete installed game list.'}
        $n=0; $bytes=0L; $seen=@{}
        Write-Host 'Checking all files for CS2, VALORANT and Fortnite. Keep the SSD attached.'
        foreach ($row in $rows) {
            if ($row -cnotmatch '^([A-F0-9]{64})  (0|[1-9][0-9]{0,17})  ([^\x00-\x1f:"/|?*<>]{1,256})\z'){throw 'Invalid installed game row.'}
            $pin=$Matches[1];$size=[long]$Matches[2];$name=$Matches[3]
            if ($seen.ContainsKey($name) -or $name -cnotmatch '^(?:Program Files \(x86\)\\Steam\\steamapps\\common\\Counter-Strike Global Offensive|Riot Games\\VALORANT\\live|Users\\User\\Epic Games\\Fortnite)\\'){
                throw 'Duplicate or unexpected installed game path.'
            }
            $seen[$name]=$true
            Test-ImageFile $name $pin
            if ([IO.FileInfo]::new("W:\$name").Length -ne $size){throw 'Game file size mismatch.'}
            $n++;$bytes+=$size
            if ($n % 100 -eq 0){Write-Host ("Verified {0} of {1} game files" -f $n,$rows.Length)}
        }
        if ($bytes -ne __LENGTH__L){throw 'Game installation size mismatch.'}
        Write-Host "PASS Verified $n installed game files and $bytes bytes."
    }
""".replace("__PIN__", pin).replace("__COUNT__", str(count)).replace("__LENGTH__", str(length))


def refresh_permissions() -> str:
    # Refreshed files in the portable WIM omit the build operator's local security
    # descriptors. Inherit from the sealed Program Files and game directories.
    # Run after all file checks, only on the newly applied offline volume.
    return r"""    if ($FullGames) {
        $paths=@()
        if ($hashes.ContainsKey('Studio\PresentMon\LICENSE.txt')) {$paths+="W:\$base\Studio\PresentMon"}
        foreach ($file in @('ImageVersion.txt','SHA256SUMS.txt')+@($hashes.Keys)) {
            $paths+="W:\$base\$file"
        }
        $paths+="W:\$cfg\event.cfg"
        foreach ($file in $paths) {
            & "$env:SystemRoot\System32\icacls.exe" $file /reset /q | Out-Null
            if ($LASTEXITCODE -ne 0) {throw "Unable to inherit the installed permissions for $file."}
        }
        Write-Host 'PASS Applied local folder permissions to verified StationDesk and CS2 defaults.'
    }
"""


def client_check(client: str, games: str = "", *, player_picture: bool = False) -> str:
    """Verify the applied volume before recording success and before staging accounts."""
    if not re.fullmatch(r"[A-F0-9]{64}", client):
        raise ValueError("Supply the independent SHA-256 of the approved Client/SHA256SUMS.txt.")
    startup = (b'@echo off\r\n'
               b'"C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" -NoLogo -NoProfile '
               b'-NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned '
               b'-File "C:\\Program Files\\StationDesk\\Studio\\SteamStartup.ps1"\r\n')
    version = digest(("Stage18-StationDesk-4.1-" + client[:16]).encode("ascii"))
    picture = ""
    if player_picture:
        picture = r"""    if (!$hashes.ContainsKey('Studio\PlayerPicture.ps1') -or
        $hashes['Studio\Mark.png'] -cne 'B58A65AFDC1108598E72754574458F2CC260A2101912AB394F1E4D027E7A2641') {
        throw 'Missing verified player picture helper or StationDesk icon.'
    }
"""
    return r"""function Test-AppliedStudio {
    param([switch]$FullGames)
    function Test-ImageFile([string]$Name,[string]$Pin) {
        $path='W:\'+$Name
        $dir='W:'
        foreach ($part in $Name.Split('\')){
            if (!$part -or $part -in '.','..' -or $part.Contains(':')){throw 'Unexpected client path.'}
            $dir+='\'+$part
            if ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link in the deployed client.'}
        }
        if (![IO.File]::Exists($path) -or ($Pin -and (Get-FileHash -LiteralPath $path).Hash -cne $Pin)) {throw "Deployed file failed verification $Name."}
    }
    $base='Program Files\StationDesk'
    Test-ImageFile "$base\SHA256SUMS.txt" '__CLIENT__'
    Test-ImageFile "$base\ImageVersion.txt" '__VERSION__'
    $hashes=@{}
    foreach ($row in [IO.File]::ReadAllLines("W:\$base\SHA256SUMS.txt")){
        if ($row -cnotmatch '^([0-9A-F]{64})  ((?:[A-Za-z0-9_-]+\\)*[A-Za-z0-9_.-]+)\z'){throw 'Invalid client verification record.'}
        $key=$Matches[2];$pin=$Matches[1]
        if ($hashes.ContainsKey($key) -or $key.Contains('..')){throw 'Ambiguous client verification record.'}
        Test-ImageFile "$base\$key" $pin
        $hashes[$key]=$pin
    }
    foreach ($key in 'StationDesk.Client.exe','Studio\App.ps1','Studio\Endpoint.ps1','Studio\SteamStartup.ps1',
            'Studio\FactoryBackup\original.json','Studio\Defaults\autoexec.cfg','Studio\Defaults\event.cfg'){
        if (!$hashes.ContainsKey($key)){throw 'Client image is incomplete.'}
    }
__PICTURE__    $cfg='Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\csgo\cfg'
    foreach ($name in 'event.cfg','autoexec.cfg'){Test-ImageFile "$cfg\$name" $hashes["Studio\Defaults\$name"]}
    Test-ImageFile 'Program Files\StationDesk Data\Games\original.json' $hashes['Studio\FactoryBackup\original.json']
    $startup='Users\User\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'
    Test-ImageFile "$startup\StationDesk Steam.cmd" '__STARTUP__'
    foreach ($dir in $startup,'ProgramData\Microsoft\Windows\Start Menu\Programs\Startup'){
        if (Test-Path -LiteralPath "W:\$dir"){
            foreach ($entry in Get-ChildItem -LiteralPath "W:\$dir" -Force) {
                if ($entry.Name -match 'Steam|StationDesk' -and $entry.FullName -ine "W:\$startup\StationDesk Steam.cmd"){throw 'Duplicate Steam startup.'}
            }
        }
    }
    foreach ($name in 'Users\Public\Desktop\StationDesk Client.lnk','ProgramData\Microsoft\Windows\Start Menu\Programs\StationDesk\StationDesk Client.lnk',
            'Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe',
            'Users\User\Epic Games\Fortnite\FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe',
            'Riot Games\VALORANT\live\ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe'){Test-ImageFile $name ''}
__GAMES____INHERIT__    Write-Host 'PASS Verified StationDesk Client, image version, defaults, startup and game paths.'
}
""".replace("__PICTURE__", picture).replace("__GAMES__", games).replace(
        "__INHERIT__", refresh_permissions() if player_picture and games else ""
    ).replace("__CLIENT__", client).replace("__VERSION__", version).replace("__STARTUP__", digest(startup))


def add_launcher(files: dict[str, bytes], sha256: str, client: str = "", *, player_picture: bool = False) -> None:
    """Reuse the reviewed WinPE dialogs and safeguards, without an extra GUI install."""
    check_path(FIELD_PE)
    template = FIELD_PE.read_bytes()
    if digest(template) != FIELD_PE_PIN:
        raise ValueError("Review the changed Field PE launcher before adapting Event18")
    pe = template.decode("ascii").replace("\r\n", "\n")

    def section(start: str, end: str) -> str:
        pos = pe.index(start)
        return pe[pos:pe.index(end, pos)]

    # Pin every small input independently of SHA256SUMS.txt. The pinned deployer
    # verifies the image length, expected SHA-256 and manifest before disk writes.
    pins = "\n".join(
        f'    Assert-PeItem "$media\\{name}" $false \'{digest(files[name])}\''
        for name in sorted(files)
    )
    launcher = (section("#requires", "function Get-PeKit")
                .replace("Stage 16", "Stage 18"))
    launcher += r"""function Invoke-PeStage([ValidateSet('Inspect','Deploy','Accounts')][string]$Mode) {
    Assert-PeItem $media $true
    Assert-PeItem "$media\SHA256SUMS.txt" $false
""" + pins + r"""
    & "$media\Deploy-Station.ps1" -Mode $Mode -Selection $selection | Out-Host
}

"""
    launcher += (section("function Assert-PeTarget", "function Install-PeStation")
                 .replace("    if (@(Get-Disk).Count -ne 2 -or", r"""    Assert-PeItem "$media\Target.ps1" $false '__TARGET_PIN__'
    . "$media\Target.ps1"
    Assert-StationInventoryStamp @(Get-Disk) $source.Number $disk.Number $selection.Stamp
    if ($selection.Stamp -cne $Record.Inventory -or $selection.Number -cne [string]$disk.Number -or
        $Record.Number -cne $selection.Number -or""")
                 .replace("__TARGET_PIN__", digest(files["Target.ps1"]))
                 .replace("Stage 16", "Stage 18").replace(ORIGINAL_WIM, sha256))
    launcher += section("function Stop-PeMachine", "function Start-FieldDeployment")
    flow = section("function Start-FieldDeployment", "    if (Confirm-PeStep '4   Station tools'")
    flow = flow.replace("    $payload=Get-PeKit $kit\n", "").replace("Event16", "Event18")
    flow = flow.replace(
        "'Only proceed for an authorized, empty RAW disk. Have you checked the physical inventory, "
        "backups and target serial? Confirm the exact serial and disk again in the console.'",
        '"Deploy to $($selection.Display)? Check the backup and physical serial. '
        'The console will require the full serial and DEPLOY $($selection.Number)."',
    )
    launcher += flow.replace(
        "    if (!(Confirm-PeStep '3   Accounts'",
        r"""    Assert-PeTarget $record
    $base='W:\Program Files\StationDesk Field'
    foreach ($dir in 'W:\Program Files',$base,"$base\Field","$base\Station","$base\SeatGames") {
        Assert-PeItem $dir $true
    }
    foreach ($name in 'Field\Station.cmd','Field\Station.ps1','Field\StationDesk.ps1','Field\View.xaml',
                      'Station\12-Management.ps1','SeatGames\Games.cmd','SeatGames\Games.ps1') {
        Assert-PeItem "$base\$name" $false
    }
    Write-Host 'PASS Embedded station tools located. No additional installation required.'
    if (!(Confirm-PeStep '3   Accounts'""",
    )
    if client:
        start = launcher.index(r"    $base='W:\Program Files\StationDesk Field'")
        end = launcher.index("    if (!(Confirm-PeStep '3   Accounts'", start)
        launcher = launcher[:start] + "    Test-AppliedStudio\n" + launcher[end:]
        launcher = launcher.replace("function Invoke-PeStage", client_check(client, player_picture=player_picture) + "function Invoke-PeStage", 1)
    launcher += (section("    Write-Host 'Keep this machine", "if ($PSScriptRoot -notmatch")
                 .replace("5   Power off", "4   Power off")
                 .replace("'Shut down now? After power-off detach the external SSD before starting Windows.'",
                          '"Shut down now? Detach the external SSD after power-off. '
                          'For first startup, choose the UEFI boot entry for $($selection.Display)."'))
    launcher += r"""if ($PSScriptRoot -notmatch '^[A-Z]:\\Event18\z') {throw 'Expected the Event18 folder at the root of the trusted SSD.'}
$media=$PSScriptRoot
$selection=@{}
Start-FieldDeployment
"""
    if "@(Get-Disk).Count -ne 2" in launcher or "$selection.Display" not in launcher:
        raise ValueError("Check guided target selection in the WinPE launcher")
    if player_picture:
        launcher = launcher.replace("Event18", "Event")
    files["Stage18.ps1"] = launcher.replace("\n", "\r\n").encode("ascii")
    # The chain runs Start.cmd -> Stage18.ps1 -> reviewed inputs. Only the
    # external manifest includes both launchers, avoiding a hash dependency cycle.
    start = r"""@echo off
setlocal
set "EVENT18_ROOT=%~dp0"
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy RemoteSigned -Command "$ErrorActionPreference='Stop'; $p=Join-Path $env:EVENT18_ROOT 'Stage18.ps1'; $f=Get-Item -LiteralPath $p -Force; if ($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (Get-FileHash -LiteralPath $p).Hash -cne '__PIN__') {throw 'Stage18 launcher mismatch.'}; & $p"
if errorlevel 1 (
  echo STOP. Review the error above. Never boot an incomplete installation.
  exit /b 1
)
exit /b 0
"""
    start = start.replace("__PIN__", digest(files["Stage18.ps1"]))
    files["Start.cmd"] = start.replace("\n", "\r\n").encode("ascii")


def bind_destination(deploy: str) -> str:
    """Keep the original Stage 16 fallback intact. Bind Stage 18 writes to the
    operator's selected disk even across the long WIM checks and account stage.
    """
    def replace(old: str, new: str, count: int = 1) -> None:
        nonlocal deploy
        if deploy.count(old) != count:
            raise ValueError(f"Review the deployment template at {old!r}")
        deploy = deploy.replace(old, new)

    replace("[string]$Mode='Inspect')", "[string]$Mode='Inspect',[hashtable]$Selection=@{})")
    replace("$target=Get-StationTarget -Disks $disks -Source $source.Number",
            """$target=Select-StationTarget -Disks $disks -Source $source.Number -Selection $Selection
$Selection.Display='disk {0} - {1} - {2} - {3:N1} GiB' -f $target.Number,$target.FriendlyName,$target.SerialNumber,($target.Size/1GB)""")
    replace("$current=Get-StationTarget -Disks @(Get-Disk) -Source $currentSource.Number",
            """$inventory=@(Get-Disk)
Assert-StationInventoryStamp $inventory $currentSource.Number $number $Selection.Stamp
$current=Get-StationTarget -Disks $inventory -Source $currentSource.Number -Number $number""")
    replace("foreach($letter in 'W','S','R'){Require (!(Test-Path",
            """$letters=@([IO.DriveInfo]::GetDrives() | ForEach-Object {$_.Name[0]})
foreach($letter in 'W','S','R'){Require ($letters -notcontains [char]$letter -and !(Test-Path""", 2)
    replace("    Require ($disks.Count -eq 2 -and", """    Assert-StationInventoryStamp $disks $source.Number $target.Number $record.Inventory
    if ($Selection.Count -gt 0) {
        Require ($Selection.Stamp -ceq $record.Inventory -and $Selection.Number -ceq $record.Number) 'Selection changed before account staging.'
    }
    Require ($record.Number -ceq [string]$target.Number -and $target.HealthStatus -eq 'Healthy' -and
        !$target.IsBoot -and !$target.IsSystem -and !$target.IsOffline -and !$target.IsReadOnly -and""")
    replace(r'    & "$PSScriptRoot\10-Accounts.ps1" -WindowsDrive W:',
            r"""    function Assert-AccountDestination {
        Assert-StationInventoryStamp @(Get-Disk) $source.Number $target.Number $record.Inventory
        Assert-StationIdentity $source (Get-MediaDisk)
        $volume=Get-Partition -DriveLetter W
        $accountDisk=$volume | Get-Disk
        Assert-StationIdentity $target $accountDisk
        Require ($volume.PartitionNumber -eq 3 -and [guid]$volume.Guid -eq [guid]$record.Partition -and
            [guid]$accountDisk.Guid -eq [guid]$record.Guid) 'The Windows volume changed during account setup.'
    }
    Assert-AccountDestination
    & "$PSScriptRoot\10-Accounts.ps1" -WindowsDrive W:
    Assert-AccountDestination""")
    # W, S, R all belong to the selected GPT. A letter alone cannot identify
    # a volume on another SSD, especially after WinPE rescans the bus.
    replace("$null=New-Item -ItemType Directory -Path 'W:\\Stage18-Scratch'",
            r"""function Assert-SelectedVolumes([switch]$RecoveryHidden) {
    Assert-StationInventoryStamp @(Get-Disk) $source.Number $number $Selection.Stamp
    Assert-StationIdentity $source (Get-MediaDisk)
    $windows=Get-Partition -DriveLetter W
    $recovery=if ($RecoveryHidden) {Get-Partition -DiskNumber $number -PartitionNumber 4}
              else {Get-Partition -DriveLetter R}
    Assert-StationIdentity $target ($windows | Get-Disk)
    Require ($windows.DiskNumber -eq $number -and $windows.PartitionNumber -eq 3 -and
        $windows.Guid -eq $parts[2].Guid -and $recovery.DiskNumber -eq $number -and
        $recovery.PartitionNumber -eq 4 -and $recovery.Guid -eq $parts[3].Guid -and
        ((& mountvol.exe S:\ /L | Out-String).Trim() -eq $efiPath)) 'Selected disk volume mapping changed. Stop.'
}
Assert-SelectedVolumes
$null=New-Item -ItemType Directory -Path 'W:\Stage18-Scratch'""")
    for boundary in ("$bootArgs=@(", "$re='R:\\Recovery\\WindowsRE'", 'Invoke-StationDiskPart @("select disk $number"'):
        replace(boundary, "Assert-SelectedVolumes\n" + boundary)
    for boundary in ("$id=[guid](Get-Partition -DriveLetter W).Guid", "$applied=Get-Partition -DriveLetter W | Get-Disk"):
        replace(boundary, "Assert-SelectedVolumes -RecoveryHidden\n" + boundary)
    replace("@{Partition=$id.ToString();Disk=", """Assert-SelectedVolumes -RecoveryHidden
@{Inventory=$Selection.Stamp;Number=$Selection.Number;Partition=$id.ToString();Disk=""")
    return deploy


def picture_accounts(data: bytes) -> bytes:
    """Keep the original account template and the legacy media unchanged.

    The deployed Client validates exactly three specialize commands before
    cleaning up Panther. User already exists at specialize. Run the optional
    picture helper after the mandatory SID check in the first command, leaving
    password provisioning and cleanup in their original slots.
    """
    if digest(data) != PINS["10-Accounts.ps1"]:
        raise ValueError("Check the original account helper before adding the player picture")
    text = data.decode("utf-8")
    anchor = "          <Description>Check the built-in Administrator identity</Description>"
    if text.count(anchor) != 1 or text.count("if($steps.Count -ne 3)") != 1:
        raise ValueError("Review the Windows setup command sequence")
    start = text.index(anchor)
    end = text.index("</Path>", start) + len("</Path>")
    # Stay within Setup's 259-character limit after XML decoding. Fail closed
    # on an absent or unexpected Administrator. Catch only cosmetic failures.
    step = (
        "          <Description>Verify Administrator and set the User picture</Description>\n"
        '          <Path>powershell.exe -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -Command "'
        "if((Get-LocalUser Administrator -EA Stop).SID.Value -notlike '*-500'){throw 'SID'};"
        r"try{&amp; 'C:\Program Files\StationDesk\Studio\PlayerPicture.ps1'}catch{Write-Warning 'Picture'}"
        '"</Path>'
    )
    return (text[:start] + step + text[end:]).encode("utf-8")


def render(files: dict[str, bytes], sha256: str, length: int, expanded: int, client: str = "",
           game_data: bytes = b"", *, player_picture: bool = False) -> None:
    minimum = required_gib(expanded)
    if player_picture:
        if not client:
            raise ValueError("The player picture requires a pinned StationDesk Client")
        files["10-Accounts.ps1"] = picture_accounts(files["10-Accounts.ps1"])
    target = files["Target.ps1"].decode("ascii")
    target = target.replace("128GB", f"{minimum}GB").replace("128 GiB", f"{minimum} GiB")
    files["Target.ps1"] = target.encode("ascii")

    deploy = files["Deploy-Station.ps1"].decode("ascii")
    deploy = deploy.replace("Event16", "Event" if player_picture else "Event18").replace("Stage16", "Stage18")
    deploy = deploy.replace("Windows14.wim", "Windows18.wim")
    deploy = deploy.replace("'Inspect.cmd','Deploy.cmd'", "'Start.cmd','Stage18.ps1','Inspect.cmd','Deploy.cmd'")
    deploy = deploy.replace(ORIGINAL_WIM, sha256).replace("16228333130", str(length))
    # Verify the expanded size independently before asking for disk consent.
    before_consent = "$target | Format-List Number,FriendlyName,SerialNumber,Size,BusType,PartitionStyle"
    deploy = deploy.replace(before_consent, f"""$images=@(Get-WindowsImage -ImagePath $wim)
Require ($images.Count -eq 1 -and $images[0].ImageIndex -eq 1) 'Expected only image index 1.'
$expanded=(Get-WindowsImage -ImagePath $wim -Index 1).ImageSize
Require ($expanded -eq {expanded} -and $target.Size -ge {minimum}GB) 'Expanded image size or disk capacity mismatch.'
{before_consent}""")
    # Also check the actual Windows volume after the EFI, MSR and recovery split.
    before_apply = "$null=New-Item -ItemType Directory -Path 'W:\\Stage18-Scratch'"
    deploy = deploy.replace(before_apply, f"""Require ((Get-Volume -DriveLetter W).SizeRemaining -ge ($expanded + {WORKING_GIB}GB)) 'Insufficient space on Windows partition.'
{before_apply}""")
    # The new WIM may already include the pinned Stage 16 checker.
    copy = r'[IO.File]::Copy("$PSScriptRoot\Test-StationBoot.ps1","$station\Test-StationBoot.ps1",$false)'
    deploy = deploy.replace(copy, r"""$checker=Join-Path $station 'Test-StationBoot.ps1'
if (Test-Path -LiteralPath $checker) {
    $file=Get-Item -LiteralPath $checker -Force
    Require (!$file.PSIsContainer -and !($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected checker type.'
} else {
    """ + copy + "\n}")
    deploy = bind_destination(deploy)
    if client:
        invoke = "    function Assert-AccountDestination {"
        applied = "$applied=Get-Partition -DriveLetter W | Get-Disk"
        anchor = "if($Mode -eq 'Accounts'){"
        if any(deploy.count(item) != 1 for item in (anchor, invoke, applied)):
            raise ValueError("Review deployment checks before installing StationDesk")
        games = ""
        if game_data:
            totals, _ = event18_receipt.file_summary(game_data)
            games = applied_games(digest(game_data), sum(v[0] for v in totals.values()),
                                  sum(v[1] for v in totals.values()))
            files["GameFiles.sha256"] = game_data
            deploy = deploy.replace("'Reference.sha256','Windows18.wim'",
                                    "'Reference.sha256','GameFiles.sha256','Windows18.wim'")
            if "'GameFiles.sha256','Windows18.wim'" not in deploy:
                raise ValueError("Game file list missing from deployment preflight")
        deploy = deploy.replace(anchor, client_check(client, games, player_picture=player_picture) + anchor)
        deploy = deploy.replace(invoke, "    Test-AppliedStudio\n" + invoke)
        verify = "Test-AppliedStudio -FullGames" if games else "Test-AppliedStudio"
        deploy = deploy.replace(applied, verify + "\n" + applied)
    files["Deploy-Station.ps1"] = deploy.encode("ascii")
    files["START.txt"] = guide(minimum, sha256, client, player_picture=player_picture)
    if game_data:
        files["START.txt"] += (
            b"\r\nThis candidate checks every installed game file after applying the image.\r\n"
            b"Allow time for a full disk read. Keep WinPE running until it reports PASS.\r\n"
        )
    files[".ventoyignore"] = b""
    add_launcher(files, sha256, client, player_picture=player_picture)


def file_digest(path: Path) -> str:
    check_path(path)
    sha = hashlib.sha256()
    with path.open("rb") as stream:
        while block := stream.read(BUFFER):
            sha.update(block)
    return sha.hexdigest().upper()


def build(wim: Path, sha256: str, output: Path, expanded_bytes: int | None = None, *,
          client: str = "", receipt: Path | None = None, receipt_sha256: str = "",
          games: Path | None = None, link_staged: bool = False, player_picture: bool = False) -> str:
    wim, output = wim.absolute(), output.absolute()
    if not re.fullmatch(r"[0-9a-fA-F]{64}", sha256) or sha256.upper() == ORIGINAL_WIM:
        raise ValueError("Supply the expected SHA-256 of a new Stage 18 image.")
    sha256 = sha256.upper()
    if client:
        client = client.upper()
        client_check(client)
        if sha256 == WINDOWS_ONLY_PILOT:
            raise ValueError("The old Windows-only pilot does not include StationDesk 4.1.")
    if player_picture and not client:
        raise ValueError("The player picture requires a pinned StationDesk Client")
    folder = "Event" if player_picture else "Event18"
    if output.name != folder or output.parent == Path(output.anchor):
        raise ValueError(f"Use a new local staging directory named {folder} below an existing parent, away from the drive root.")
    check_path(output.parent, directory=True)
    if os.path.lexists(output):
        raise FileExistsError(f"Destination already exists: {output}")
    length = check_path(wim).st_size
    if wim.suffix.lower() != ".wim" or not length:
        raise ValueError("Expected a nonempty WIM file")
    files = read_templates()
    verified = None
    game_data = b""
    if receipt is not None or receipt_sha256 or games is not None or link_staged:
        if receipt is None or games is None or not client or not receipt_sha256:
            raise ValueError("Supply the client hash, offline receipt, receipt hash and game file list together")
        receipt, games = receipt.absolute(), games.absolute()
        if check_path(receipt).st_size > 1 << 20 or check_path(games).st_size > 64 << 20:
            raise ValueError("Excessive offline evidence size")
        game_data = games.read_bytes()
        verified = event18_receipt.validate(receipt.read_bytes(), receipt_sha256.upper(), game_data,
                                             sha256, length, client)
        if verified["MinimumDiskGiB"] != required_gib(verified["ExpandedBytes"]):
            raise ValueError("Minimum disk size disagrees with DISM receipt")
    if link_staged:
        if (wim.parent.parent != output.parent or wim.parent.name != "Ingest"
                or wim.name != "Windows18.wim" or wim.stat().st_nlink != 1
                or list(wim.parent.iterdir()) != [wim]):
            raise ValueError("Link staging requires a new sibling Ingest directory containing only Windows18.wim")
    if shutil.disk_usage(output.parent).free < (0 if link_staged else length) + (80 << 20):
        raise ValueError("Insufficient staging space for a verified copy of the WIM")
    # Under UAC, TemporaryDirectory's owner-only ACL can leave an elevated
    # build accessible only to Administrators after rename. Inherit the
    # operator's chosen local build directory ACL from the start.
    stage = output.parent / (".event18-" + uuid.uuid4().hex)
    stage.mkdir()
    created = []
    try:
        image = stage / "Windows18.wim"
        if link_staged:
            os.link(wim, image)
            created.append(image)
            if not image.samefile(wim):
                raise ValueError("Unexpected linked WIM")
        else:
            with wim.open("rb") as source, image.open("xb") as dest:
                created.append(image)
                shutil.copyfileobj(source, dest, length=BUFFER)
        if image.stat().st_size != length or file_digest(image) != sha256:
            raise ValueError("WIM copy does not match the supplied size and SHA-256")
        expanded = verified["ExpandedBytes"] if verified is not None else read_expanded_bytes(image)
        if expanded_bytes is not None and expanded_bytes != expanded:
            raise ValueError("Expanded size differs from DISM")
        render(files, sha256, length, expanded, client, game_data, player_picture=player_picture)
        hashes = {"Windows18.wim": sha256}
        for name, data in files.items():
            path = stage / name
            with path.open("xb") as target:
                created.append(path)
                target.write(data)
            hashes[name] = digest(data)
            if file_digest(path) != hashes[name]:
                raise ValueError(f"Read-back failed for {name}")
        manifest = "".join(f"{hashes[k]}  {k}\r\n" for k in sorted(hashes)).encode("ascii")
        with (stage / "SHA256SUMS.txt").open("xb") as target:
            created.append(stage / "SHA256SUMS.txt")
            target.write(manifest)
        if file_digest(stage / "SHA256SUMS.txt") != digest(manifest):
            raise ValueError("Manifest read-back failed")
        if os.path.lexists(output):
            raise FileExistsError(f"Destination already exists: {output}")
        # Windows rename will also reject a destination created during this call.
        stage.rename(output)
    except BaseException:
        # Only clean up ordinary files created exclusively by this attempt.
        check_path(stage, directory=True)
        for path in created:
            if path.parent != stage:
                raise ValueError("Unexpected staging path")
            check_path(path)
            path.unlink()
        stage.rmdir()
        raise
    return digest(manifest)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--wim", required=True, type=Path, help="Single-index release WIM")
    parser.add_argument("--sha256", required=True, help="Expected WIM SHA-256 from the approved build")
    parser.add_argument("--output", required=True, type=Path, help="New local staging directory named Event")
    parser.add_argument("--player-picture", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--expanded-bytes", type=int, help="Optional exact check against DISM ImageSize")
    parser.add_argument("--client-sha256", required=True, help="Independent hash of Client/SHA256SUMS.txt for the game release")
    parser.add_argument("--receipt", required=True, type=Path, help="Verified offline JSON emitted on the DISM host")
    parser.add_argument("--receipt-sha256", required=True, default="", help="Independent SHA-256 of that JSON")
    parser.add_argument("--games", required=True, type=Path, help="GameFiles.sha256 from the same verification run")
    parser.add_argument("--link-staged", action="store_true", help="Reuse a private NTFS Ingest/Windows18.wim on the same volume")
    args = parser.parse_args()
    try:
        pin = build(args.wim, args.sha256, args.output, args.expanded_bytes, client=args.client_sha256,
                    receipt=args.receipt, receipt_sha256=args.receipt_sha256, games=args.games,
                    link_staged=args.link_staged, player_picture=True)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        parser.error(str(exc))
    print(f"Verified the local {args.output.name} staging directory at {args.output.absolute()}")
    print(f"{pin}  SHA256SUMS.txt")


if __name__ == "__main__":
    main()
