# v0.5.0 — outbound traffic per actor, and the host-wide lockdown
# (bnox D009, bnox-bg D639).
#
# An actor (a thing, or a separate part) declares in its .bnox the
# destinations it needs: `outbound = [ "api.xero.com" "smtp.gmail.com:465" ];`
# — a domain covers its subdomains, port 443 unless one is named, "any" for
# any domain on 443. The host grants a ceiling per actor:
# `bnox.outbound.grants.<actor> = [ … ];`. The actor gets the overlap.
#
# Enforced on the actor's own user, never on root:
#   - each actor with a grant gets its own domain-filtering proxy (tinyproxy)
#     running as its own user bnox-out-<actor>, on a loopback port only the
#     actor's user may reach; the actor's units get HTTPS_PROXY for it;
#   - nftables (table inet bnox_egress): an actor's user sends nothing off
#     the host itself (loopback only); its proxy's user may reach the granted
#     ports and DNS;
#   - the lockdown (on by default): every other user sends nothing off the
#     host but what bnox.egress.allow lists (root always; DNS, DHCP and NTP).
#
# An actor's traffic is its user's only when it runs as that user:
# host-install components, separate parts, and rootless containers (whose
# slirp4netns runs as the thing's user). A rootful container's traffic is
# root's: its thing's grant has no effect until it is rootless (warned).
{ lib, config, pkgs, ... }:
let
  cfg = config.bnox.egress;
  grants = config.bnox.outbound.grants;
  backend = config.virtualisation.oci-containers.backend;

  enabledThingsList = lib.mapAttrsToList (n: t: t // { name = n; }) (
    lib.filterAttrs (_: t: t.enable) config.bnox.things
  );

  isContainer = c: c.enable && c.runtime == "container" && c.shape != "static-site";

  # ── destinations ────────────────────────────────────────────────────────
  parseDest =
    d:
    let
      m = builtins.match "([^:]+)(:([0-9]+))?" d;
    in
    if d == "any" then
      { any = true; host = "*"; port = 443; }
    else
      {
        any = false;
        host = lib.toLower (builtins.elemAt m 0);
        port = if builtins.elemAt m 2 == null then 443 else lib.toInt (builtins.elemAt m 2);
      };

  covers =
    ceiling: want:
    ceiling.port == want.port
    && (ceiling.any || want.host == ceiling.host || lib.hasSuffix ".${ceiling.host}" want.host);

  # the overlap of what the actor wants and what the host grants
  overlap =
    wanted: ceiling:
    let
      w = map parseDest wanted;
      c = map parseDest ceiling;
      wantsAny = lib.any (x: x.any) w;
      fromWanted = builtins.filter (x: !x.any && lib.any (y: covers y x) c) w;
      # a thing that says "any" gets the host's list, narrower or "any" too
      fromAny = lib.optionals wantsAny c;
    in
    lib.unique (fromWanted ++ fromAny);

  dropped =
    wanted: ceiling:
    let
      c = map parseDest ceiling;
    in
    builtins.filter (d: let x = parseDest d; in !x.any && !(lib.any (y: covers y x) c)) wanted;

  # ── actors ──────────────────────────────────────────────────────────────
  # the thing itself: its non-separate components that run as its user
  thingActors = lib.concatMap (
    thing:
    let
      comps = lib.filterAttrs (_: c: c.enable && !c.separate) thing.components;
      hostInstall = lib.attrNames (lib.filterAttrs (_: c: c.runtime == "host-install") comps);
      containers = lib.attrNames (lib.filterAttrs (_: isContainer) comps);
      rootless = thing.rootless && backend == "podman";
    in
    lib.optional (thing.outbound != [ ] || grants ? ${thing.name}) {
      actor = thing.name;
      user = thing.name;
      wanted = thing.outbound;
      asked = thing.outboundPort;
      units = map (c: "${thing.name}-${c}") hostInstall;
      containers = lib.optionals rootless (map (c: "${thing.name}-${c}") containers);
      rootfulContainers = lib.optionals (!rootless) containers;
      loopback = null;
      nats = thing.hardening.network.nats;
      network = "localhost";
    }
  ) enabledThingsList;

  # separate parts (host-install or container): one actor per instance
  partActors = lib.concatMap (
    thing:
    lib.concatLists (
      lib.mapAttrsToList (
        compName: comp:
        map (
          i:
          let
            user = if i == null then "${thing.name}-${compName}" else "${thing.name}-${i}";
          in
          {
            actor = if i == null then "${thing.name}-${compName}" else i;
            inherit user;
            wanted = comp.outbound;
            # v0.13.0 (D160): a part per instance asks for no port itself
            asked = if i == null then comp.outboundPort else null;
            units = lib.optional (comp.runtime == "host-install") (if i == null then "${thing.name}-${compName}" else "${thing.name}-${compName}-${i}");
            containers = lib.optional (comp.runtime == "container") (if i == null then "${thing.name}-${compName}" else "${thing.name}-${compName}-${i}");
            rootfulContainers = [ ];
            # v0.5.1 (D010 point 1): the loopback ports it reaches (null = all)
            loopback = comp.partHardening.loopback;
            nats = thing.hardening.network.nats;
            network = comp.partHardening.network; # as declared (a host tightening to none is no error)
          }
        ) (if comp.perInstance then comp.instances else [ null ])
      ) (lib.filterAttrs (_: c: c.enable && c.separate) thing.components)
    )
  ) enabledThingsList;

  allActors = map (
    a:
    a
    // {
      granted = overlap a.wanted (grants.${a.actor} or [ ]);
      dropped = dropped a.wanted (grants.${a.actor} or [ ]);
    }
  ) (thingActors ++ partActors);

  proxied = builtins.filter (a: a.granted != [ ]) allActors;

  # every user that runs an actor's code: confined to loopback
  confinedUsers = lib.unique (
    map (a: a.user) (builtins.filter (a: a.units != [ ] || a.containers != [ ]) allActors)
    ++ lib.concatMap (
      thing:
      let
        comps = lib.filterAttrs (_: c: c.enable && !c.separate) thing.components;
        runsAsUser =
          lib.any (c: c.runtime == "host-install") (lib.attrValues comps)
          || (thing.rootless && backend == "podman" && lib.any isContainer (lib.attrValues comps));
      in
      lib.optional runsAsUser thing.name
    ) enabledThingsList
    ++ map (a: a.user) partActors
  );

  # ── proxies ─────────────────────────────────────────────────────────────
  sortedProxied = lib.sort (a: b: a.actor < b.actor) proxied;
  # v0.13.0 (D160): an actor's proxy port is the host's override, else the
  # one its own file asks for, else bnox's register; never picked by bnox,
  # so adding or removing a thing moves no other port. 0 = none (refused)
  register = import ./outbound-register.nix;
  hostPorts = config.bnox.outbound.ports;
  portOf =
    a:
    if hostPorts ? ${a.actor} then hostPorts.${a.actor}
    else if a.asked != null then a.asked
    else register.${a.actor} or 0;
  portSource =
    a:
    if hostPorts ? ${a.actor} then "bnox.outbound.ports.${a.actor}"
    else if a.asked != null then "its own file"
    else "bnox's register";
  unported = builtins.filter (a: portOf a == 0) proxied;
  portClashes = lib.filterAttrs (_: as: builtins.length as > 1) (
    lib.groupBy (a: toString (portOf a)) (builtins.filter (a: portOf a != 0) proxied)
  );
  # a component's plain ingressPort on a proxy's number
  ingressNumbers = lib.concatMap (
    thing:
    lib.concatLists (
      lib.mapAttrsToList (
        cn: c: lib.optional (c.enable && builtins.isInt c.ingressPort) { who = "${thing.name}.${cn}"; port = c.ingressPort; }
      ) thing.components
    )
  ) enabledThingsList;
  proxyUser = a: "bnox-out-${a.actor}";

  escapeRe = s: lib.replaceStrings [ "." "-" ] [ "\\." "\\-" ] s;

  proxyConf =
    a:
    let
      anyDest = lib.any (d: d.any) a.granted;
      filter = pkgs.writeText "bnox-out-${a.actor}.filter" (
        lib.concatMapStrings (d: "(^|\\.)${escapeRe d.host}$\n") (lib.unique (builtins.filter (d: !d.any) a.granted))
      );
      ports = lib.unique (map (d: d.port) a.granted);
    in
    pkgs.writeText "bnox-out-${a.actor}.conf" (
      ''
        Port ${toString (portOf a)}
        Listen 127.0.0.1
        Timeout 600
        MaxClients 64
        Syslog On
        LogLevel Notice
        DisableViaHeader Yes
      ''
      + lib.optionalString (!anyDest) ''
        Filter "${filter}"
        FilterType ere
        FilterDefaultDeny Yes
      ''
      + lib.concatMapStrings (p: "ConnectPort ${toString p}\n") ports
    );

  proxyUrl = a: "http://127.0.0.1:${toString (portOf a)}";
  containerProxyUrl = a: "http://10.0.2.2:${toString (portOf a)}";

  proxyEnv = url: {
    HTTPS_PROXY = url;
    https_proxy = url;
    HTTP_PROXY = url;
    http_proxy = url;
    NO_PROXY = "localhost,127.0.0.1,10.0.2.2";
    no_proxy = "localhost,127.0.0.1,10.0.2.2";
  };

  # v0.5.1 (D010 point 1): parts with a loopback list reach only those
  # ports (and their own proxy) on loopback
  natsPort = 4222;
  loopbackLimited = map (
    a:
    {
      inherit (a) actor user;
      ports = lib.unique (
        map (p: if p == "nats" then natsPort else p) a.loopback
        ++ lib.optional (a.granted != [ ]) (portOf a)
      );
    }
  ) (builtins.filter (a: a.loopback != null) allActors);

  loopbackLines = lib.optionalString (loopbackLimited != [ ]) (
    "    oifname \"lo\" ct state established,related accept\n"
    + lib.concatMapStrings (
      l:
      lib.optionalString (l.ports != [ ])
        "    oifname \"lo\" meta skuid \"${l.user}\" tcp dport { ${lib.concatMapStringsSep ", " toString (lib.sort (x: y: x < y) l.ports)} } accept\n"
      + "    oifname \"lo\" meta skuid \"${l.user}\" drop\n"
    ) loopbackLimited
  );

  # ── nftables ────────────────────────────────────────────────────────────
  q = s: "\"${s}\"";
  allowLine =
    e:
    let
      who = if e.user != null then "meta skuid ${q e.user}" else "meta skgid ${q e.group}";
      ports = lib.concatMapStringsSep ", " toString e.ports;
    in
    if e.ports == [ ] then "${who} accept"
    else "${who} meta l4proto { tcp, udp } th dport { ${ports} } accept";

  rules = pkgs.writeText "bnox-egress.nft" rulesText;
  rulesText = ''
    table inet bnox_egress {
      chain output {
        type filter hook output priority filter; policy accept;
        # an actor's proxy serves only that actor's user
    ${lib.concatMapStrings (a: "    oifname \"lo\" tcp dport ${toString (portOf a)} meta skuid != ${q a.user} drop\n") sortedProxied}
    ${lib.concatMapStrings (l: "    ${l}\n") cfg.extraRules}
        # parts with a loopback list: only those ports on loopback
    ${loopbackLines}
        oifname "lo" accept
        ct state established,related accept
        meta skuid 0 accept
        meta l4proto { icmp, icmpv6 } accept
        # each proxy: its granted ports, and DNS to resolve them
    ${lib.concatMapStrings (a: "    meta skuid ${q (proxyUser a)} tcp dport { ${lib.concatMapStringsSep ", " toString (lib.unique (map (d: d.port) a.granted))} } accept\n    meta skuid ${q (proxyUser a)} meta l4proto { tcp, udp } th dport 53 accept\n") sortedProxied}
        # actors: nothing off the host but through their proxy
    ${lib.concatMapStrings (u: "    meta skuid ${q u} drop\n") confinedUsers}
        # what the host lets out (host config)
    ${lib.concatMapStrings (e: "    ${allowLine e}\n") cfg.allow}
    ${lib.optionalString cfg.lockdown ''
        meta l4proto { tcp, udp } th dport 53 accept
        udp dport { 67, 123 } accept
        drop
    ''}
      }
    }
  '';

  needed = cfg.enable && (cfg.lockdown || allActors != [ ]);
