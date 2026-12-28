# Windows deployment stages

For an event seat, use the [verified media workflow](../docs/operations.md). The numbered directories here track how the reference and installation tools were developed. Several stages run at different times in the image lifecycle.

| Phase | Guides and source |
| --- | --- |
| Establish a reference | [Windows profile](WindowsProfile/WindowsProfile-Guide.md) · [Compare a baseline](WindowsProfile/WindowsBaseline-Guide.md) · [Privacy checks](WindowsProfile/Privacy-Verification.md) |
| Prepare the player desktop | [07 Launchers](07-Launchers/07-Launchers.md) · [08 Branding](08-Branding/08-Branding.md) · [09 User](09-User/09-User.md) · [11 Restrictions](11-Restrictions/11-Restrictions.md) |
| Include management and freeze a checkpoint | [Station maintenance](../management/Station) · [13 PreCapture](13-PreCapture/13-PreCapture.md) |
| Generalize a disposable full clone | [14 Generalization](14-Generalization/14-Generalization.md) · [15 WinPE capture and restore](15-WinPE/15-WinPE.md) |
| Assemble a candidate | [18 Rebuild](18-Rebuild/README.md) · [16 Media templates](16-DeploymentMedia/16-DeploymentMedia.md) |
| Distribute an image over Ethernet | [StationNet media preparation, RAM test and transfer](Network/README.md) |
| Set the final seat name and accounts in WinPE | [10 Accounts](10-Accounts/10-Accounts.md) |

Keep the reference powered off while working on a clone. Stage 10 runs during deployment. Its generated answer file belongs to the individual station.

The data SSD uses `\Event\Start.cmd`. Keep scripts, manifests and the image from the same verified release.
