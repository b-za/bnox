# The broker (v0.4.0)

bnox runs one NATS broker per host. Every identity logs in with its own nkey;
nobody connects anonymously. From v0.4.0 the subjects follow one grammar
(bnox D008; its design in bnox-bg D634–D638, spec SP58).

## Subjects

```
<root>.<kind>.<actor>.<org>.<owner>.<split>.<rest…>
```

| Position | Holds |
|---|---|
| `root` | the host's `bnox.nats.root` (default `bnox`) |
| `kind` | `command`, `event`, `record` (stored), `request` (never stored; reply to the actor's inbox) |
| `actor` | on whose behalf the message exists: the caller of a command or request, still the caller on its answer, the owner itself on an event nobody asked for |
| `org` | the organisation, `-` for none |
| `owner` | the thing whose space it is, or `host` |
| `split` | the owner's stream within the kind |
| `rest` | the owner's own (action, key, …) |

An owner's **space** is every subject with its name in the owner slot.
Inboxes are `<root>.inbox.<actor>.>`: set your client's inbox prefix to
`BNOX_NATS_INBOX`.

**Streams**: one per (kind, owner, split), named `<owner>-<kind>-<split>`
(e.g. `shop-event-journal`), over `<root>.<kind>.*.*.<owner>.<split>[.>]`.

## A thing's space (`.bnox/thing.nix`)

```nix
{
  nats = true;
  components = [ "main" ];
  space = {
    # the streams: splits.<kind>.<split> (command, event, record only)
    splits = {
      command.main = { };                 # kept 7 days (the default)
      event.main = { };
      event.journal = { maxAgeDays = 0; }; # kept forever
      # maxBytes = N: a cap, new writes refused at it; stored = false: no stream
    };
    # cells the thing's own identity uses: <kind>.<actor>.<org>.<owner>.<split>[.<rest>]
    own = {
      subscribe = [ "command.*.*.shop.main.>" ];
      publish = [ "event.*.*.shop.main.>" ];
    };
    # what others may be granted: {actor} and {org} in their slots
    offers.buyer = {
      publish = [ "command.{actor}.{org}.shop.main.buy" ];
      subscribe = [ "event.{actor}.{org}.shop.main.>" ];
    };
  };
}
```

Every cell must be in the thing's own space, name a kind from the list,
and (for stored kinds) a split it declares; anything else fails evaluation.
bnox adds the rest itself: the JetStream cells to consume the thing's own
streams, its inbox, reading the contracts bucket.

**`{thing}`** (v0.5.1, bnox D011): in `space` and in a part's `own`,
`{thing}` is the host's name for the thing. One repo and tag can then be
pinned under several names, each its own owner, streams and actors (kiem:
each persona its own thing):

```nix
own.publish = [ "event.{thing}.*.{thing}.main.>" ];
offers.watch.subscribe = [ "event.{actor}.{org}.{thing}.main.>" ];
```

In the pins file each name is its own entry with the same `url`, `tag` and
`rev`; each gets its own `/srv/<name>`, build and units (Nix builds the
image once). Keep names short: users are capped at 32 characters.

## The host

```nix
bnox.nats = {
  root = "agenthub";
  # the host's own space (deploy events have event.deploy already)
  host.splits.command.echo = { };
  host.offers.echo.publish = [ "command.{actor}.{org}.host.echo.>" ];
  # the actor register: agents, people, host services (things and their
  # separate parts register themselves)
  actors.che.type = "agent";
  actors.bh.type = "person";
  actors.echo = { type = "host"; consume = [ "host-command-echo" ]; own.publish = [ "event.*.*.host.echo.>" ]; };
  # grants fill the actor and org slots: an actor only acts as itself
  grants.che = [ { owner = "shop"; offer = "buyer"; orgs = [ "bg" ]; } ];
  streamMaxAgeDaysCap = 90; # optional: the host caps retention
};
```

Actor names are one flat namespace: a name registered twice is refused.
`ops` (platform work: `$JS.API.>`) and each thing's deploy unit
(`bnox-deploy-<thing>`, its events on `event.bnox-deploy-<thing>.-.host.deploy.<thing>.<step>`)
are bnox's own actors.

## The legacy path

Owners not yet on the grammar keep host-written identities with absolute
subjects:

```nix
bnox.nats.legacy.gsheet = { publish = [ … ]; subscribe = [ … ]; publishDeny = [ … ]; readers = null; };
```

A legacy identity may also replace one of bnox's own (e.g. `ops`), and may
be granted offers like any actor. A NATS thing without a `space` needs one.
Streams for legacy subjects are the host's own; list their subjects in
`bnox.nats.validate.storedSubjects`.

## Separate parts (`.bnox/<component>.nix`)

```nix
{
  shape = "daemon";
  runtime = "host-install";       # separate parts: host-install only in v0.4.0
  execStart = "…";
  separate = true;                # own user, hardening, actor
  perInstance = true;             # one per host-listed instance
  actorType = "agent";            # thing | agent | person
  hardening = {
    network = "localhost";        # or "none"
    memoryMaxMiB = 2048;
    tasksMax = 64;
    capabilities = [ ];           # none by default
    writable = [ ];               # paths under its home besides the home itself
  };
  own.publish = [ … ];            # cells in the thing's space
}
```

and on the part that reads another's files (never writes):

```nix
reads = [ { part = "sandbox"; path = "sessions"; } ];
```

The target's home becomes 0710 and the path `2750` (setgid since v0.5.1), group `<target>-read`; the reader joins it. The writer's umask must leave group read. A part may also narrow its loopback reach (`hardening.loopback`, v0.5.1): [traffic.md](./traffic.md).

The host lists instances and may only tighten:

```nix
bnox.things.agentbox.components.sandbox = {
  instances = [ "kiem" ];
  tighten = { memoryMaxMiB = 1024; tasksMax = 32; network = "none"; };
};
```

Each instance runs as user `<thing>-<instance>` (a non-instanced separate
part: `<thing>-<part>`) with home `/var/lib/<user>`, unit
`<thing>-<part>-<instance>`, actor `<instance>` (or `<thing>-<part>`), its
seed in the slot `nats_seed_<actor>`, and in its environment `BNOX_THING`,
`BNOX_PART`, `BNOX_INSTANCE`, `NATS_URL`, `BNOX_NATS_ROOT`,
`BNOX_NATS_ACTOR`, `BNOX_NATS_INBOX`.

## Checking

- `nix flake check` in bnox runs the evaluation tests (`tests/broker.nix`).
- `sudo bnox-validate` on a host: anonymous connections refused; every
  identity refused on every probe it is not allowed; accepted on its grammar
  cells that nothing stores (legacy identities: refusals only).

Outbound and inbound traffic per thing come in v0.5.0 (bnox-bg D638).
