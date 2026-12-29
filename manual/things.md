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

## A thing or a library (D069)

A capability is **a thing** when it needs an identity of its own: its own Unix user, broker key, grants and units. Make it a thing when any of these holds: it keeps a secret or session its callers must not see; it enforces a rule against callers trusted less; there must be one shared instance (one sign-in, one rate limit, one connection per account); its actions should be visible on the broker.

It is **a library** only when all of these hold: it keeps no long-lived secret of its own (it borrows short-lived credentials, e.g. from bnox_auth); its caller sets the policy; and a broker hop would cost too much in data or latency. A library has no grants of its own: every program that uses it needs its own outbound routes, credentials and shares in host config.

**Pinning a library.** A library lives in its own repo as a flake with semver tags. Each user pins it in its own `flake.lock` (a Go library comes from the flake input, not a Go proxy); `bnox-deploy` copies locked inputs to the host, private ones included (D067). bnox needs nothing else for it. Files from another thing's release at run time stay `uses.<slot>` (D033), not a library.

## Facets (v0.11.0)

A **facet** is a section of a thing's manifest that another thing, its **hosting thing**, defines: the graph facet is bnox_graph's, the backup facet is bnox_backup's (bnox-backup `facets/backup.json`; v0.12.0, D148). bnox checks a facet and publishes it per org without knowing what it means (D106, D108, D109; spec 5KJN).

**Using a facet.** In `.bnox/thing.nix`:

```nix
facets.graph  = { manifest = "graph/manifest.json"; };                    # refused where no thing hosts it
facets.backup = { manifest = "backup.json"; optional = true; };           # skipped with a notice there (D108)
```

The file is JSON, a path in the repo outside `.bnox/`, and not one of the `manifestInputs` or an artifact's path. It is the one file a deploy may change without a rebuild: at a deploy, bnox reads it from the tagged commit, checks it, and publishes it once the release is up (D109 F4). Adding, removing or renaming a facet changes `.bnox/`, so that needs a rebuild.

Keys in the contracts bucket (D109 F3): `<thing>.facet.<name>` for the default install, `<thing>.org.<org>.facet.<name>` for each org of a further install.

**Hosting a facet.** The hosting thing ships two files in its release: a **description**, named by the artifact `facet-<name>`, and the JSON Schema for facet files, which the description's `file_schema` names, in the same folder:

```nix
artifacts."facet-graph" = { path = "facets/graph.json"; };
```

```json
{
  "facet": "graph",
  "description_version": 1,
  "entry": { "manifest": { "type": "path", "required": true } },
  "file_schema": "graph-manifest.schema.json",
  "version_field": "version",
  "always_present": ["bnox_graph", "bnox_graph_core"],
  "references": [
    { "name": "request-names-an-offer", "each": "requests.<owner>.read[]", "owner": "<owner>", "in": "offers.read[]", "match": "item-or-type" },
    { "name": "dependency-met", "each": "depends_on.<section>", "owner": "<section>", "check": "version-in-range" },
    { "name": "link-targets-an-offer", "each": "mapping[].links[].to", "owner": "section-of-value", "in": "offers.read[]", "match": "type" },
    { "name": "reads-own-stream", "each": "streams[]", "owner": "self", "in": "streams" }
  ]
}
```

