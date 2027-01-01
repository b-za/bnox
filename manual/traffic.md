# Traffic: rootless containers, outbound, inbound, shared folders (v0.5.0–v0.6.0)

bnox D009 (bnox-bg D639); a container part's sandbox, v0.5.1: bnox D010. What a thing declares in its `.bnox`, what the host grants, and what bnox does with the two. Evaluation tests: `tests/traffic.nix`.

## Rootless containers

A thing's containers run rootless, as the thing's own user, unless the host says otherwise:

```nix
bnox.things.<name>.rootless = false;   # default true; the host's setting, not the manifest's
```

- The user lingers and gets subordinate ids; podman's runtime dir is `/run/bnox/rootless/<user>`; the cgroup manager is cgroupfs, so conmon, slirp4netns and the container stay in the unit's own cgroup.
- Slots reach podman as systemd credentials (`/run/credentials/<unit>/<slot>`); the slot files stay root-only.
- Since v0.5.1 the user's image storage is `/var/lib/bnox/rootless/<user>/storage`, outside its home (bnox-bg G168): with keep-id the container's root is not the home's owner and could not reach a root filesystem under a home a part reads (0710 in an unmapped group). A user's storage from v0.5.0 under `~/.local/share/containers` is no longer used and may be deleted.
- The build keeps a gc-rooted link to the built image, `/var/lib/bnox/images/<thing>/<comp>.current`; the container unit loads it into its user's storage at start.
- A rootless unit has no private mount namespace (ProtectSystem and the like): podman's pause process outlives the unit and later calls join its mounts (bnox-bg G167). Its bounds are the unprivileged user, its user namespace and the unit's IP rules.
- A host-config folder a rootful container wrote as root must be handed to the thing's user when the thing turns rootless.

## Separate container parts

A component marked `separate` may be a container. Each instance gets its own user (`<thing>-<part>`, or `<thing>-<instance>` per instance), runs rootless, is its own actor (seed slot `nats_seed_<actor>`), has its home mounted at the same path, and is told `BNOX_THING`, `BNOX_PART`, `BNOX_INSTANCE`, `BNOX_HOME` and its NATS actor variables. Its `hardening` applies, and the host may only tighten. That means network `localhost`|`none` and the resource limits: `memoryMaxMiB`, `tasksMax`, `cpuQuotaPercent` (since v0.8.3), and since v0.9.0 (D068) `memoryHighMiB`, `memorySwapMaxMiB`, `oomScoreAdjust` (0–1000, raise only) and `cpuWeight`. Capabilities are refused for container parts. Host-install parts: [broker.md](./broker.md).

v0.5.1 (bnox D010), for a sandbox:

```nix
hardening = {
  network = "localhost";
  loopback = [ 18300 "nats" ];   # the only loopback ports it reaches; null (default) = all
                                 # "{port:front}": a named port, numbered per host name (v0.8.0, D063; things.md)
  imageUid = 1000;               # the image's user is the part's user (container parts)
};
```

- **`loopback`** (any separate part): its user reaches only those ports on loopback, `"nats"` meaning the broker (4222), plus its own outbound proxy when it has a grant; enforced per user in `bnox_egress`, before the loopback accept. Refused with network `none`; a part with a NATS identity that leaves out `"nats"` is warned. A container part reaches loopback through slirp as `10.0.2.2`, which is the host's loopback as its user. A slirp container with an inbound route also allows its own address `10.0.2.100`, where podman's port forwarder reaches it (v0.6.1, D036 point 5).
- **`imageUid`** (container parts): bnox runs the container with `--userns=keep-id:uid=<n>,gid=<n>`, so the image's non-root user is the part's user on the host and what it writes in its home is the part's. Without it, the container's root is the part's user (v0.5.0) and any other image uid maps to a subordinate id nothing on the host can read.
- **`reads`** paths are setgid (`2750`): files and folders the target writes there land in `<target>-read`. The writer keeps a umask that leaves group read (e.g. `027`).

## Outbound

The thing (`thing.nix`) or a separate part (its own file) declares what it reaches:

```nix
outbound = [ "api.xero.com" "smtp.gmail.com:465" ];   # a domain covers its subdomains; 443 unless a port is named; "any"
```

The host grants a ceiling per actor; the actor gets the overlap (an ask the host does not grant is warned):

```nix
bnox.outbound.grants.<actor> = [ "xero.com" ];
```

- Each actor with a grant gets a tinyproxy as `bnox-out-<actor>` on `127.0.0.1:<port>`, and its units get `HTTPS_PROXY` (`http://10.0.2.2:<port>` inside a rootless container).
- **Its port** (v0.13.0, D160) is, first found: the host's `bnox.outbound.ports.<actor> = 18150;`, the port the actor asks for in its own file (`outboundPort = 18150;` in `thing.nix`, or in a separate part's file; a part per instance asks for none, its instances are the host's), or bnox's register (`modules/things/outbound-register.nix`). bnox never picks one, so adding or removing a thing moves no other port. A new thing claims a free number in the register by pull request to bnox and asks for the same number in its own file; a number the register doesn't list for it, or lists differently, is warned. Refused: an actor with a grant and no port, two actors on one port (each named, with where its port came from), and a proxy on a component's `ingressPort`; a host override for an actor with no proxy is warned. A further install of a thing asks for the same port as its first, so the host gives it another. `bnox.egress.proxyPortBase` is gone. validate shows each proxy's port and where it came from, and checks its own proxy holds it.
- nftables table `inet bnox_egress`: a proxy's port serves only its actor's user; an actor's user sends nothing off the host itself; a proxy's user reaches its granted ports and DNS.
- A rootful container's traffic is root's: its grant does not bind it (warned) until the thing is rootless.

## The lockdown

