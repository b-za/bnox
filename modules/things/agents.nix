# v0.6.0 — agents first-class and a release's artifacts (bnox D033, D038,
# D018, D020; bnox-bg D653, D657).
#
# In a thing's .bnox:
#   actorType = "agent";                       (loader; the broker registers it so)
#   uses.<slot> = { };                         slots the host fills with other things' artifacts
#   hostFiles = [ "briefs" ];                  folders under its home the host may fill
#   gateway.mode = "mcp";                      it acts for people in that mode (D018)
#   artifacts.<name> = { path | package; };    (things/default.nix)
# and on a component:
#   hostInstall = { loginShell; nixLd; unixSockets; };   host-install only
#   hardening.cpuQuotaPercent, memoryMaxMiB, tasksMax   (also on non-separate host-install components)
#   package = "<name>";                        packages.<system>.<name>, built at the pinned commit
#   site = "<artifact>";                       a static site's files (D020)
# The host:
#   bnox.things.<t>.stopped = true;            kept, keyed, not started
#   bnox.things.<t>.uses.<slot>.<name> = { thing; artifact; };
#   bnox.things.<t>.hostFiles."briefs/x.md" = ./x.md;
#   bnox.things.<t>.gateway.enable = true;     places the people's keys the packet consents to
#   bnox.things.<t>.heldKeys = [ "bh_proxy" ]; named mode keys for an agent (consent in the packet)
{ lib, config, pkgs, ... }:
let
  things = lib.filterAttrs (_: t: t.enable) config.bnox.things;
  idc = config.bnox.identity.computed;
  homeOf = n: "/var/lib/${n}";
  packageRoot = n: "/var/lib/bnox/packages/${n}";

  # where an artifact is on the host
  artifactPath =
    provider: name:
    let
      t = config.bnox.things.${provider};
      a = t.artifacts.${name};
    in
    if a.path != null then "${t.source}/${a.path}" else "${packageRoot provider}/${name}.current";

  # the people's keys a thing holds (D018): consent (heldBy in the packet)
  # and placement (the gateway's mode, or named keys) both needed
  modesHeldBy = n: lib.filterAttrs (_: m: builtins.elem n m.mode.heldBy) idc.modeActors;
  placedKeys =
    n: t:
    lib.optionals (t.gateway.mode != null && t.gateway.enable) (
      builtins.attrNames (lib.filterAttrs (_: m: m.mode.name == t.gateway.mode) (modesHeldBy n))
    )
    ++ t.heldKeys;

  # a thing's own (non-separate) units, by runtime
  unitsOf =
    n: t:
    lib.mapAttrsToList (
      cn: c:
      {
        inherit cn c;
        container = c.runtime == "container";
        service = if c.runtime == "container" then "podman-${n}-${cn}" else "${n}-${cn}";
      }
    ) (lib.filterAttrs (_: c: c.enable && !c.separate && c.shape != "static-site") t.components);

  errors = lib.concatLists (
    lib.mapAttrsToList (
      n: t:
      # uses: slots declared, providers enabled and shipping the artifact
      lib.concatLists (
        lib.mapAttrsToList (
          slot: fills:
          lib.optional (!(builtins.elem slot t.usesSlots)) "bnox: the host fills slot \"${slot}\" of ${n}, which ${n} does not declare in uses"
          ++ lib.concatLists (
            lib.mapAttrsToList (
              name: f:
              let
                p = config.bnox.things.${f.thing} or null;
              in
              if p == null || !p.enable then
                [ "bnox: ${n}'s uses.${slot}.${name} names ${f.thing}, which is no enabled thing" ]
              else if !(p.artifacts ? ${f.artifact}) then
                [ "bnox: ${n}'s uses.${slot}.${name}: ${f.thing} ships no artifact \"${f.artifact}\"" ]
              else if p.pin == null && !p.fixture then
                [ "bnox: ${n}'s uses.${slot}.${name}: ${f.thing} is not pinned" ]
              else
                [ ]
            ) fills
          )
        ) t.uses
      )
      # hostFiles: only under the folders the thing declares
      ++ map (f: "bnox: the host gives ${n} the file \"${f}\", outside the folders it declares (${toString t.hostFileDirs})") (
        builtins.filter (
          f: lib.hasInfix ".." f || lib.hasPrefix "/" f || !(lib.any (d: lib.hasPrefix "${d}/" f) t.hostFileDirs)
        ) (builtins.attrNames t.hostFiles)
      )
      # keys: a placement needs consent (D018)
      ++ map (k: "bnox: ${n} is to hold ${k}, which the identity packet does not let it hold (heldBy, bnox D018)") (
        builtins.filter (k: !((modesHeldBy n) ? ${k})) t.heldKeys
      )
      ++ lib.optional (t.gateway.enable && t.gateway.mode == null) "bnox: ${n}: gateway.enable, but its .bnox declares no gateway.mode"
      # components: switches on host-install only; a package to build
      ++ lib.concatLists (
        lib.mapAttrsToList (
          cn: c:
          let
            sw = c.hostInstall;
          in
          lib.optional (c.runtime != "host-install" && (sw.loginShell || sw.nixLd || sw.unixSockets))
            "bnox: ${n}.${cn} asks for hostInstall switches but is not host-install (bnox D033)"
          ++ lib.optional (c.package != null && c.runtime != "host-install") "bnox: ${n}.${cn} names a package but is not host-install"
          ++ lib.optional (c.package != null && !(t.artifacts ? ${c.package} && t.artifacts.${c.package}.package != null))
            "bnox: ${n}.${cn} runs package \"${c.package}\", which is no package artifact of ${n}"
          ++ lib.optional (c.shape == "static-site" && (c.site == null || !(t.artifacts ? ${c.site}) || t.artifacts.${c.site}.path == null))
            "bnox: static site ${n}.${cn} names no path artifact as its site (bnox D020)"
        ) (lib.filterAttrs (_: c: c.enable) t.components)
      )
    ) things
  );

  warnings = lib.concatLists (
    lib.mapAttrsToList (
      n: t:
      lib.optional (t.gateway.enable && t.gateway.mode != null && placedKeys n t == [ ])
        "bnox: gateway ${n} (mode ${t.gateway.mode}) holds no keys: no person's ${t.gateway.mode} mode is heldBy ${n}"
    ) things
  );

  # per thing: links (uses, hostFiles), the people's keys, the switches
  perThing =
    n: t:
    let
      home = homeOf n;
      keys = placedKeys n t;
      # v0.8.2 (D065): a gateway is told the mode in effect (host or manifest, D064)
      gatewayEnv = lib.optionalAttrs (t.gateway.enable && t.gateway.mode != null) { BNOX_GATEWAY_MODE = t.gateway.mode; };
      cred = k: "person-${k}";
      units = unitsOf n t;
    in
    {
      tmpfiles =
        lib.concatLists (
          lib.mapAttrsToList (
            slot: fills:
            [ "d ${home}/${slot} 0755 ${n} ${n} -" ]
            ++ lib.mapAttrsToList (name: f: "L+ ${home}/${slot}/${name} - - - - ${artifactPath f.thing f.artifact}") fills
          ) t.uses
        )
        ++ map (d: "d ${home}/${d} 0755 ${n} ${n} -") (lib.unique (map (f: builtins.dirOf f) (builtins.attrNames t.hostFiles)))
        ++ lib.mapAttrsToList (f: src: "L+ ${home}/${f} - - - - ${builtins.path { path = src; name = "bnox-hostfile-${baseNameOf f}"; }}") t.hostFiles;
      services = builtins.listToAttrs (
        map (
          u:
          let
            sw = u.c.hostInstall;
            h = u.c.partHardening;
            tg = u.c.tighten;
            minOpt = a: b: if a == null then b else if b == null then a else lib.min a b;
            cpu = minOpt h.cpuQuotaPercent tg.cpuQuotaPercent;
            mem = minOpt h.memoryMaxMiB tg.memoryMaxMiB;
            tasks = minOpt h.tasksMax tg.tasksMax;
          in
          lib.nameValuePair u.service (
            {
              environment =
                lib.optionalAttrs (keys != [ ]) {
                  BNOX_PEOPLE = builtins.toJSON keys;
                  BNOX_PEOPLE_KEYS = if u.container then "/run/bnox/credentials" else "/run/credentials/${u.service}.service";
                  BNOX_PEOPLE_GRANTS = peopleGrants keys;
                }
                // gatewayEnv
                // lib.optionalAttrs sw.nixLd {
                  NIX_LD = "/run/current-system/sw/share/nix-ld/lib/ld.so";
                  NIX_LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
                };
              serviceConfig =
                lib.optionalAttrs (keys != [ ]) { LoadCredential = map (k: "${cred k}:/var/lib/bnox/nats/${k}.seed") keys; }
                // lib.optionalAttrs sw.unixSockets { RestrictAddressFamilies = lib.mkForce "AF_UNIX AF_INET AF_INET6"; }
                // lib.optionalAttrs (!u.container && cpu != null) { CPUQuota = "${toString cpu}%"; }
                // lib.optionalAttrs (!u.container && mem != null) { MemoryMax = "${toString mem}M"; }
                // lib.optionalAttrs (!u.container && tasks != null) { TasksMax = toString tasks; };
            }
            # kept but stopped (D033): units.nix keeps every unit of it unwanted
          )
        ) units
      );
      containers = builtins.listToAttrs (
        map (
          u:
          lib.nameValuePair "${n}-${u.cn}" (
            lib.optionalAttrs (keys != [ ]) {
              volumes = [ "/run/credentials/${u.service}.service:/run/bnox/credentials:ro" ];
              # the container's own environment (bnox-mcp 2UVA: the unit's
              # environment does not reach inside)
              environment = {
                BNOX_PEOPLE = builtins.toJSON keys;
                BNOX_PEOPLE_KEYS = "/run/bnox/credentials";
                BNOX_PEOPLE_GRANTS = peopleGrants keys;
              } // gatewayEnv;
            }
            // lib.optionalAttrs (keys == [ ] && gatewayEnv != { }) { environment = gatewayEnv; }
            // lib.optionalAttrs t.stopped { autoStart = false; }
          )
        ) (builtins.filter (u: u.container) units)
      );
      loginShell = lib.any (u: u.c.hostInstall.loginShell) units;
      nixLd = lib.any (u: u.c.hostInstall.nixLd) units;
    };
  all = lib.mapAttrs perThing things;
  # D051: each held mode's orgs and grants, as the broker fills them
  peopleGrants = keys: builtins.toJSON (
    builtins.listToAttrs (
      map (k: lib.nameValuePair k { orgs = config.bnox.nats.computed.orgsOf k; grants = config.bnox.nats.computed.grantsTable k; }) keys
    )
  );
