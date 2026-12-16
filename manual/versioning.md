# Versioning

bnox and every thing repo release the same way (bnox-bg D630 point 4).

- **Releases are git tags `vX.Y.Z`** on the repo's root, before v1.0.0: patch = fixes only, minor = a feature batch that may break (marked **Breaking** in the CHANGELOG, with what to do first); from v1.0.0, strict semver (major = breaking), once bza calls bnox stable (bnox D085).
- **A tag is frozen forever**: never moved, never deleted. A fix is a new release; you take it or you stay pinned.
- **A release is proven on a host before its final tag**: tag `vX.Y.Z-rc.N`, pin it on a test host, check it, then tag `vX.Y.Z` on the same commit.
- **Cut a release with `release`** (`nix run github:b-za/bnox#bnox-release`, copied into thing repos as `tools/scripts/release`): it checks the tree, the notes, the code and the images, then tags and pushes. For a thing, `--contract N` names the contract version the release serves in the tag's message. **`--commit <rev>`** (v0.9.1) tags a final on the proved rc's commit when the branch has moved on (e.g. the proof was recorded in notes): the commit must carry the newest `vX.Y.Z-rc.N` of the same version and be on the default branch, and the checks run on a worktree of it. Without it, `release` tags HEAD.
- Hosts pin bnox with `inputs.bnox.url = "github:b-za/bnox?ref=vX.Y.Z";` and things with their pins file ([deployment.md](./deployment.md)).

The old frozen copies under `versions/` (`?dir=versions/X/Y/Z`) keep working for the hosts that pin them, and are deleted once none does.

What changed in each release: [CHANGELOG.md](../CHANGELOG.md).
