# Compare privacy settings

Windows policies can apply to the machine, a particular user or both. Treat each operator-approved baseline as private. This repository does not ship vendor exports or a mandatory privacy configuration.

1. On a disposable reference PC, record the Windows edition and the privacy tool version. Review each proposed switch against your event requirements. Keep the approved baseline and its hash on an access-controlled drive.
2. Follow the [vendor instructions](https://manuals.oo-software.com/ooshutup10/en/docs/features/overview/) for the intended scope. Check update, microphone, location and sign-in requirements before applying changes.
3. Restart, export a fresh configuration and compare switch identifiers and values with the approved export using the [baseline guide](WindowsBaseline-Guide.md).
4. Sign in separately as the standard player. Compare user settings under that identity and verify that administrator-only options are unchanged.
5. Exercise game voice chat, input, launchers, updates, notifications and the event network on a test PC. Resolve any differences before capture. Keep exported settings and comparison reports outside Git.