in
{
  # v0.13.0 (D160): ports are no longer numbered from a base in name order
  imports = [
    (lib.mkRemovedOptionModule [ "bnox" "egress" "proxyPortBase" ]
      "bnox v0.13.0 (D160): a proxy's port comes from bnox.outbound.ports.<actor>, the thing's own file (outboundPort) or bnox's register (modules/things/outbound-register.nix).")
  ];

  options.bnox.outbound.ports = lib.mkOption {
    type = lib.types.attrsOf lib.types.port;
    default = { };
    description = "ports.<actor> = the port of that actor's outbound proxy on this host, over the one its own file asks for and bnox's register (D160).";
  };

  options.bnox.outbound.grants = lib.mkOption {
    type = lib.types.attrsOf (lib.types.listOf lib.types.str);
    default = { };
    description = "grants.<actor> = destinations: the host's ceiling for that actor's outbound (D009).";
  };

  options.bnox.egress = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Load bnox's egress table (per-actor rules and the lockdown).";
    };
    lockdown = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Everyone but root and what `allow` lists sends nothing off the host (DNS, DHCP and NTP excepted).";
    };
    allow = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          user = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; };
          group = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; };
          ports = lib.mkOption { type = lib.types.listOf lib.types.int; default = [ ]; description = "[] = every port."; };
        };
      });
      default = [ ];
      description = "The host's own outbound: users or groups and their ports. bnox adds Caddy (80, 443: ACME) and the Nix builders (443); a host removes them only with mkForce (D036).";
    };
    extraRules = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "nft lines placed before the loopback accept (e.g. a host proxy only root may use).";
    };
    computed = lib.mkOption {
      type = lib.types.anything;
      internal = true;
      readOnly = true;
      default = {
        rulesText = rulesText;
        actors = map (a: { inherit (a) actor user units containers; granted = map (d: if d.any then "any" else "${d.host}:${toString d.port}") a.granted; inherit (a) dropped; }) allActors;
        ports = builtins.listToAttrs (map (a: lib.nameValuePair a.actor (portOf a)) sortedProxied);
        portSources = builtins.listToAttrs (map (a: lib.nameValuePair a.actor (portSource a)) sortedProxied);
        inherit confinedUsers loopbackLimited;
      };
      description = "What bnox computed (for tests and validate).";
    };
  };

  config = lib.mkMerge [
    # v0.6.0 (D036): the host's own needs under the lockdown, merged with
    # what the host lists
    {
      bnox.egress.allow = [
        { user = "caddy"; ports = [ 80 443 ]; }
        # D052: fixed-output fetches use git (9418), http (80), …: any port
        { group = "nixbld"; ports = [ ]; }
      ];
    }
    {
      assertions =
        map (e: {
          assertion = (e.user == null) != (e.group == null);
          message = "bnox.egress.allow: each entry names exactly one of user or group";
        }) cfg.allow
        ++ map (a: {
          assertion = lib.stringLength (proxyUser a) <= 32;
          message = "bnox: the proxy user ${proxyUser a} is longer than 32 characters";
        }) proxied
        ++ map (n: {
          assertion = lib.any (a: a.actor == n) allActors;
          message = "bnox.outbound.grants.${n}: no thing or separate part is that actor";
        }) (builtins.attrNames grants)
        # v0.13.0 (D160): every proxy has a port, and no two share one
        ++ map (a: {
          assertion = false;
          message = "bnox: ${a.actor} has an outbound grant but no proxy port: ask for one in its own file (outboundPort), claim one in bnox's register, or set bnox.outbound.ports.${a.actor} (bnox D160)";
        }) unported
        ++ lib.mapAttrsToList (port: as: {
          assertion = false;
          message = "bnox: proxy port ${port} is wanted by ${lib.concatMapStringsSep ", " (a: "${a.actor} (${portSource a})") as}: set bnox.outbound.ports.<actor> to another port for all but one (bnox D160)";
        }) portClashes
        ++ lib.concatMap (a: map (i: {
          assertion = false;
          message = "bnox: proxy port ${toString i.port} of ${a.actor} is also ${i.who}'s ingressPort (bnox D160)";
        }) (builtins.filter (i: i.port == portOf a) ingressNumbers)) (builtins.filter (a: portOf a != 0) proxied)
        ++ map (a: {
          assertion = !(a.loopback != null && a.network == "none");
          message = "bnox: ${a.actor} lists loopback ports but has network \"none\"";
        }) allActors;

      warnings =
        lib.concatMap (
          a:
          lib.optional (a.dropped != [ ])
            "bnox: ${a.actor} asks for outbound the host does not grant: ${lib.concatStringsSep " " a.dropped}"
          ++ lib.optional (a.loopback != null && a.nats && a.network != "none" && !(builtins.elem "nats" a.loopback))
            "bnox: ${a.actor} has a NATS identity but its loopback list does not name \"nats\""
          # v0.13.0 (D160): the register coordinates; a mismatch only warns
          ++ lib.optional (a.granted != [ ] && a.asked != null && !(register ? ${a.actor}))
            "bnox: ${a.actor} asks for proxy port ${toString a.asked}, which bnox's register does not list for it: claim it by pull request to bnox (D160)"
          ++ lib.optional (a.granted != [ ] && a.asked != null && register ? ${a.actor} && register.${a.actor} != a.asked)
            "bnox: ${a.actor} asks for proxy port ${toString a.asked}, but bnox's register gives it ${toString register.${a.actor}} (D160)"
          ++ lib.optional (a.granted != [ ] && a.rootfulContainers != [ ])
            "bnox: ${a.actor}'s rootful containers (${lib.concatStringsSep " " a.rootfulContainers}) reach the network as root: its grant does not bind them until the thing is rootless"
        ) allActors
        ++ map (n: "bnox.outbound.ports.${n}: ${n} has no outbound proxy on this host (D160)") (
          builtins.filter (n: !(lib.any (a: a.actor == n) proxied)) (builtins.attrNames hostPorts)
        );
    }

    (lib.mkIf (cfg.enable && proxied != [ ]) {
      users.users = builtins.listToAttrs (
        map (a: lib.nameValuePair (proxyUser a) { isSystemUser = true; group = proxyUser a; }) proxied
      );
      users.groups = builtins.listToAttrs (map (a: lib.nameValuePair (proxyUser a) { }) proxied);

      systemd.services =
        builtins.listToAttrs (
          map (
            a:
            lib.nameValuePair (proxyUser a) {
              description = "bnox: ${a.actor}'s outbound proxy";
              wantedBy = [ "multi-user.target" ];
              after = [ "network.target" ];
              before = map (u: "${u}.service") a.units ++ map (c: "${backend}-${c}.service") a.containers;
              serviceConfig = {
                ExecStart = "${pkgs.tinyproxy}/bin/tinyproxy -d -c ${proxyConf a}";
                User = proxyUser a;
                Group = proxyUser a;
                Restart = "on-failure";
                NoNewPrivileges = true;
                ProtectSystem = "strict";
                ProtectHome = true;
                PrivateTmp = true;
                PrivateDevices = true;
                CapabilityBoundingSet = "";
                RestrictAddressFamilies = "AF_INET AF_INET6 AF_UNIX";
                SystemCallFilter = "@system-service";
              };
            }
          ) proxied
        )
        # the actor's own units learn their proxy
        // builtins.listToAttrs (
          lib.concatMap (a: map (u: lib.nameValuePair u { environment = proxyEnv (proxyUrl a); }) a.units) proxied
        );

      virtualisation.oci-containers.containers = builtins.listToAttrs (
        lib.concatMap (a: map (c: lib.nameValuePair c { environment = proxyEnv (containerProxyUrl a); }) a.containers) proxied
      );
    })

    (lib.mkIf needed {
      systemd.services.bnox-egress = {
        description = "bnox: outbound rules per actor and the host-wide lockdown (nftables)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        # before any actor runs
        before = lib.concatMap (a: map (u: "${u}.service") a.units ++ map (c: "${backend}-${c}.service") a.containers) allActors;
        restartTriggers = [ rules ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStartPre = "-${pkgs.nftables}/bin/nft delete table inet bnox_egress";
          ExecStart = "${pkgs.nftables}/bin/nft -f ${rules}";
          ExecStop = "${pkgs.nftables}/bin/nft delete table inet bnox_egress";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          RestrictAddressFamilies = "AF_NETLINK AF_UNIX";
          CapabilityBoundingSet = "CAP_NET_ADMIN";
        };
      };
    })
  ];
}
