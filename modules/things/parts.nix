# v0.4.0 — separate parts of a thing (bnox D008, bnox-bg D636).
#
# A component marked `separate` in its .bnox file (host-install; since
# v0.5.0 also container, run rootless as the part's user) gets:
#   - its own Unix user <thing>-<part> (or <thing>-<instance>) and home
#     /var/lib/<user>, 0700 unless another part reads it;
#   - its own hardening: what the part declares (capabilities, writable
#     paths under its home, memory and task caps, network localhost|none),
#     which the host may only tighten (`tighten`);
#   - its own NATS identity, an actor: <thing>-<part>, or the instance name
#     for a per-instance part, of the type the manifest declares; its seed
#     arrives in the slot nats_seed_<actor>.
# A part reads another part's files only where it declares `reads`
# ({ part; path; }): the target's home becomes 0710 and the path 2750
# (setgid since v0.5.1, D010), group <target>-read, and the reader joins
# that group. Never writes.
# A per-instance part runs once per host-listed instance.
{ lib, config, bnoxDeclared, ... }:
let
  hardening = import ./hardening.nix { inherit lib; };
  root = config.bnox.nats.root;

  enabledThingsList = lib.mapAttrsToList (n: t: t // { name = n; }) (
    lib.filterAttrs (_: t: t.enable) config.bnox.things
  );


  # every separate part instance
  instancesOf =
    thing: compName: comp:
    let
      insts = if comp.perInstance then comp.instances else [ null ];
    in
    map (
      i:
      let
        user = if i == null then "${thing.name}-${compName}" else "${thing.name}-${i}";
        actor = if i == null then "${thing.name}-${compName}" else i;
      in
      {
        thing = thing.name;
        component = compName;
        instance = i;
        inherit user actor comp;
        serviceName = if i == null then "${thing.name}-${compName}" else "${thing.name}-${compName}-${i}";
        home = "/var/lib/${user}";
        nats = thing.hardening.network.nats;
        # v0.6.0 (D041): a part gets its own slots, not the thing's
        slots = comp.secrets;
        decl = bnoxDeclared.unit {
          thing = thing.name;
          inherit compName comp user;
          part = true;
          instance = i;
          home = "/var/lib/${user}";
          actor = if thing.hardening.network.nats then actor else null;
          container = false;
        };
      }
    ) insts;

  parts = lib.concatMap (
    thing:
    lib.concatLists (
      lib.mapAttrsToList (instancesOf thing) (
        lib.filterAttrs (_: c: c.enable && c.separate) thing.components
      )
    )
  ) enabledThingsList;

  partsOf = thing: compName: builtins.filter (p: p.thing == thing && p.component == compName) parts;

  # the users of a reading component: its own instances, or the thing's user
  readerUsers =
    thing: compName: comp:
    if comp.separate then map (p: p.user) (partsOf thing.name compName) else [ thing.name ];

  # (reader user, target part, path) triples
  readGrants = lib.concatMap (
    thing:
    lib.concatLists (
      lib.mapAttrsToList (
        compName: comp:
        lib.concatMap (
          r:
          lib.concatMap (
            target:
            map (u: {
              reader = u;
              inherit target;
              inherit (r) path;
            }) (readerUsers thing compName comp)
          ) (partsOf thing.name r.part)
        ) comp.reads
      ) (lib.filterAttrs (_: c: c.enable) thing.components)
    )
  ) enabledThingsList;

  readTargets = lib.unique (map (g: g.target.user) readGrants);
  readGroup = user: "${user}-read";

  errors =
    lib.concatMap (
      p:
      # v0.5.0 (D009): container parts run rootless as their own user
      # (modules/things/runtimes/container.nix); a container part's
      # capabilities would mean nothing, so it may not ask for any
      lib.optional (p.comp.runtime == "host-install" && p.comp.execStart == null)
        "bnox: separate part \"${p.thing}.${p.component}\" requires execStart"
      ++ lib.optional (p.comp.runtime == "container" && p.comp.partHardening.capabilities != [ ])
        "bnox: separate container part \"${p.thing}.${p.component}\" asks for capabilities (container parts get none)"
      ++ lib.optional (p.comp.runtime == "host-install" && p.comp.partHardening.imageUid != null)
        "bnox: separate part \"${p.thing}.${p.component}\" names imageUid but is no container"
    ) parts
    ++ lib.concatMap (
      thing:
      lib.concatLists (
        lib.mapAttrsToList (
          compName: comp:
          lib.optional (comp.instances != [ ] && !comp.perInstance)
            "bnox: \"${thing.name}.${compName}\" lists instances but is not per-instance"
          ++ lib.optional (comp.perInstance && !comp.separate)
            "bnox: \"${thing.name}.${compName}\" is per-instance but not separate"
          # v0.9.0 (D068): part-only keys mean nothing without a part's own
          # user and network ("localhost", network's default, cannot be told
          # apart from leaving it out)
          ++ map (k: "bnox: \"${thing.name}.${compName}\" is not separate, so hardening.${k} means nothing; make it a separate part or drop the key (bnox D068)") (
            lib.optionals (!comp.separate) (
              let h = comp.partHardening; in
              lib.optional (h.network != "localhost") "network"
              ++ lib.optional (h.loopback != null) "loopback"
              ++ lib.optional (h.imageUid != null) "imageUid"
              ++ lib.optional (h.capabilities != [ ]) "capabilities"
              ++ lib.optional (h.writable != [ ]) "writable"
            )
          )
          ++ map (
            r: "bnox: \"${thing.name}.${compName}\" reads \"${r.part}\", which is no separate part of ${thing.name}"
          ) (builtins.filter (r: !((thing.components.${r.part} or { separate = false; }).separate)) comp.reads)
          ++ map (r: "bnox: \"${thing.name}.${compName}\" reads path \"${r.path}\": a relative path without \"..\"") (
            builtins.filter (r: lib.hasPrefix "/" r.path || lib.hasInfix ".." r.path || r.path == "") comp.reads
          )
        ) (lib.filterAttrs (_: c: c.enable) thing.components)
      )
    ) enabledThingsList;

  service =
    p:
    let
      h = p.comp.partHardening;
      t = p.comp.tighten;
      net = if t.network == "none" then "none" else h.network;
      caps = lib.concatStringsSep " " h.capabilities;
      slotFiles = map (s: "-/var/lib/bnox/secrets/${p.thing}/${s}") p.slots
        ++ lib.optional p.nats "/var/lib/bnox/secrets/${p.thing}/nats_seed_${p.actor}";
    in
    {
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ] ++ lib.optional p.nats "bnox-nats-keygen.service";
      # v0.6.0 (D038): what every unit is told, and its declared env
      environment = p.decl.env // { HOME = p.home; };
      restartTriggers = p.decl.restartTriggers;
      serviceConfig = {
        ExecStart = p.decl.execStart;
        User = p.user;
        Group = p.user;
        WorkingDirectory = p.home;
        Restart = "on-failure";
        RestartSec = 5;
        EnvironmentFile = slotFiles;
      }
      // (hardening.bundle {
        writablePaths = [ p.home ] ++ map (w: "${p.home}/${w}") h.writable ++ p.decl.writable;
        ipAddressAllow = lib.optional (net == "localhost") "localhost";
      })
      // {
        CapabilityBoundingSet = caps;
        AmbientCapabilities = caps;
        RestrictAddressFamilies = if net == "none" then "AF_UNIX" else "AF_UNIX AF_INET AF_INET6";
      }
      // lib.optionalAttrs (p.decl.readOnly != [ ]) { ReadOnlyPaths = p.decl.readOnly; }
      # v0.9.0 (D068): every resource limit (the CPU quota was dropped here before)
      // hardening.limits h t;
    };

  slotPairs = lib.concatMap (
    p:
    map (s: {
      slot = "${p.thing}/${s}";
      inherit (p) thing serviceName;
    }) (p.slots ++ lib.optional p.nats "nats_seed_${p.actor}")
  ) hostParts;

  # container parts' units and slots: modules/things/runtimes/container.nix
  hostParts = builtins.filter (p: p.comp.runtime == "host-install") parts;
