# The broker (v0.6.0)

bnox runs one NATS broker per host. Every identity logs in with its own nkey; nobody connects anonymously. Subjects follow one grammar (bnox D008; bnox-bg SP58). v0.6.0 removed the legacy path (D012 item 6): every NATS thing declares a space.

## Subjects

```
<root>.<kind>.<actor>.<org>.<owner>.<split>.<rest…>
```

| Position | Holds |
|---|---|
| `root` | the host's `bnox.nats.root` (default `bnox`) |
| `kind` | `command`, `event`, `record` (stored), `request` (never stored) |
| `actor` | on whose behalf the message exists |
| `org` | the organisation, from bnox_id's packet; `-` for none |
| `owner` | the thing whose space it is, or `host` |
| `split` | the owner's stream within the kind |

Inboxes are `<root>.inbox.<actor>.>` (`BNOX_NATS_INBOX`); no other inbox prefix is allowed.

**Whole tokens only** (D058): a cell is a NATS subject with whole-token wildcards (`*`, `>`). A pattern inside a token, such as `{actor}__*`, can't be a cell. A thing that wants the broker to scope a subject by actor puts the actor in a token of its own; otherwise the owner checks it.

## Names (D038)

<!-- DEAD: superseded by [[261216154418-BPNI]] -->
Everything derives from the owner's name: actor `<owner>`, streams `<owner>-<kind>-<split>` (each over two subjects, the bare split `<root>.<kind>.*.*.<owner>.<split>` and `<root>.<kind>.*.*.<owner>.<split>.>`, so a message to the bare split is stored too), buckets `<owner>-<bucket>` (stream `KV_<owner>-<bucket>`), the durables bnox makes for grantees `<grantee>-<offer>`.
<!-- /DEAD -->

Everything derives from the owner's name (v0.10.0, D083): actor `<owner>`; streams **one per org**, `<owner>-<org>-<kind>-<split>` (`none` for org `-`), each over the bare split `<root>.<kind>.*.<org>.<owner>.<split>` and `…<split>.>`; buckets `<owner>-<bucket>` (stream `KV_<owner>-<bucket>`, thing-wide until the thing ships its split step); the durables bnox makes for grantees `<grantee>-<offer>`, in each of the grantee's orgs' streams. The host's own streams stay `host-<kind>-<split>`, over every org. A stream's **common name** is `<owner>-<kind>-<split>`; units are told the real ids in `BNOX_STREAMS` (`{ "<common>": { "<org>": "<id>" } }`), and `BNOX_BUCKETS` and `BNOX_STATE` likewise (thing-wide under `"*"`).

## Streams per org, installs and the move (v0.10.0, spec 2737)

**Orgs.** A thing's orgs are `-` plus its orgs in the identity packets. Each org stream gets the split's full caps, so the declared storage grows with the orgs (D092): raise `storeMax` where needed.

**Further installs** (D082):

```nix
bnox.things.bnox_media    = { pin = …; };                                                   # the default install
bnox.things.bnox_media_v2 = { pin = …; installOf = "bnox_media"; suffix = "v2"; orgs = [ "bg" ]; };
```

- A further install acts as `<thing>~<suffix>`, with its own inbox, Unix user, key and units. It serves its `orgs` and owns nothing: the thing's streams and buckets are the default's.
- It has its thing's grants for its orgs, and `-` when the thing's grant has `-` (D104). Grant the thing once: its grants may name its further installs' orgs, and `own` or `*` include them. A grantee durable keeps the thing's name, so moving an org between installs keeps its position.
- Its units are ordered after its thing's space unit (`bnox-nats-space-<thing>`): a further install owns no space.
- Units are told `BNOX_THING`, `BNOX_INSTALL`, `BNOX_SUFFIX` and `BNOX_ORGS`. The default install serves `-` and every org not given to another.
- **Routing** is by deny lists on subscribe: an install is denied every org it does not serve. Org `-` goes by the caller's suffix, to the callee's install with that suffix, else the default (D084). Stored `-` traffic (commands) goes to the default only (D093).
- A further install's contract, version and playbooks are published under `<thing>.org.<org>.` for each org it serves.
- **Refused:** an org given to two installs; a suffix used twice; `installOf` naming no thing or a further install; `-` or an org outside the packets; separate parts on a further install.

