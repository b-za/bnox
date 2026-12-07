# v0.6.0 — what a thing declares about itself, and what every unit is told
# (bnox D034, D038; D021, D024, D025, D031).
#
# In a thing's .bnox (thing.nix or a component file):
#   env    = { NAME = "default"; };         plain values; the host overrides declared keys only
#   state  = { db = { mount = "/state"; }; } /var/lib/<user>/state/<name>, the user's, kept
#   tmp    = true;  or { sizeMiB = 512; }    a writable /tmp
#   shared = { media = { access = "rw"; mount = "/media"; }; }   asked for, granted per org
# The host:
#   bnox.things.<t>.env.NAME = "…";
#   bnox.shared.folders.<f> = { org = "bg"; };   /var/lib/bnox/shared/<f>, group bnox-shared-<f>, 2770
#   bnox.shared.grants = [ { thing; name; folder; } ];
#
# The runtimes (container, host-install, parts) call `bnoxDeclared.unit`
# for each unit and apply what it returns; so every unit is told the same
# environment.
{ lib, config, ... }:
let
  cfg = config.bnox.shared;
  natsCfg = config.bnox.nats;
  root = natsCfg.root;
  things = config.bnox.things;

  # {thing} and {home} in a unit's strings (D021); {package} is resolved by
  # the runtime (D038)
  expand =
    u: v:
    if builtins.isString v then
      builtins.replaceStrings [ "{thing}" "{home}" ] [ u.thing u.home ] v
    else if builtins.isAttrs v then
      lib.mapAttrs (_: expand u) v
    else if builtins.isList v then
      map (expand u) v
    else
      v;

  tmpSize = t: if builtins.isAttrs t then t.sizeMiB or 256 else 256;
  tmpWanted = t: t == true || builtins.isAttrs t;

  grantsFor = thing: builtins.filter (g: g.thing == thing) cfg.grants;

  # every unit's declarations: the thing's and its component's
  unit =
    u:
    # u = { thing; compName; comp; part; instance; user; home; actor; container; }
    let
      t = things.${u.thing};
      c = u.comp;
      envDeclared = t.envDeclared // c.envDeclared;
      envFinal = expand u (envDeclared // lib.filterAttrs (k: _: envDeclared ? ${k}) t.env);
      state = expand u (t.state // c.state);
      statePath = n: "${u.home}/state/${n}";
      tmp = if c.tmp != null then c.tmp else t.tmp;
      shared = t.shared // c.shared;
      sharedGrants = lib.concatLists (
        lib.mapAttrsToList (
          n: s:
          let
            gs = builtins.filter (g: g.name == n) (grantsFor u.thing);
            several = builtins.length gs > 1;
          in
          map (g: {
            folder = g.folder;
            path = "/var/lib/bnox/shared/${g.folder}";
            mount = if several then "${s.mount}/${cfg.folders.${g.folder}.org}" else s.mount;
            ro = s.access == "ro";
          }) gs
        ) shared
      );
      nats = t.hardening.network.nats;
      actor = if u.actor != null then u.actor else u.thing;
      orgs = natsCfg.computed.orgsOf actor;
      addrs = config.bnox.inbound.addresses."${u.thing}.${u.compName}" or [ ];
      hosts = lib.unique (map (a: a.host) addrs);
      packet = t.identityPacket && builtins.elem u.thing config.bnox.identity.readers && config.bnox.identity.packet != null;
      deps = t.depsRanges;
    in
    {
      env =
        {
          BNOX_THING = u.thing;
          BNOX_PART = u.compName;
          BNOX_HOME = u.home;
          BNOX_ORGS = builtins.toJSON orgs;
          BNOX_DEPS = builtins.toJSON deps;
        }
        // lib.optionalAttrs (u.instance != null) { BNOX_INSTANCE = u.instance; }
        // lib.optionalAttrs nats {
          NATS_URL = if u.container then "nats://10.0.2.2:4222" else "nats://127.0.0.1:4222";
          BNOX_NATS_ROOT = root;
          BNOX_NATS_ACTOR = actor;
          BNOX_NATS_INBOX = "${root}.inbox.${actor}";
          BNOX_NATS_CONTRACTS = natsCfg.contractsBucket;
          # D050: its grants and the orgs each covers
          BNOX_GRANTS = builtins.toJSON (natsCfg.computed.grantsTable actor);
        }
        // lib.optionalAttrs (addrs != [ ]) { BNOX_INBOUND = builtins.toJSON addrs; }
        // lib.optionalAttrs (builtins.length hosts == 1) { BNOX_BASE_URL = "https://${builtins.head hosts}"; }
        // lib.mapAttrs' (n: _: lib.nameValuePair "BNOX_STATE_${lib.toUpper n}" (if u.container then state.${n}.mount else statePath n)) state
        // lib.optionalAttrs packet { BNOX_IDENTITY_PACKET = "/run/bnox/identity/packet.json"; }
        // envFinal;
      # the folders a unit writes beyond its home, and those it only reads
      writable = map (g: g.path) (builtins.filter (g: !g.ro) sharedGrants);
      readOnly = map (g: g.path) (builtins.filter (g: g.ro) sharedGrants);
      # state folders as tmpfiles settings, keyed by path: the parent too,
      # owned by the user (v0.6.1: left to tmpfiles, `state` was made by
      # root and tmpfiles then refused the home → state transition, so
      # state/<name> was never made). A `d` line also fixes the mode and
      # owner of a folder that exists. Keyed by path, a home shared by two
      # units gives one entry; bnox-validate checks these.
      stateDirs = lib.optionalAttrs (state != { }) (
        lib.genAttrs ([ "${u.home}/state" ] ++ map statePath (builtins.attrNames state)) (_: {
          d = {
            user = u.user;
            group = u.user;
            mode = "0700";
          };
        })
      );
      groups = map (g: "bnox-shared-${g.folder}") sharedGrants;
      inherit packet;
      # containers: mounts and options
      volumes =
        lib.mapAttrsToList (n: s: "${statePath n}:${s.mount}") state
        ++ map (g: "${g.path}:${g.mount}${lib.optionalString g.ro ":ro"}") sharedGrants
        ++ lib.optional packet "${packetFile}:/run/bnox/identity/packet.json:ro";
      extraOptions =
        lib.optional (tmpWanted tmp) "--tmpfs=/tmp:rw,size=${toString (tmpSize tmp)}m,mode=1777"
        # the user's supplementary groups reach the container (shared folders)
        ++ lib.optional (sharedGrants != [ ]) "--group-add=keep-groups";
      restartTriggers = lib.optional packet packetFile;
      # {thing} and {home} in execStart (D021); {package} is the runtime's
      execStart =
        if c.execStart == null then
          null
        else
          let
            pkgRoot = "/var/lib/bnox/packages/${u.thing}";
            withNamed = builtins.foldl' (acc: n: builtins.replaceStrings [ "{package:${n}}" ] [ "${pkgRoot}/${n}.current" ] acc) c.execStart (
              builtins.attrNames t.artifacts
            );
          in
          expand u (
            if c.package == null then withNamed else builtins.replaceStrings [ "{package}" ] [ "${pkgRoot}/${c.package}.current" ] withNamed
          );
    };

  packetFile = if config.bnox.identity.packet == null then null else builtins.path { path = config.bnox.identity.packet; name = "bnox-identity-packet.json"; };

  errors =
    # env: the host overrides declared keys only
    lib.concatLists (
      lib.mapAttrsToList (
        n: t:
        let
          declared = t.envDeclared // lib.foldl' (acc: c: acc // c.envDeclared) { } (builtins.attrValues t.components);
        in
        map (k: "bnox: the host sets env ${k} on ${n}, which ${n} does not declare (bnox D034)") (
          builtins.filter (k: !(declared ? ${k})) (builtins.attrNames t.env)
        )
      ) (lib.filterAttrs (_: t: t.enable) things)
    )
    # shared folders: one org from the packet; grants name a folder and a declared ask
    ++ lib.concatLists (
      lib.mapAttrsToList (
        f: fo:
        lib.optional (!(builtins.elem fo.org config.bnox.identity.computed.orgIds))
          "bnox: shared folder \"${f}\" belongs to org \"${fo.org}\", which is not in the identity packet (bnox D034)"
      ) cfg.folders
    )
    ++ lib.concatMap (
      g:
      let
        t = things.${g.thing} or null;
        asks = if t == null then { } else t.shared // lib.foldl' (acc: c: acc // c.shared) { } (builtins.attrValues t.components);
      in
      lib.optional (t == null || !t.enable) "bnox: bnox.shared.grants names \"${g.thing}\", which is no enabled thing"
      ++ lib.optional (t != null && !(asks ? ${g.name})) "bnox: bnox.shared.grants gives ${g.thing} \"${g.name}\", which it does not ask for"
      ++ lib.optional (!(cfg.folders ? ${g.folder})) "bnox: bnox.shared.grants names folder \"${g.folder}\", which bnox.shared.folders does not declare"
    ) cfg.grants;