in
{
  config = {
    assertions = map (m: {
      assertion = false;
      message = m;
    }) errors;

    systemd.services = builtins.listToAttrs (map (p: lib.nameValuePair p.serviceName (service p)) hostParts);

    users.users = builtins.listToAttrs (
      map (
        p:
        lib.nameValuePair p.user {
          isSystemUser = true;
          group = p.user;
          home = p.home;
          # v0.7.0-rc.3: a read target's home (0710, its read group) is
          # tmpfiles' alone; NixOS would reset it to 0700 at every switch
          createHome = !(builtins.elem p.user readTargets);
          extraGroups = map (g: readGroup g.target.user) (builtins.filter (g: g.reader == p.user) readGrants)
            ++ p.decl.groups;
        }
      ) parts
    )
    # a non-separate reader is the thing's own user
    // builtins.listToAttrs (
      map (
        u:
        lib.nameValuePair u {
          extraGroups = map (g: readGroup g.target.user) (builtins.filter (g: g.reader == u) readGrants);
        }
      ) (lib.unique (builtins.filter (u: !(lib.any (p: p.user == u) parts)) (map (g: g.reader) readGrants)))
    );

    users.groups =
      builtins.listToAttrs (map (p: lib.nameValuePair p.user { }) parts)
      // builtins.listToAttrs (map (u: lib.nameValuePair (readGroup u) { }) readTargets);

    systemd.tmpfiles.settings.bnox-state = lib.mkMerge (map (p: p.decl.stateDirs) hostParts);

    systemd.tmpfiles.rules =
      map (p: "d ${p.home} ${if builtins.elem p.user readTargets then "0710" else "0700"} ${p.user} ${
        if builtins.elem p.user readTargets then readGroup p.user else p.user
      } -") parts
      # v0.5.1 (D010 point 3): setgid, so what the target writes there lands
      # in the reading group (the writer's umask leaves group read)
      ++ map (g: "d ${g.target.home}/${g.path} 2750 ${g.target.user} ${readGroup g.target.user} -") readGrants;

    bnox.secrets.fileSlots = lib.mapAttrs (_: pairs: {
      owner = (builtins.head pairs).thing;
      group = (builtins.head pairs).thing;
      restartUnits = lib.unique (map (x: x.serviceName) pairs);
    }) (lib.groupBy (x: x.slot) slotPairs);

    # each NATS part instance is an actor in the broker's register
    bnox.nats.partActors = builtins.listToAttrs (
      map (
        p:
        lib.nameValuePair p.actor {
          type = if p.comp.perInstance then p.comp.actorType else p.comp.actorType;
          readers = null;
          owner = p.thing;
          inherit (p) thing;
          consumersUsed = p.comp.partConsumers;
          bucketsUsed = p.comp.partBuckets;
          own = {
            publish = p.comp.own.publish or [ ];
            subscribe = p.comp.own.subscribe or [ ];
          };
          consume = [ ];
        }
      ) (builtins.filter (p: p.nats) parts)
    );
  };
}
