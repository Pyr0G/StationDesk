# Build and verification tools

Run commands from the repository root. Start with [Test-Checkout.ps1](ci/Test-Checkout.ps1) for a disposable unsigned build. See [Contributing](../CONTRIBUTING.md) for requirements.

| Task | Entry point | Scope |
| --- | --- | --- |
| Validate source inventory | [check_repository.py](../.github/scripts/check_repository.py) | Git rules, key headers, size, path collisions and relative Markdown destinations |
| Build the desktop roles | [Build-Studio.ps1](Build-Studio.ps1) | Server and Client, manifests, archives and local shortcuts |
| Verify a supplied package | [Test-StudioRelease.ps1](Test-StudioRelease.ps1) | Compare with an independently obtained receipt digest |
| Exercise release behavior | [Test-StationDesk.ps1](Test-StationDesk.ps1) | App, station and mock media tests. |
| Prepare media | [build_event18.py](build_event18.py) · [verify_event18_copy.py](verify_event18_copy.py) | Requires local image, game inputs, Client and receipts. Check the core set before adding PDFs. |
| Check or recover game inputs | [restore_game_inputs.py](restore_game_inputs.py) | Validate the six inventories against a pinned game list or restore the files from a read-only mount |
| Record source inputs | [record_stationdesk_source.py](record_stationdesk_source.py) | Compare packaged inputs and produce a new private receipt |
| Prepare a rehearsal | [build_stationdesk_review.py](build_stationdesk_review.py) | Reads the test matrix and binds it to a particular candidate |
| Test enrollment and station actions | [Test-Project.ps1](Test-Project.ps1) | Account previews, OpenSSH and simulated management |
| Check media with the two public manuals | [verify_event18_copy.py](verify_event18_copy.py) | Check the entire WIM, regenerated installer files and both manuals with `--with-manuals` |

To regenerate the two guides, install `tools/manuals/requirements.txt` in an isolated Python environment and run `python tools/manuals/build.py`. Check the PDFs and `Manuals.sha256`, then review the matching size and digest pins in `verify_event18_copy.py` before publishing.

See the [build procedure](../deployment/18-Rebuild/README.md) for private inputs and readback commands. Keep package identities and approval evidence independent of generated builds.