in
{
  config = {
    assertions = map (m: { assertion = false; message = m; }) errors;
    inherit warnings;
    systemd.tmpfiles.rules = lib.concatMap (p: p.tmpfiles) (builtins.attrValues all);
    systemd.services = lib.mkMerge (map (p: p.services) (builtins.attrValues all));
    virtualisation.oci-containers.containers = lib.mkMerge (map (p: p.containers) (builtins.attrValues all));
    users.users = lib.mkMerge (
      lib.mapAttrsToList (n: p: lib.optionalAttrs p.loginShell { ${n}.shell = pkgs.bashInteractive; }) all
    );
    programs.nix-ld.enable = lib.mkIf (lib.any (p: p.nixLd) (builtins.attrValues all)) true;
    bnox.computed.packageRoot = packageRoot;
    bnox.computed.heldKeys = lib.mapAttrs placedKeys things;
    bnox.computed.peopleGrants = lib.mapAttrs (n: t: peopleGrants (placedKeys n t)) things;
  };

  options.bnox.computed.peopleGrants = lib.mkOption {
    type = lib.types.anything;
    internal = true;
    description = "Each thing's BNOX_PEOPLE_GRANTS (D051), for bnox-validate's checks (D054).";
  };

  options.bnox.computed.heldKeys = lib.mkOption {
    type = lib.types.anything;
    internal = true;
    description = "Each thing's held people's keys (D018), for bnox-validate (D051).";
  };

  options.bnox.computed.packageRoot = lib.mkOption {
    type = lib.types.anything;
    internal = true;
    description = "The gc roots of pinned packages (D038).";
  };
}
