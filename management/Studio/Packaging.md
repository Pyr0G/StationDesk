# Install and repair StationDesk 4.1

## Verify the release

1. Obtain the release receipt and its SHA-256 through a trusted channel. Compare the receipt, selected ZIP and manifest digests before setup. A digest stored beside a file helps detect damage. Confirm who supplied the digest separately.
2. Extract the entire Server or Client ZIP into an empty trusted folder on a local disk. Leave all files together. Never add documents, seat lists or replacement presets to an application folder.
3. Check publisher approval on that PC. **Unsigned** means the release has no verified publisher. If Windows blocks it, stop and obtain a signed release or authorization from the application control administrator. Preserve Windows protection.
4. Open **Preview.exe** for isolated sample data. The main executable accepts `--preview`. All three entry points accept `--verify` for a silent integrity check. A zero exit code means the payload passed. This check by itself cannot authenticate the launcher.

The title and lower-left corner identify the running package by the first 12 characters of its manifest digest. Hover over the role in the title bar for the full value. **Diagnostics** shows the installed Client separately from the deployment image. Readiness and game CSVs include the full Client digest when reported. This label is for identification. Verify the release before use.

## Install

- The event image already includes Client. The restricted player desktop blocks **Install.exe**. Use the installed Client under **User**. A separate Client package is for authorized administrator maintenance on a compatible station.
- For approved installation, close any running copy and start **Install.exe** from the verified folder. Check the role, destination and digest. Declining leaves setup unchanged.
- Install Server under the standard operator profile on the management PC. The application goes under `%LOCALAPPDATA%\StationDesk\Application`. The private Event workspace stays separate. Keep its backups protected.
- The Client on a deployed station uses `C:\Program Files\StationDesk`, the compatible Station Maintenance components in the Windows image and separate administrator-controlled data. Approve local UAC for installation. Launch from the standard User desktop and open Administrator tools only as needed.
- Start and the desktop launch the installed application. Start also offers Preview. Verify the actual Windows shortcuts after installation.

## Update, repair or return to an earlier release

1. Keep the approved original ZIP and receipt. Close the app and let transfers, servicing and game maintenance finish. Preserve application data, the event, enrollment and station policies separately.
2. Start setup from a **separate verified copy**. Reinstalling an intact identical build refreshes shortcuts. For an update, setup checks the original directory, stages and verifies the replacement, then switches folders. Check the retained previous folder named in the result.
3. For damaged files, use `Install.exe --repair` from the same verified release. The installed manifest must still match. If it differs, preserve the affected files and investigate before restoring a known good installation. Never edit the manifest to force a match.
4. If setup fails during the switch it attempts to restore the previous application and shortcuts. Check both. To return to a working older version, verify that release and install it again after checking data compatibility. Application rollback leaves event data and system changes intact.

## Build a new release

Use 64-bit Windows PowerShell 5.1 from the repository root with .NET Framework 4.8, the x64 C# compiler and Windows Script Host. A basic development build uses a new directory.

    .\tools\Build-Studio.ps1 -Output .\release-v4

The Server includes StationNet for wired deployment. A standard build can load a trusted kit through **Choose Kit.pin**, export it to an existing WinPE USB, run a RAM test and transfer the matching Windows image. Use **Create kit** only with a local build that includes your approved receiver template. Keep that build private.

For a template, first prepare a matching Stage 18 Event folder with Client and game checks. Use 64-bit Windows, the Python 3.11+ launcher and independent SHA-256 values for the approved Event manifest and native WinPE boot image. From the repository root, substitute the actual local Event path. Choose a new output directory.

    $eventPin = Read-Host 'Approved SHA-256 of Event\SHA256SUMS.txt'
    $bootPin = Read-Host 'Approved SHA-256 of WinPE sources\boot.wim'
    .\tools\Build-Studio.ps1 -ServerOnly -NetworkEvent D:\Event -NetworkManifestSHA256 $eventPin -NetworkBootSHA256 $bootPin -Output .\Current\NetworkServer
    $receipt = (Get-FileHash .\Current\NetworkServer\Release.json -Algorithm SHA256).Hash
    .\tools\Test-StudioRelease.ps1 -ServerOnly -Release .\Current\NetworkServer -ReceiptSHA256 $receipt

The template packages nine verified receiver files. Server generates a new session key locally when creating a kit. No Windows image or session key belongs in an application package. The local receipt check ties the tests to this build. Before distribution compare the receipt against your approved release record. Never distribute a Server containing site-specific deployment data publicly.

For an event build, pair `-PresetSource` with `-PresetManifestHash` and `-SteamSeats` with `-SteamHash`. Review and pin the approved data first. The builder validates the seat CSV separately. It packages the preset in Client. Supply `-PresentMonFolder` for the approved Intel executable and license in Client and Server. Enrolled Clients with this provider enable automatic capture and seven-day HWiNFO log cleanup. Include vendor installers only with confirmed permission and independent hashes.

Supply `-SignerThumbprint`, `-TimestampServer` and `-SignToolPath` together to sign the packaged scripts and executables. Use a publicly trusted code-signing certificate with a protected private key, an approved RFC 3161 service and Microsoft Windows SDK SignTool. For the event build, the repository guide StationDesk-v4.1-Signing.md covers the read-only preflight, provider setup and verified build command. Sign before freezing the packages. Rebuild the image when the client changes.

    .\tools\Test-StudioRelease.ps1 -Release .\release-v4 -ReceiptSHA256 <approved-digest>

For signed releases, add `-RequiredPublisher` with the approved certificate thumbprint. Verify the ZIPs again after copying. Builder-only PowerShell shortcuts use absolute paths and stay outside distribution. Run scripts only where independently approved.

Microsoft guidance https://learn.microsoft.com/windows/apps/develop/smart-app-control/code-signing-for-smart-app-control
Microsoft SignTool https://learn.microsoft.com/windows/win32/seccrypto/signtool
