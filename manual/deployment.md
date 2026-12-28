# Deployment (v0.6.0)

Every thing is pinned (bnox D023). The unpinned push-to-branch pipeline and its webhook were removed in v0.6.0 (D012 item 12; bnox-bg D659).

## Pinning and deploying

A host repo keeps one **pins file** per host (`bnox.pins.file`, its path in the repo in `bnox.pins.repoPath`). The person working in the host repo chooses which things the host runs and each one's release:

```bash
nix run github:b-za/bnox#bnox-pin -- hosts/myhost/pins.json myapp git+ssh://git@github.com/me/myapp.git v0.2.0 myapp
git commit -am "myhost: myapp v0.2.0"
nix run github:b-za/bnox#bnox-deploy -- me@myhost hosts/myhost/pins.json
```

`bnox-deploy` pushes each pinned tag to `/srv/<name>` and the host repo's commit to `/srv/bnox-host.git` over SSH (no sudo: the user is in `bnox.pins.deployers`), then asks the host to deploy. Since v0.8.2 (D067) it also copies each pinned commit's locked flake inputs into the host's store (`nix flake archive --to ssh-ng://<dest>`), so a thing may have private inputs (e.g. `git+ssh`) and the host still never fetches. The deployer's machine needs `nix` and read access to those inputs; flake sources are content-addressed, so the deployer need not be a trusted Nix user. For each thing whose release changed, the host runs `<name>-build`:

1. checks the commit and refuses ("rebuild the host first") if it differs from the one the host was built with in `.bnox/`, in any `path` artifact, or in any file the manifest declares it reads (`manifestInputs`, D046);
1b. checks the release's facet files with the published ones, and refuses if one fails or would break a thing that depends on it, naming the first problem (v0.11.0, D109; v0.11.1, DPA4; [things.md](./things.md#facets-v0110));
2. builds each container image (`images.<system>.<component>`) and each package artifact (`packages.<system>.<output>`, and the checks package) from the commit's git objects;
3. links them: images at `/var/lib/bnox/images/<thing>/<component>.current`, packages at `/var/lib/bnox/packages/<thing>/<artifact>.current` (`{package}` in `execStart` points there, D038); a rootful image's tar set is kept beside them, `/var/lib/bnox/images/<thing>/<commit>.tar`. The build runs as root with its own cache, `/var/cache/bnox/build/<thing>`, and never writes in the thing's home (v0.6.4);
4. restarts the thing's units (a thing kept `stopped` is not started), records the release in `/var/lib/bnox/pins/deployed/<name>`;
4b. publishes its facet files (`<thing>.facet.<name>`, or `<thing>.org.<org>.facet.<name>` for a further install);
4c. publishes the deployed tag and commit as its version: `<thing>.version` for the default install, `<thing>.org.<org>.version` for each org of a further install, the keys a rebuild writes (v0.11.1, LQ3I; before, a further install wrote `<entry>.version`, which nothing reads: `bnox-validate` flags one left over);
5. publishes `event.bnox-deploy-<thing>.-.host.deploy.<thing>.<step>` (synced, built, deployed, failed).

Every SSH connection `bnox-deploy` makes (the pushes, the copy of flake inputs, the request) sends keep-alives (v0.11.2, D147). A thing whose release is unchanged has a failed build unit (an earlier deploy refused) cleared (v0.11.2, CHHA). The host never fetches from GitHub. The result is printed back and kept in `/var/lib/bnox/pins/status/<commit>`. For a thing that failed, it carries the build's own last five lines of that run (v0.11.1, DPA4: before, systemd's lines took their place).

Needs a rebuild instead: a thing new to the pins file, or a release that changes its `.bnox/` (a contract version bump included), a `path` artifact (contract, playbooks, a plugin, a static site) or a listed manifest input. At the rebuild, each owner's setup unit publishes its contract, version and playbooks from the pinned commit ([broker.md](./broker.md)).

## Rollback

Pin the earlier tag and deploy again. OS-level rollback is NixOS generations.

## What a thing repo provides

- `.bnox/` ([things.md](./things.md)).
- A flake with `images.<system>.<component>` (built with `dockerTools.*`) for container components, `packages.<system>.<name>` for package artifacts and its checks.
- Releases as tags `vX.Y.Z`, cut with `release` ([versioning.md](./versioning.md)).

## Exceptions

Self-updating host-install agents (hermes) update themselves in their home through their own outbound grant (D033); the build installs nothing for them.
