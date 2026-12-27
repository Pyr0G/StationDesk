# Signing a new StationDesk package

The [current Fix 15 pair](README.md) is unsigned. Prepare signed packages separately on the approved Windows signing workstation. Use a fresh output directory and keep the original release unchanged.

## Check the publisher

Follow the provider’s instructions for installing the certificate and enabling its signing device. The [publisher helper](../tools/Studio-Publisher.ps1) expects a time-valid code-signing certificate with an available private key in the current user's personal store and a verified Microsoft SDK SignTool. Keep authentication, private keys and provider approval on that workstation.

From x64 Windows PowerShell 5.1 at the repository root, perform the read-only preflight.

```powershell
$ErrorActionPreference = 'Stop'
. .\tools\Studio-Publisher.ps1
$thumb = (Read-Host 'Approved certificate thumbprint').Trim().ToUpperInvariant()
$tsa = [uri](Read-Host 'Approved RFC 3161 timestamp service')
$tool = Read-Host 'Absolute path to the approved SDK signtool.exe'
$publisher = Get-ApprovedPublisher4 $thumb $tsa $tool
```

## Build and verify

Check the [preset digest](../management/Presets/CS2/README.md) and provider inputs against your own approved records. Supply the official PresentMon directory with its license. For a seat-list validation add both `-SteamSeats` and `-SteamHash` privately. Seat assignments stay outside the package.

```powershell
$out = Read-Host 'New absolute output directory'
$build = @{
    Output = $out
    PresetSource = "$PWD\management\Presets\CS2"
    PresetManifestHash = Read-Host 'Approved CS2 preset digest'
    PresentMonFolder = Read-Host 'Verified PresentMon directory'
    SignerThumbprint = $thumb
    TimestampServer = $tsa
    SignToolPath = $tool
}
& .\tools\Build-Studio.ps1 @build
Get-FileHash -LiteralPath "$out\Release.json" -Algorithm SHA256
```

Review the exact output pair and retain its receipt outside the package. Verify with the approved digest and certificate thumbprint.

```powershell
$pin = Read-Host 'Independently reviewed Release.json SHA-256'
& .\tools\Test-StudioRelease.ps1 -Release $out -ReceiptSHA256 $pin -RequiredPublisher $thumb
& .\tools\Test-StationDesk.ps1 -Release $out -ReceiptSHA256 $pin -RequiredPublisher $thumb
```

Stop on a failed check. A signed Client changes the payload and requires a [new image](../deployment/18-Rebuild/README.md), new receipts and a fresh hardware pilot. Use `--signed-thumbprint` when building its worksheet. Keep results separate from the unsigned candidate.