**Registries** (D082): `bnox.identity.packets = [ { packet = ./bg.json; } { packet = ./scratch.json; suffix = "scratch"; } ];`. A suffixed registry's actors act as `<name>~<suffix>`, and each bnox-id install gets only its own registry's packet. Orgs and bnoxIds must not repeat across packets.

**Swaps** (D078):

```nix
bnox.nats.map."bnox_media-record-main".bg.generation = 2;   # default 0
bnox.nats.map.keepDays = 14;
```

- A generation `n > 0` is the stream `<base>-g<n>`.
- At the switch the other generation is retired (its subjects become `<root>.retired.<id>`), and the named one is made. Filling it is the thing's job (a migration) or a restore's.
- `bnox-nats-retire` deletes retired streams daily, after `keepDays`.

**The move** (D086, D091), from an earlier bnox:
1. Before the switch, as root, run the new system's `bnox-move-prepare` (`system.build.bnoxMovePrepare`). It creates the org streams as sourced copies of the old ones while things run, waits until each copy has caught up, and lists any durable with messages pending. A copy has caught up when its source reports no lag and it holds a message, or when the old stream has no message on its subjects (v0.10.1: a source reports lag 0 until its first message is copied).
2. At the switch, `bnox-nats-move` (before every space unit) checks that nothing is pending and retires each old stream. It then waits again for each copy to catch up, gives it its subjects, and makes the durables at its end. A copy that hasn't caught up within `bnox.nats.move.waitSec` keeps its source and its moving subject, and the move fails.
3. If anything is pending, it stops before the cut-over and says which durable. The old streams keep their subjects and are kept for `keepDays`: they are the way back.