in
{
  options.bnox.shared = {
    folders = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.org = lib.mkOption { type = lib.types.str; description = "The org the folder belongs to (from the identity packet)."; };
      });
      default = { };
      description = "Shared folders: /var/lib/bnox/shared/<name>, group bnox-shared-<name>, 2770 setgid (bnox D034).";
    };
    grants = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          thing = lib.mkOption { type = lib.types.str; };
          name = lib.mkOption { type = lib.types.str; description = "The thing's ask (its shared.<name>)."; };
          folder = lib.mkOption { type = lib.types.str; };
        };
      });
      default = [ ];
    };
  };

  config = {
    _module.args.bnoxDeclared = { inherit unit expand; };
    assertions = map (m: { assertion = false; message = m; }) errors;
    users.groups = lib.mapAttrs' (f: _: lib.nameValuePair "bnox-shared-${f}" { }) cfg.folders;
    systemd.tmpfiles.rules =
      lib.optional (cfg.folders != { }) "d /var/lib/bnox/shared 0755 root root -"
      ++ lib.mapAttrsToList (f: _: "d /var/lib/bnox/shared/${f} 2770 root bnox-shared-${f} -") cfg.folders
      ++ lib.optionals (packetFile != null && config.bnox.identity.readers != [ ]) [
        "d /run/bnox/identity 0755 root root -"
        "L+ /run/bnox/identity/packet.json - - - - ${packetFile}"
      ];
  };
}