- **Paths** (`each`, `in`): dotted field names; `name[]` takes each element of a list; `<var>` takes each key of a map and binds it; `a | b` joins alternatives.
- **`owner`**: whose facet `in` is read from. A `<var>` bound in `each` names a thing (owners are thing names: a graph section has its thing's name, D124); `section-of-value` is the part of the value before its first dot (`bnox_xero.Account` → `bnox_xero`, compared as `Account`); `self` checks a value against what the thing itself declares: `in` is `streams` (its splits, as `<kind>.<split>`), `buckets` or `state` (folder names, as in its manifest) (D108, D109 F6). An owner in `always_present` is not checked, nor is a reference within the facet's own thing: a `section-of-value` value with no section part, or an owner that is the thing itself (D123).
- **`match`**: `exact` (the default); `item-or-type` (the value or a dotted prefix of it is in the list: `Product` covers `Product.Notes`); `type` (the value's part before its first dot is that of some item).
- **`check: version-in-range`**: the value is a range in bnox's form with dotted versions (`">=2.3.0 <3"`; missing parts are 0), met by the owner's `version_field`.

A description of a version bnox does not know, or with an unknown field, is refused. A change to the description or schema changes a path artifact, so the hosting thing needs a rebuild for it.

**The checks** (D109 F5), by `bnox-facet`:

1. **Shape:** the file against the hosting thing's JSON Schema (`santhosh-tekuri/jsonschema`, drafts 4 to 2020-12).
2. **Self references** (rules with owner `self`).
3. **References per org:** for each org the install serves, the owner's facet for that org must exist and allow the value.
4. **Dependents:** a deploy that would break another thing's facet is refused.

At a rebuild, the build runs checks 1 and 2 for every facet file (a failure fails the build), and `bnox-nats-facets`, after the owners' setup units, runs all four over every facet together and then publishes them all, or none if any fails. It also deletes facet keys no longer shipped. At a deploy, the thing's build unit runs all four on the new files against what is published, before it builds anything, and refuses the deploy if any fails. The refusal names the first problem, and the deployer's output shows it (v0.11.1, DPA4); every problem is in `journalctl -u <thing>-build`. `bnox-validate` checks what is published (validate.md). A facet deployed after the last rebuild is kept in `/var/lib/bnox/pins/facets/<install>/`, and `bnox-nats-facets` publishes that copy at later switches while the release stays deployed.

Refused at evaluation: a facet whose hosting thing is not on the host (unless `optional`), a facet file under `.bnox/` or missing from the pinned commit, a description or schema missing, and two things hosting one facet.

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

`BNOX_THING`, `BNOX_PART`, `BNOX_INSTANCE`, `BNOX_HOME`; for NATS things `NATS_URL`, `BNOX_NATS_ROOT`, `BNOX_NATS_ACTOR`, `BNOX_NATS_INBOX`, `BNOX_NATS_CONTRACTS`; `BNOX_ORGS` (its orgs from the packet, JSON), `BNOX_GRANTS` (each of its grants and the orgs it covers, JSON, D050), `BNOX_DEPS` (its declared ranges, JSON); when they apply: `BNOX_PORT_<NAME>` (its named ports, D063), `BNOX_BACKUP_ACTOR`, `BNOX_BACKUP_INBOX` and `BNOX_BACKUP_STREAMS` (the backup actor's reader, D062), `BNOX_BACKUP_READ` and `BNOX_BACKUP_GRANTS` (its read helper and grants, D152), `BNOX_RESTORE_ACTOR`, `BNOX_RESTORE_INBOX`, `BNOX_RESTORE_WRITE` and `BNOX_RESTORE_SCRATCH` (the restore actor's reader, D140), `BNOX_BASE_URL` and `BNOX_INBOUND` (its granted addresses, D024), `BNOX_STATE_<NAME>`, `HTTPS_PROXY`, `BNOX_IDENTITY_PACKET`, `BNOX_PEOPLE`, `BNOX_PEOPLE_KEYS` and `BNOX_PEOPLE_GRANTS`, `BNOX_GATEWAY_MODE` (a gateway's mode in effect, D065); then its declared env.

## Start order and the start check

Every unit of a NATS thing starts after the broker, its keys and its owner's setup unit (`bnox-nats-space-<thing>`), and after its callees' units (wanted, not required). It restarts with a real broker restart. Its own setup unit is wanted and ordered, not required: a re-run of it (a changed contract, playbook or stream setting at a switch) restarts no unit of the thing, and a unit whose setup unit is not active refuses to start, saying so (v0.11.2, D145; before, every such re-run restarted the thing's containers and gateways, which a switch's dry run did not list). Before it starts, bnox checks each callee's published contract version against the declared range with the unit's own key, and refuses to start on a mismatch (D016, D035). A callee cycle fails evaluation.

## Agents

An agent is a thing typed `agent` (hermes: one repo `bnox-hermes`, pinned as che, brix and speirsnix). It self-installs in its home (`execStart = "{home}/.local/bin/hermes …"`), has its own outbound grant, takes other things' artifacts through `uses` and briefs through `hostFiles`, and may be kept `stopped` (D033).
