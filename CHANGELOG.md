# Changelog

Releases are tags `vX.Y.Z` on this repo's root flake (semver meaning: patch = fixes, minor = feature batch, major = breaking). Earlier versions are the folders under `versions/`.

## v0.3.2 (unreleased — tagged once proven on a host)

Based on `versions/0/3/1`. Pinned things (bnox-bg D630, D631, D632; bnox D007):

- **Pins file** (`bnox.pins.file`, JSON, one per host): each thing's repo, tag, commit, content hash and `.bnox` folder. A pinned thing's manifest is read from exactly that commit at rebuild; no flake input per thing.
- **Pinned deploys without sudo or a rebuild**: `bnox-deploy <ssh-dest> <pins path>`, run in the host repo, pushes each pinned thing's tag to `/srv/<name>` and the host repo's commit to `/srv/bnox-host.git`, then asks the host (`bnox-deploy-request`) to deploy what changed. The host builds each changed thing from its git objects (`<name>-build`), restarts it and reports. Deployers are users in `bnox.pins.deployers` (group `bnox-deploy`). The host never fetches from GitHub.
- **Guard**: a release whose `.bnox` differs from the one the host was built with is refused (rebuild first); so is a thing not yet in the host's build.
- **Versioned deps**: a manifest may name its `contract` version and `depContracts.<dep> = ">=N <M"`; checked at evaluation (and so at deploy).
- **Tools** (flake packages, Linux and macOS): `bnox-pin`, `bnox-deploy`, `bnox-release` (the release script thing repos copy as `tools/scripts/release`).
- Unpinned things deploy as in 0/3/1.
