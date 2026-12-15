# Things (v0.6.0)

A **thing** is an application bnox hosts: a webapp, an HTTP API, a NATS service, a daemon, an agent or a static site. Each lives in its own repo and is released by tag. A host runs a thing at a pinned release. Spec: `docs/corpus/261206115859-FAA8.md`; decisions bnox D012–D043.

## Declaring a thing on a host

Every thing is **pinned** (bnox D023). The host's pins file names its repo, tag and commit, and bnox reads its `.bnox/` from that commit. A host never sets `source`.

```nix
bnox.pins = { file = ./pins.json; repoPath = "hosts/myhost/pins.json"; deployers = [ "bh" ]; };
bnox.things.myapp = {
  enable = true;
  components.web = { };                 # the components the host runs
  env.LOG_LEVEL = "debug";              # overrides a key the thing declares (D034)
};
```

Pinning and deploying: [deployment.md](./deployment.md). bnox's own fixtures are switched on with `bnox.fixtures.<name>.enable` (echo, egress-probe, sandbox-probe; D026, D043).

## The `.bnox/` folder

```
myapp/
├── .bnox/
│   ├── thing.nix      the manifest: NATS, space, deps, artifacts, env, …
│   └── web.nix        one file per component
└── flake.nix          images.<system>.<component>; packages.<system>.<name>
```

## `thing.nix`

```nix
{
  nats = true;                               # it uses the broker (it then needs a space)
  actorType = "thing";                       # or "agent" (D033)
  components = [ "web" "worker" ];
  contract = 3;                              # the contract version it serves
  deps = { bnox_graph = ">=24 <30"; };       # callee -> range ("" = any) (bnox-bg D648)
  # or, with the offers it needs granted (v0.7.0, D056): a missing grant fails evaluation
  # deps = { bnox_graph = { range = ">=24 <30"; offers = [ "section" "notice" ]; }; };
  fixedName = "bnox_stock";                  # optional: the only host name it may have (v0.7.0, D057)
  space = { … };                             # streams, buckets, consumers, offers: broker.md
  outbound = [ "api.xero.com" ];             # traffic.md
  artifacts = {                              # all from the pinned tag (D038)
    contract  = { path = "contract/contract.json"; };   # published by bnox
    playbooks = { path = "playbooks"; };                # one key per file
    front     = { package = "front"; };                 # packages.<system>.front
  };
  checks = { package = "bnox-checks"; };     # its own checks: validate.md
  manifestInputs = [ "contract/sheets.json" ];   # files outside .bnox/ this manifest reads (D046)
  env = { LOG_LEVEL = "info"; SITE = "{thing}.example"; };   # plain values, never secrets
  state.db = { mount = "/state"; };          # /var/lib/<user>/state/db, kept
  tmp = true;                                # or { sizeMiB = 512; }
  shared.media = { access = "rw"; mount = "/media"; };       # granted by the host per org
  shares.libraries = { state = "db"; path = "libraries/{org}/{reader}"; };   # lent read-only, per reader (D055, traffic.md)
  secrets = [ "api_key" ];                   # slots for non-separate components (D041)
  identityPacket = true;                     # asks for bnox_id's packet (D031): identity.md
  gateway.mode = "mcp";                      # acts for people in that mode (D018)
  uses.plugins = { };                        # slots for other things' artifacts (D033)
  hostFiles = [ "briefs" ];                  # folders the host may fill
}
```

A manifest may read other files of its repo (they come from the pinned commit) only if it lists them in `manifestInputs`; an unlisted read is not guarded by the deploy check (D046).

A `deps` key is the callee's host name; evaluation refuses a key with no enabled thing of that name (D057). With `offers`, each named offer must be granted (`bnox.nats.grants`) to the actor that calls: the thing's own actor when it runs a unit of its own; a separate part lists the dep offers it uses in its own file (`depOffers = { bnox_graph = [ "section" ]; };`), checked against the part's actor. A grant covering fewer orgs than the caller's packet orgs is warned (D056). The host may set `bnox.things.<name>.deps` (and `gateway.mode`) per install, replacing the manifest's values for that install, under the same checks (v0.8.2, D064).

`{thing}` (the host's name for the thing, D011), `{home}` (the unit's home) and `{package}` (D021) may appear in `execStart`, `env` values, `state` mounts, `outbound`, `routes` and cells.

**Named ports** (v0.8.0, D063). A thing installed under several host names (D011) gets the same numbers everywhere a manifest writes a number. Instead, a manifest may name its ports, and bnox numbers them per host name:

```nix
ports = [ "front" "admin" ];      # .bnox/thing.nix
```

`{port:<name>}` is the number for this host name. It may appear in `execStart` and `env` values, a separate part's `hardening.loopback` (`loopback = [ "{port:front}" "nats" ];`) and a component's `ingressPort` (`ingressPort = "{port:admin}";`). Every unit of the thing is told `BNOX_PORT_<NAME>` (`-` becomes `_`). Numbers are given from `bnox.ports.base` (19000), in order of thing and name. The host may pin one (`bnox.things.<t>.portPins.<name> = 19500;`), and the others skip pinned numbers. A port name the manifest does not list, a pin for no name, two names on one number, and a number that is an outbound proxy's are refused. Plain numbers keep working.

## Component files

