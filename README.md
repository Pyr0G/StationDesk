# StationDesk

Manage up to 15 wired Windows gaming PCs from an organizer’s laptop. StationDesk pairs each station with the event, checks launchers and game accounts, and lets staff protect active matches from maintenance.

**4.1 RC12 Fix 15 · StationNet 1 · Windows x64 · Unsigned pre-release**

[Download Client and Server](https://github.com/Pyr0G/StationDesk/releases/tag/v4.1.0-rc12.fix15.stationnet.1) · [Verify the downloads](docs/releases/v4.1.0-rc12.fix15.stationnet.1/README.md) · [Network deployment PDF](docs/releases/v4.1.0-rc12.fix15.stationnet.1/manuals/StationDesk-Network-Deployment.pdf) · [ASAP setup](docs/releases/v4.1.0-rc12.fix15/manuals/StationDesk-RC12-ASAP.pdf) · [Full manual](docs/releases/v4.1.0-rc12.fix15/manuals/StationDesk-RC12-Full-Manual.pdf)

## Try it without connecting a PC

1. Download `Server.zip`, [check its SHA-256](docs/releases/v4.1.0-rc12.fix15.stationnet.1/README.md) and extract the complete archive.
2. On a Windows machine that permits running this unsigned build, open `Server\Preview.exe`. Use the simulated seats to inspect Overview, Monitoring and Diagnostics. Press **F1** for offline help.
3. Repeat with `Client.zip` and `Client\Preview.exe` to explore the player and administrator views. Preview uses simulated data and sends no commands to real stations.

## Send Windows over Ethernet

Use **Deployment → StationNet** in Server for multicast deployment with TCP repair and fallback. First [build a private receiver kit](deployment/Network/README.md) from approved Stage 18 media. Load **Kit.pin**, export it to your native WinPE drive and test one wired seat with the 2 GiB RAM check. Each PC requires local disk confirmation. After first boot, use **Event and enrollment** to pair the station.

The public Server can send an image with an existing kit. To create kits inside Server, [build locally with your verified receiver template](management/Studio/Packaging.md#build-a-new-release).

## Run an event

| Task | Where to start |
| --- | --- |
| Install matching roles | [Package requirements and repair](management/Studio/Packaging.md) |
| Pair a player PC and verify its identity | [Operator checklist](docs/operations.md) |
| Manage Steam seats, CS2, VALORANT and Fortnite | [Game setup and recovery](management/Studio/Games.md) |
| Check performance, service health and readiness | [Monitoring](management/Studio/Sensors.md) and [dashboard controls](management/Studio/README.md) |
| Prepare a rollout and record results | [Acceptance criteria](docs/README.md#acceptance-and-signing) |

Live deployment targets Windows 11 Pro x64 with the compatible Station Maintenance components. Use matching Client and Server versions. The Client installer alone cannot turn a stock Windows PC into a managed station. Test on a spare before admitting players.

The [Windows deployment tools](deployment/README.md) are for operators maintaining a compatible reference image. They require independently approved inputs and enforce version and hash checks. The public release contains no Windows image, games, event keys, account list or vendor installers. Keep those materials outside Git.

## Build and customize

See [Contributing](CONTRIBUTING.md) for a disposable build and offline tests. [Build tools](tools/README.md) covers packaging, media verification and rehearsal.

- **Chrome** uses `https://example.org/` as a neutral starting page. Set `Get-EventHome4` in [ChromePolicy.ps1](management/Studio/ChromePolicy.ps1) before building both roles and preparing station defaults.
- **Player accounts** use the StationDesk icon. Supply your own [wallpaper and lock screen](deployment/08-Branding/08-Branding.md) privately.
- **Steam** supports Event, Flexible and Player policies. Reimport a reviewed two-column list when migrating from a different mode format. Keep the roster on the operator laptop.
- **Frame capture** is optional. The public ZIPs omit PresentMon. See [sensor setup](management/Studio/Sensors.md) for prerequisites.

## License

StationDesk’s original source and documentation are available under the [MIT License](LICENSE). Third-party software, games and trademarks remain subject to their respective terms. StationDesk is an independent project.