On by default. Everyone but root and what the host lists sends nothing off the host (DNS, DHCP and NTP excepted):

```nix
bnox.egress = {
  lockdown = true;
  allow = [ { user = "caddy"; ports = [ 443 ]; } { group = "nixbld"; ports = [ 443 ]; } ];
  extraRules = [ "oifname \"lo\" tcp dport 8890 meta skuid != 0 drop" ];   # before the loopback accept
};
```

## Inbound

A component declares its routes and the most exposure it accepts, beside its `ingressPort`:

```nix
{ shape = "http-api"; ingressPort = 8096; routes = [ "/google/cb" ]; exposure = "public"; }   # local | tailnet | public
```

The host grants routes:

```nix
bnox.inbound.grants = [ {
  thing = "google_auth"; component = "google_auth";
  routes = [ "/google/cb" ];       # null: every declared route
  host = "hub.example.com";
  level = "public";                # local | tailnet | public, no more than the component accepts
  sources = [ ];                   # optional address list
  tls = null;                      # acme | internal; default: acme when the name has a public route
} ];
```

One Caddy site per hostname: each route (longest prefix first) proxies to `127.0.0.1:<ingressPort>` behind a remote-address guard for its level (local: loopback; tailnet: loopback and `bnox.inbound.tailnetRanges`; public: anyone) and its sources; a path no route serves answers 404. A public route opens 80 and 443. Login stays the application's. The older `domain` on webapp and http-api components still works; a name may not be both.

## v0.6.0

- **Default outbound** (D036, D052): bnox adds Caddy (80, 443, for ACME) and the Nix builders (every port: their fixed-output fetches use git, http and https) to `bnox.egress.allow`; a host's list adds to them, and removes them only with `lib.mkForce`. Pinned builds go through the Nix daemon, so fetches run as the builders.
- **A rootless stop** ends with 143 or 137: counted as success, not `failed`.
- **A fresh host's first boot** (G164): podman's folders are made at every boot.
- **`{thing}`** also in `outbound` and `routes`.
- **Static sites** (D020) use routes: a `static-site` component names its files as an artifact (`site = "public"`), declares `routes` and `exposure`, and the host grants them; bnox serves the files from the pinned commit. The component `domain` is gone.
- **Granted addresses** (D024): a component is told `BNOX_INBOUND` (JSON of its granted routes) and, when they share one hostname, `BNOX_BASE_URL`.

## State, tmp and shared folders (v0.6.0, D034)

```nix
state.db = { mount = "/state"; };                      # /var/lib/<user>/state/db, 0700, never deleted
tmp = true;                                            # a tmpfs /tmp (containers); PrivateTmp (host-install)
shared.media = { access = "rw"; mount = "/media"; };   # asked for by the thing
```

A state folder and its parent `/var/lib/<user>/state` are made at every boot and switch, owned by the unit's user, mode 0700. A folder that exists with another owner or mode is corrected (v0.6.1: v0.6.0 left the parent to systemd-tmpfiles, which made it as root and then refused to go on).


```nix
bnox.shared.folders.bg-media = { org = "bg"; };        # /var/lib/bnox/shared/bg-media, group bnox-shared-bg-media, 2770
bnox.shared.grants = [ { thing = "bnox_gm"; name = "media"; folder = "bg-media"; } ];
```

A folder belongs to one org from the packet. Each granted user joins the folder's group (containers keep it with `--group-add=keep-groups`); an `ro` ask is mounted read-only; several orgs' folders for one name appear at `<mount>/<org>`. No root and no ACLs. Every unit with shared folders is told `BNOX_SHARED`, `{"<name>": {"<org>": "<path>"}}`, so a single folder at `<mount>` still names its org; two folders of one org under one name are refused (v0.7.1, D059).

## Shares (v0.7.0, D055)

A thing lends read-only sub-folders of one of its state folders to other things. The owner keeps everything in one folder (one mount), so it can hard-link and rename between its store and what it shares.

```nix
# the owner's .bnox/thing.nix
state.data = { mount = "/data"; };
shares.libraries = { state = "data"; path = "libraries/{org}/{reader}"; };   # {reader} required, {org} optional
```

```nix
# the host; removing a grant unshares
bnox.shares.grants = [
  { owner = "bnox_media"; share = "libraries"; reader = "che"; }                 # orgs = "own": both sides' packet orgs
  { owner = "bnox_media"; share = "libraries"; reader = "bnox_wa"; mount = "/media"; }
];
```

- The reader declares nothing. A reader is a thing, an agent or a separate part (its actor name).
- **Each leaf** (`<owner home>/state/<state>/<path>`) is 2750, owned by the owner, in the reader's own group: only that reader enters it. **Every folder above it**, up to the owner's home, is 0710 in group `<owner>-shares`, which the readers join: they can pass through but not list.
- A **container** reader gets each leaf read-only at `<mount>/<org>` (default mount `/shares/<owner>/<share>`); a **host-install** reader gets `ReadOnlyPaths` on each leaf.
- **Told:** the owner gets `BNOX_SHARES` (`{"<share>": {"<org>": ["<reader>", …]}}`) and each reader gets `BNOX_SHARED_IN` (`{"<owner>.<share>": {"<org>": "<path>"}}`).
- The owner's home is made by tmpfiles only (no NixOS `createHome`), so a switch doesn't reset it to 0700.
- After an unshare the leaf and its contents stay; the reader has lost its access, and the owner clears the leaf.
- Refused at evaluation: a share in an undeclared state; a path without `{reader}`, absolute or with `..`; an owner made only of separate parts; a grant naming an unknown owner, share or reader, the owner itself, an org outside both sides' packet orgs, or the same grant twice.
- `bnox-validate` checks each leaf's owner, group and mode, that its reader lists it, and that another reader of the same owner cannot.
