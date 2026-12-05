# Traffic: rootless containers, outbound, inbound (v0.5.0)

bnox D009 (bnox-bg D639). What a thing declares in its `.bnox`, what the host grants, and what bnox does with the two. Evaluation tests: `tests/traffic.nix`.

## Rootless containers

A thing's containers run rootless, as the thing's own user, unless the host says otherwise:

```nix
bnox.things.<name>.rootless = false;   # default true; the host's setting, not the manifest's
```

- The user lingers and gets subordinate ids; podman's runtime dir is `/run/bnox/rootless/<user>`; the cgroup manager is cgroupfs, so conmon, slirp4netns and the container stay in the unit's own cgroup.
- Slots reach podman as systemd credentials (`/run/credentials/<unit>/<slot>`); the slot files stay root-only.
- The build keeps a gc-rooted link to the built image, `/var/lib/bnox/images/<thing>/<comp>.current`; the container unit loads it into its user's storage at start.
- A rootless unit has no private mount namespace (ProtectSystem and the like): podman's pause process outlives the unit and later calls join its mounts (bnox-bg G167). Its bounds are the unprivileged user, its user namespace and the unit's IP rules.
- A host-config folder a rootful container wrote as root must be handed to the thing's user when the thing turns rootless.

## Separate container parts

A component marked `separate` may be a container. Each instance gets its own user (`<thing>-<part>`, or `<thing>-<instance>` per instance), runs rootless, is its own actor (seed slot `nats_seed_<actor>`), has its home mounted at the same path, and is told `BNOX_THING`, `BNOX_PART`, `BNOX_INSTANCE`, `BNOX_HOME` and its NATS actor variables. Its `hardening` (network `localhost`|`none`, `memoryMaxMiB`, `tasksMax`) applies; the host may only tighten. Capabilities are refused for container parts. Host-install parts: [broker.md](./broker.md).

## Outbound

The thing (`thing.nix`) or a separate part (its own file) declares what it reaches:

```nix
outbound = [ "api.xero.com" "smtp.gmail.com:465" ];   # a domain covers its subdomains; 443 unless a port is named; "any"
```

The host grants a ceiling per actor; the actor gets the overlap (an ask the host does not grant is warned):

```nix
bnox.outbound.grants.<actor> = [ "xero.com" ];
```

- Each actor with a grant gets a tinyproxy as `bnox-out-<actor>` on `127.0.0.1:<port>` (from `bnox.egress.proxyPortBase`, 18100, in actor-name order), and its units get `HTTPS_PROXY` (`http://10.0.2.2:<port>` inside a rootless container).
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
