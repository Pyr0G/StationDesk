# CS2 tournament preset

StationDesk loads [event.cfg](Player/event.cfg) through [autoexec.cfg](Player/autoexec.cfg) at game startup. On a fresh launch from Steam or StationDesk, test Space and wheel down separately for jump. Wheel up selects the previous weapon.

Use this folder as the source for **Prepare preset** or as `-PresetSource` for `tools/Build-Studio.ps1`. Include [all 13 quality fields](Graphics/quality-only.txt). The expected package manifest SHA-256 for `-PresetManifestHash` is `E272DD052D129C10F2127E89FC7C0690C2AA2B40C218F4E076793C3EB9C91394`.

Publish a reviewed update using **Games → CS2 preset** while CS2 is closed. Confirm the manifest above and the StationDesk startup default before play.
