# People, modes and orgs: bnox_id's packet (v0.6.0)

bnox enforces; bnox_id owns the people, their modes, the orgs and who acts in which org, and hands bnox a **config packet** (bnox D025, D028, D031, D032; bnox-bg D650, D656, D662; the packet's own spec is bnox-id's GELT). At level 1 the packet is a JSON file in the host repo, read at evaluation; at level 2 bnox_id will serve the same document at runtime.

```nix
bnox.identity.packet = ./bnox-id/packet.json;
```

## The packet

```json
{"packetVersion": 1,
 "orgs": {"bg": {}, "speirs": {}},
 "actors": {
   "bh": {"type": "person", "orgs": ["bg", "speirs"], "bnoxId": "0b6f4c1e-…",
          "modes": {"admin": {"orgs": ["bg"], "grants": ["bnox_graph.admin"]},
                    "mcp":   {"orgs": ["bg"], "grants": ["bnox_graph.read"], "heldBy": ["bnox_mcp"]}}},
   "che": {"type": "agent", "orgs": ["bg"]},
   "bnox_graph": {"type": "thing", "orgs": ["bg", "speirs"]}}}
```

- **Strict reading** (D031): an unknown key at any level, or an unknown `packetVersion`, fails evaluation.
- **Persons and modes** exist because the packet says so. A mode is the actor `<person>_<mode>`; the prefix `<person>_` is that person's.
- **Things, agents and host services** exist because bnox registers them; their entry only gives their orgs, and its `type` must match. Every thing and agent needs an entry (no entry: no orgs, refused). A separate part takes its thing's orgs unless its own entry narrows them; a part typed agent needs its own entry (D032). Org-less host services need none.
- **Modes' grants**: the host grants base actors only. A mode names the grants it keeps (`<owner>.<offer>`), filled for its own orgs (and for `"-"`, no org, when its person's grant covers `"-"`, D066), and bnox checks, cell by cell, that its person's grants cover them (D028).
- **Keys** (D018): a mode's key goes to a thing only when the packet consents (`heldBy`) and the host places it (`bnox.things.<t>.gateway.enable` for a thing whose `.bnox` declares `gateway.mode`, or `heldKeys`). It arrives as the credential `person-<actor>` (`BNOX_PEOPLE`, `BNOX_PEOPLE_KEYS`), with `BNOX_PEOPLE_GRANTS` telling each held mode's orgs and grants (D051), so the holder needs no packet. A gateway is also told its mode in effect as `BNOX_GATEWAY_MODE` (D065). The host may set the mode per install (D064), so two installs of one gateway can act in different modes, each with its own consent.
- **A person's shell** (D038): a person who is also a host user (`bnox.users.<p>`) can read their own seed and their person-held modes' seeds (`/var/lib/bnox/nats/<actor>.seed`, 0440, group `bnox-person-<p>`, which holds only them). Their login shell is told `NATS_URL`, `BNOX_NATS_ROOT`, `BNOX_NATS_ACTOR`, `BNOX_NATS_INBOX`, `NATS_NKEY` and `NATS_CONTEXT` (`/etc/bnox/nats-context/<actor>.json`, so plain `nats` uses their inbox; natscli takes an inbox prefix only from a context), so their admin CLIs send as them, not `ops`. `bnox-as <mode> <command…>` runs one command as `<p>_<mode>`.

## Orgs in grants

An org in a grant must be in the grantee's packet orgs. `"own"` and `"*"` mean all of them; `"-"` is no org. A thing is told its orgs as `BNOX_ORGS`.

## Handing the packet to a thing (D031)

```nix
# the thing's .bnox
identityPacket = true;
# the host
bnox.identity.readers = [ "bnox_id" ];
```

bnox links the packet at `/run/bnox/identity/packet.json`, mounts it read-only into a granted container and sets `BNOX_IDENTITY_PACKET`. An ask without a grant is warned and gets nothing. The packet is in the Nix store, which every local user can read: the grant decides what containers see, not who on the host can read it (finding 30IL).