What to expect after the move (bghub, b-za/bghub#3 7850863933):
- **Readers that rebuild from their stream are partial until they catch up** (D091). On bghub, bnox_graph took about 21 minutes for bg's 658 417 records. Meanwhile attention showed only part of the flags. Plan the window for it.
- **A thing that re-seeds writes its stream again.** On bghub, bnox_xero's recon re-seeded from 0 and added 263 705 records (233 MB) to bg's stream. Count that in the need against `storeMax`.
- **Copied messages carry the time they were copied.** A thing that reads a message's stored time sees the move's time, not the event's. On bghub, flags' "opened" times moved to the move.

A thing that keeps a stream position of its own stores the stream id with it and resets when the id changes (D091).

## A thing's space (`.bnox/thing.nix`)

```nix
space = {
  splits = {
    command.main = { };
    event.main = { softBytes = 1048576; };              # expected size: attention, never a limit (D015)
    event.journal = { maxAgeDays = 0; maxBytes = 2097152; };   # kept forever, a hard cap
  };
  buckets = {                                           # D013
    prices = { history = 5; };
    carts = { ttl = "2h"; };
    presence = { memoryOnly = true; };
  };
  consumers.audit = { split = "event.journal"; ackWaitSec = 60; };   # its own durables
  responses = { max = 100; expiresSec = 300; };         # many replies per request (D029)
  own = {
    subscribe = [ "command.*.*.{thing}.main.>" ];
    publish = [ "event.*.*.{thing}.main.>" ];
  };
  offers.buyer = {                                      # what others may be granted
    publish = [ "command.{actor}.{org}.{thing}.main.buy" ];
    subscribe = [ "event.{actor}.{org}.{thing}.main.>" ];
    consume = [ "event.main" ];                         # a bnox-made durable per grantee (D014)
    buckets.prices = { access = "read"; keys = "{org}.>"; };   # key-scoped by org
  };
  offers.watch = {                                      # D027
    watch = true;                                       # subscribe-only; * may be the actor
    subscribe = [ "event.*.{org}.{thing}.main.>" ];
    consume = [ { split = "event.main"; ephemeral = true; } ];   # filtered push consumers only
  };
};
```

Every cell must be in the owner's space and name a declared split; anything else fails evaluation. bnox adds the rest: the owner's JetStream cells, its bucket access, its inbox, reading the contracts bucket.

A grantee of a `consume` offer pulls and acks its own durable `<grantee>-<offer>`, filtered to its grant; it never creates, changes or deletes consumers on another owner's stream. An ephemeral reader gets only NATS's filtered create subject, within the offer's cells. Use **one filter per ephemeral consumer**: nats.go's ordered consumer with several filters uses the unfiltered create subject, which is refused (bnox-graph C1T9). An owner reads its own streams fully, single messages included (`STREAM.MSG.GET`, `DIRECT.GET`).

## The host

```nix
bnox.nats = {
  root = "bghub";
  storeMax = "40GiB";                 # JetStream's file store, fixed (D015)
  storeHeadroom = "10GiB";            # default
  storeFit = "refuse";                # or "warn", when the declared need exceeds storeMax
  attention = { soft = [ 1.0 1.5 2.0 ]; host = [ 0.70 0.85 0.95 ]; intervalMin = 15; };
  host.splits.command.echo = { };     # the host's own space
  actors.mytool = { consume = [ "host-command-echo" ]; own.publish = [ … ]; };   # host services only
  grants.bh = [                       # base actors only; never a mode (D028)
    { owner = "bnox_graph"; offer = "admin"; orgs = [ "bg" ]; }   # grant name: bnox_graph.admin
  ];
  grants.bnox_mcp = [ { owner = "bnox_graph"; offer = "read"; orgs = "own"; } ];
  streamMaxAgeDaysCap = 90;
};
```

- **Actors**: things and their parts register themselves (type `thing` or `agent`), persons and their modes come from bnox_id's packet ([identity.md](./identity.md)), and `bnox.nats.actors` holds host services only. `ops` (platform work: `$JS.API.>` and the contracts bucket), `bnox-store`, each thing's `bnox-deploy-<thing>` and, with the echo fixture, `bnox-validate` are bnox's own. Actor names are one flat namespace. As `ops` on a root shell, natscli needs `--inbox-prefix <root>.inbox.ops` (its only inbox) and `NATS_NKEY=/var/lib/bnox/nats/ops.seed`.
- **Grants** fill an offer's `{actor}` and `{org}`. An org must be in the grantee's packet orgs; `"own"` and `"*"` mean all of them; `"-"` is no org (D025). One grant per offer per actor; its name is `<owner>.<offer>`.

## Storage (D015)

bnox sets `max_file_store` to `storeMax`, and checks that every on-disk stream's and bucket's `maxBytes` (or `softBytes`), plus the headroom, fits. A misfit is refused or warned (`storeFit`). A stream with neither is warned and counted as zero; its data is never blocked. `bnox-store-attention.timer` publishes `event.bnox-store.-.host.attention.<notice|warning|urgent>` when a soft cap or `storeMax` is crossed at the configured levels.

## Setup units (D035)

`bnox-nats-space-<owner>` (one per owner, after the broker, as `ops`) creates or updates its streams and buckets, creates or updates its durables and the grantees' durables to their declared config (v0.7.2, D060: a filter, ack wait, max deliver and max ack pending change in place; a change JetStream refuses, such as the deliver policy, fails the unit and leaves the durable as it was: bnox never deletes one, ops does by hand if the thing agrees, and the next run creates it), and for a thing publishes `<thing>.contract`, `<thing>.version` (`{contract, tag, rev}`) and `<thing>.playbook.<name>` from the pinned commit into `<root>-contracts`, deleting playbooks no longer shipped. The host's unit makes the contracts bucket.

## The backup actor (v0.8.0, D062)

```nix
bnox.nats.backup = {
  reader = "bnox_backup";                    # the thing whose units get its key, or "host"
  owners = [ "bnox_graph" "bnox_id" ];       # every stream and bucket of these owners
  streams = [ "bnox_wa-event-inbound" ];     # single streams
  buckets = [ "bnox_media-files" ];          # single buckets (<owner>-<bucket>)
};
```

`bnox-backup` is a host actor, above orgs: a snapshot copies a stream's files and cannot be split by org. On each listed stream and bucket (`KV_<bucket>`) it may read the stream's info, list and read its consumers, snapshot it and acknowledge the snapshot's chunks (`$JS.SNAPSHOT.ACK.<stream>.>`, which `ops` lacks: G165's "408 No Flow Response"). It may also list stream names. It may not create, change, delete or restore anything. Its key reaches only the reader's components, in the slot `nats_seed_bnox-backup` as `BNOX_BACKUP_SEED` (beside the thing's own `NATS_SEED`), with `BNOX_BACKUP_ACTOR`, `BNOX_BACKUP_INBOX` and `BNOX_BACKUP_STREAMS` (JSON). An unknown reader, owner, stream or bucket is refused.

