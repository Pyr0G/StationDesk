# StationDesk source

The current Server and Client share [Studio](Studio). Both use a Windows x64 launcher, WPF screens and PowerShell. Begin with [the user guide](Studio/README.md) or [build both roles](../CONTRIBUTING.md).

| Area | Where to work |
| --- | --- |
| UI and navigation | [App](Studio/App.ps1) · [Pages](Studio/Pages.ps1) · [Widgets](Studio/Widgets.ps1) |
| Enrollment and remote actions | [Deployment](Studio/Deployment.ps1) · [Transport guide](Studio/Transport.md) · [Station scripts](Station) |
| Game launch, seat policy and CS2 defaults | [Games](Studio/Games.md) · [Seat map](Studio/SeatMap.ps1) · [Preset source](Presets/CS2/README.md) |
| Monitoring and hardware | [Sensors](Studio/Sensors.md) · [Servicing](Studio/Maintenance.md) |
| Setup and repair | [Packaging](Studio/Packaging.md) · [Release tests](../tools/Test-StationDesk.ps1) |
| Test fixtures | [Mock enrollment and controls](testing) · `Studio/Test-*.ps1` |

## Shared setup components

The Server uses [event setup](Laptop/Kit/Setup-Event.ps1) and the [operator transport](Field/Operator.ps1). The Client uses [station setup](Field/Station.ps1), local diagnostics and the [station maintenance scripts](Station). The installer embeds a separate [WinPE template](Field/PE.ps1). Keep these paths stable when changing the package builder.