```nix
{
  shape = "webapp";                 # static-site | webapp | http-api | nats-api | daemon
  runtime = "container";            # or "host-install"
  ingressPort = 8096;
  routes = [ "/google/cb" ]; exposure = "public";   # traffic.md
  execStart = "{package}/bin/front --port 18300";   # host-install
  package = "front";                # host-install: run a pinned package (D038)
  site = "public";                  # static-site: the artifact it serves (D020)
  hostInstall = { loginShell = true; nixLd = true; unixSockets = true; };   # host-install (D033)
  hardening = { memoryMaxMiB = 1500; cpuQuotaPercent = 100; tasksMax = 64; };   # resource limits, on every component
  hardening = { memoryHighMiB = 300; memorySwapMaxMiB = 0; oomScoreAdjust = 1000; cpuWeight = 20; };   # v0.9.0 (D068)
  env, state, tmp, shared, secrets, outbound;       # as in thing.nix, for this component

  # a separate part: its own user, actor and hardening
  separate = true;
  hardening = { network = "none"; loopback = [ "nats" ]; imageUid = 1000; writable = [ "cache" ]; };   # part-only keys: refused on a non-separate component (D068)
  perInstance = true;               # one per host-listed instance
  actorType = "agent";
  own.publish = [ … ];              # cells in its thing's space
  consumers = [ "google" ];         # durables of its thing it pulls and acks (D039)
  buckets = { notes = "read"; };    # buckets of its thing it reads or writes (D042)
  reads = [ { part = "sandbox"; path = "sessions"; } ];
}
```

A separate part gets the slots its own file declares and its own seed, never its thing's slots (D041). A thing whose every component is a separate part keeps its actor for checks and contract reads, but gets no consumer rights on its streams (D040); it reads its streams' and durables' info (stream info, consumer info, names and list), so its checks can inspect them (v0.6.2, D053).

## What the host adds

| Host key | What it does |
|---|---|
| `bnox.things.<t>.env.<K>` | overrides a declared env key (an undeclared key is refused). It reaches every component that declares `K`, separate parts included; to set two components apart, declare distinct keys |
| `bnox.things.<t>.stopped` | installed and keyed, never started by bnox: no target or other unit wants it (a caller is only ordered after it), a deploy does not restart it, a slot change only try-restarts it (v0.6.4); start it by hand |
| `bnox.things.<t>.uses.<slot>.<name> = { thing; artifact; }` | links another pinned thing's artifact read-only at `<home>/<slot>/<name>` |
| `bnox.things.<t>.hostFiles."briefs/x.md" = ./x.md` | a file under a folder the thing declares |
| `bnox.things.<t>.gateway.enable` | places the people's keys the packet consents to (D018) |
| `bnox.things.<t>.deps`, `.gateway.mode` | per install, replacing the manifest's (D064) |
| `bnox.things.<t>.heldKeys = [ "bh_proxy" ]` | named mode keys for an agent, with the packet's consent |
| `bnox.things.<t>.components.<c>.instances` / `.tighten` | a part's instances; tighter limits for any component, never looser (the stricter value wins) |
| `bnox.shared.folders.<f> = { org; }` / `bnox.shared.grants` | shared folders: traffic.md |
| `bnox.things.<t>.portPins.<name> = <port>` | a fixed number for a named port (v0.8.0, D063) |

## What every unit is told (D038)

`BNOX_THING`, `BNOX_PART`, `BNOX_INSTANCE`, `BNOX_HOME`; for NATS things `NATS_URL`, `BNOX_NATS_ROOT`, `BNOX_NATS_ACTOR`, `BNOX_NATS_INBOX`, `BNOX_NATS_CONTRACTS`; `BNOX_ORGS` (its orgs from the packet, JSON), `BNOX_GRANTS` (each of its grants and the orgs it covers, JSON, D050), `BNOX_DEPS` (its declared ranges, JSON); when they apply: `BNOX_PORT_<NAME>` (its named ports, D063), `BNOX_BACKUP_ACTOR`, `BNOX_BACKUP_INBOX` and `BNOX_BACKUP_STREAMS` (the backup actor's reader, D062), `BNOX_BASE_URL` and `BNOX_INBOUND` (its granted addresses, D024), `BNOX_STATE_<NAME>`, `HTTPS_PROXY`, `BNOX_IDENTITY_PACKET`, `BNOX_PEOPLE`, `BNOX_PEOPLE_KEYS` and `BNOX_PEOPLE_GRANTS`, `BNOX_GATEWAY_MODE` (a gateway's mode in effect, D065); then its declared env.

## Start order and the start check

Every unit of a NATS thing starts after the broker, its keys and its owner's setup unit (`bnox-nats-space-<thing>`), and after its callees' units (wanted, not required). It restarts with a real broker restart. Before it starts, bnox checks each callee's published contract version against the declared range with the unit's own key, and refuses to start on a mismatch (D016, D035). A callee cycle fails evaluation.

## Agents

An agent is a thing typed `agent` (hermes: one repo `bnox-hermes`, pinned as che, brix and speirsnix). It self-installs in its home (`execStart = "{home}/.local/bin/hermes …"`), has its own outbound grant, takes other things' artifacts through `uses` and briefs through `hostFiles`, and may be kept `stopped` (D033).