**By hand, without a reader** (v0.9.2, D087). `reader = "host"` makes the same actor with the same permissions, but no thing gets its key: the seed stays in `/var/lib/bnox/nats/bnox-backup.seed`, root-only. A root shell then takes snapshots of the listed streams by hand:

```bash
sudo -i
nats --nkey /var/lib/bnox/nats/bnox-backup.seed --inbox-prefix <root>.inbox.bnox-backup \
  stream backup <stream> <folder>
```

Anything else (a stream not listed, a create, change or delete) is refused. `bnox-validate`'s backup checks are the same for either kind of reader.

**Folders, slots and units** (v0.12.0, D152, D153). The host may also grant the reader, beside the broker:

```nix
bnox.nats.backup = {
  # …
  state  = [ "bnox_wa" "bnox_mcp.data" ];   # a thing's state folders in its home, all or by name
  shared = [ "media" ];                     # bnox.shared.folders
  slots  = [ "bnox_wa/session_key" ];       # secret slot files, <thing>/<slot>; off unless listed (D143)
  stop   = [ "bnox_legacy-main.service" ];  # units of things that cannot pause themselves
  stopLeaseMaxSec = 900;                    # the longest stop it may ask for
};
```

A thing's files are its own (0700/0600), so the reader gets no mounts, groups or rights on them. Instead **the backup read helper** (`bnox-backup-read`, run as root, one instance per connection) listens on `/run/bnox/backup-read/sock`, which only the reader's user may open; a container reader sees that folder at the same path. Its units are told `BNOX_BACKUP_READ` (the socket) and `BNOX_BACKUP_GRANTS` (what is granted, JSON). One request line per connection; the answer is one status line, `ok` or `error <why>`, then for a read the folder or file as a tar stream (numeric owners):

| Request | Answer |
|---|---|
| `read state <thing> <name>` | `/var/lib/<thing>/state/<name>` |
| `read shared <folder>` | `/var/lib/bnox/shared/<folder>` |
| `read slot <thing> <slot>` | `/var/lib/bnox/secrets/<thing>/<slot>` |
| `stop <unit> <leaseSec>` | stops the unit; it is started again when the lease ends |
| `start <unit>` | starts it now and drops the lease |

Anything not granted is refused. A live folder may change while it is read (tar notes it in the journal); a thing that needs a still copy is paused first. An unknown thing, state name, folder, slot or unit is refused at evaluation, as are grants without a reader or with `reader = "host"`.

