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

Everything derives from the owner's name: actor `<owner>`, streams `<owner>-<kind>-<split>` (each over two subjects, the bare split `<root>.<kind>.*.*.<owner>.<split>` and `<root>.<kind>.*.*.<owner>.<split>.>`, so a message to the bare split is stored too), buckets `<owner>-<bucket>` (stream `KV_<owner>-<bucket>`), the durables bnox makes for grantees `<grantee>-<offer>`.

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

**Restore is by hand, as `ops`.** `ops` may publish restore chunks (`$JS.SNAPSHOT.RESTORE.>`). The stream must not exist, so a restore is:

```bash
sudo -i
export NATS_NKEY=/var/lib/bnox/nats/ops.seed
nats --inbox-prefix <root>.inbox.ops stream rm <stream> -f
nats --inbox-prefix <root>.inbox.ops stream restore <backup-folder>
```

## Reload, not restart (D022)

`bnox-nats-auth` reloads the broker when only users or permissions changed and restarts it only when its settings changed (or a reload is refused), saying which. NATS things restart only on a real restart.

## Separate parts

See [things.md](./things.md): a part's own cells (`own`), the durables (`consumers`) and buckets (`buckets`) of its thing it uses, its seed slot `nats_seed_<actor>`.

## Checking

`nix flake check` runs the evaluation tests (`tests/broker.nix`, `tests/traffic.nix`). On a host, `sudo bnox-validate`: [validate.md](./validate.md).
