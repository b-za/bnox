# bnox

A unified, reusable NixOS base. You don't install bnox — you build NixOS hosts that consume it as a flake input at a pinned release, overriding only what diverges.

## Structure

```
bnox/
├── README.md, CHANGELOG.md
├── flake.nix, flake.lock ← the product: pin a release tag, github:b-za/bnox?ref=vX.Y.Z
├── modules/ home/ lib/ secrets/ fixtures/ pkgs/
├── manual/                ← consumer docs for the current release
├── AGENTS.md              ← agent boot file (sebig 0.0.6, compiled); CLAUDE.md points here
├── docs/records/          ← bnox's corpus (sebig); docs/archive/design/ — the former design workspace (D-001..D-021)
├── tools/                 ← this repo's own hows, records and work notes (sebig)
└── versions/              ← the old frozen copies (0/0/1 … 0/4/0); deleted once no host repo pins them
```

- No hosts live in this repo. Each host repo pins a release tag: `inputs.bnox.url = "github:b-za/bnox?ref=v0.3.2";`
- A tag is frozen forever and is never moved; a fix is a new release ([manual/versioning.md](./manual/versioning.md)).
- Hosts still on a version folder (`?dir=versions/X/Y/Z`) keep working until they move to a tag.

## Start here

[`manual/getting-started.md`](./manual/getting-started.md). Working on bnox itself: [`AGENTS.md`](./AGENTS.md).
