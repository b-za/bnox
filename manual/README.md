# bnox docs — v0.6.0

Consumer documentation for bnox v0.6.0. Start with [getting-started.md](./getting-started.md). What changed in each release: [../CHANGELOG.md](../CHANGELOG.md).

| Page | What it covers |
|---|---|
| [getting-started.md](./getting-started.md) | Create a host repo, pin a bnox version, add a host, install it |
| [host-config.md](./host-config.md) | The per-host divergence file: profiles, hardware, things, firewall |
| [things.md](./things.md) | A thing's `.bnox/`: components, parts, artifacts, env, state, agents, what every unit is told |
| [broker.md](./broker.md) | The broker's grammar, spaces, buckets, consumers, offers and grants, storage, setup units |
| [identity.md](./identity.md) | bnox_id's packet: people, modes, orgs, keys |
| [traffic.md](./traffic.md) | Rootless containers, outbound per actor, the lockdown, loopback, inbound routes, shared folders |
| [validate.md](./validate.md) | `bnox-validate` and a thing's own checks |
| [secrets.md](./secrets.md) | The two secret layers: agenix (infra) and the file backend (things) |
| [deployment.md](./deployment.md) | Pinned deploys: pins file, bnox-deploy, builds of images and packages |
| [versioning.md](./versioning.md) | Releases as tags, proven on a host before the final tag |
| [promotion.md](./promotion.md) | Promoting a host-specific element into bnox (opt-in or new default) |
| [examples/](./examples/) | Example host configs: VPS server, desktop, thing-hosting |

bnox is a unified, reusable NixOS base. You never install bnox onto a running system; you build NixOS hosts that consume it as a flake input. Each host lives in your own git repo, pins a specific bnox version directory, and overrides only what diverges from the base.
