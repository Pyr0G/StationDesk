# Windows deployment templates

The [Stage 18 builder](../../tools/build_event18.py) verifies the exact source bytes of the command files and PowerShell templates here before assembling the installer. The target-selection code comes from [Stage 18](../18-Rebuild/Target.ps1).

Run the generated installer on the verified data SSD using the [operator procedure](../../docs/operations.md). Individual files in this directory lack the assembled media manifest, Windows image and per-release checks.