**Pause** (v0.12.0, D153, D071). Whenever the host has a backup actor, every thing on the broker may hear `request.bnox-backup.<org>.<owner>.backup.pause` and `.resume`, and `bnox-backup` may send them. The org routes the request to the install serving it (`-` for the default install). bnox reserves the subjects; a thing answers if it can pause (its backup facet's `pause: "self"`): it holds still, replies, and resumes by itself when the request's lease (`{"leaseSec": n}`) ends, or on `resume`. A thing that cannot pause ignores it.

## The restore actor and the scratch broker (v0.12.0, D140, D073, D074)

```nix
bnox.nats.restore = { reader = "bnox_restore"; switchMaxMinutes = 120; };   # or "host"; not the backup reader
bnox.nats.scratch = { enable = true; port = 4223; storeMax = "10GiB"; };
```

`bnox-restore` is a host actor whose key reaches only the reader's components (slot `nats_seed_bnox-restore`, as `BNOX_RESTORE_SEED`, with `BNOX_RESTORE_ACTOR` and `BNOX_RESTORE_INBOX`). On the live broker it reads stream info and lists only.

**The restore switch.** A person turns it on as root on the host: `bnox-restore-switch on [minutes]` (at most `switchMaxMinutes`), `off`, `status`. While it is on, `bnox-restore` may also restore streams from snapshots, delete or change a stream (to retire the one a restore replaces), and publish into stored subjects (to copy messages in by hand); never the contracts bucket's stream. The switch is the file `/var/lib/bnox/nats/restore-switch` holding its end time; `bnox-nats-auth` merges the rights while it is in the future and reloads the broker, and a timer reruns it at the end, so it turns off by itself (the rights go a few seconds after the end time, once the broker has reloaded).

**Writing folders and slots back.** With backup grants (`bnox.nats.backup.state`, `.shared`, `.slots`) and a reader thing, `bnox-restore-write`, run as root per connection, listens on `/run/bnox/restore-write/sock`, which only the restore reader may open (`BNOX_RESTORE_WRITE`). Only while the switch is on: `write state <thing> <name>`, `write shared <folder>` or `write slot <thing> <slot>`, then a tar of that folder or file on the same connection; one status line answers. The new copy is unpacked beside the target, owned and moded as bnox makes it, and swapped in; the old one is kept as `.<name>.before-restore-<time>`. A state folder is refused while any of its thing's units runs.

**The scratch broker.** A second nats-server on `127.0.0.1:<port>` with its own folder (`/var/lib/bnox-scratch`), where only `bnox-restore` can log in, with full rights. The reader's units are told `BNOX_RESTORE_SCRATCH` (a container reaches it as `10.0.2.2`). Restores there need no switch; whatever uses it wipes it after.

**Swaps** go through host config at a switch (`bnox.nats.map`, v0.10.0); run-time swaps are not built (D154).

**Restore is by hand, as `ops`.** `ops` may publish restore chunks (`$JS.SNAPSHOT.RESTORE.>`). The stream must not exist, so a restore is:

```bash
sudo -i
export NATS_NKEY=/var/lib/bnox/nats/ops.seed
nats --inbox-prefix <root>.inbox.ops stream rm <stream> -f
nats --inbox-prefix <root>.inbox.ops stream restore <backup-folder>
```

## Reload, not restart (D022)

`bnox-nats-auth` reloads the broker when only users or permissions changed and restarts it only when its settings changed (or a reload is refused), saying which. NATS things restart only on a real restart.

**At a switch (v0.12.0, D158).** `bnox-nats-keygen` and `bnox-nats-auth` are reloaded, not restarted, when they change: a restart of either would restart the broker, which requires them (before v0.12.0, any switch that changed permissions did, finding 3XMZ). Their reload reruns the same scripts; `bnox-nats-auth`'s first reruns the keys, so a new identity's key exists, then makes the choice above. A switch that changes only users or permissions keeps the broker running; one that changes its settings restarts it once.

## Separate parts

See [things.md](./things.md): a part's own cells (`own`), the durables (`consumers`) and buckets (`buckets`) of its thing it uses, its seed slot `nats_seed_<actor>`.

## Checking

`nix flake check` runs the evaluation tests (`tests/broker.nix`, `tests/traffic.nix`). On a host, `sudo bnox-validate`: [validate.md](./validate.md).
