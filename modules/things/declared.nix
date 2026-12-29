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
  # v0.8.0 (D063): and {port:<name>}, the thing's number for that name
  portsOf = thing: config.bnox.ports.computed.${thing} or { };
  expand =
    u: v:
    if builtins.isString v then
      let ps = portsOf u.thing; in
      builtins.replaceStrings
        ([ "{thing}" "{home}" ] ++ map (n: "{port:${n}}") (builtins.attrNames ps))
        ([ u.thing u.home ] ++ map toString (builtins.attrValues ps))
        v
    else if builtins.isAttrs v then
      lib.mapAttrs (_: expand u) v
    else if builtins.isList v then
      map (expand u) v
    else
      v;

  tmpSize = t: if builtins.isAttrs t then t.sizeMiB or 256 else 256;
  tmpWanted = t: t == true || builtins.isAttrs t;

  grantsFor = thing: builtins.filter (g: g.thing == thing) cfg.grants;

  # ---- v0.7.0 (D055): shares, read-only sub-folders of a thing's state ----
  sharesCfg = config.bnox.shares;
  enabledThings = lib.filterAttrs (_: t: t.enable) things;
  separateOf = t: lib.filterAttrs (_: c: c.enable && c.separate) t.components;
  hasOwnUnit = t: lib.any (c: c.enable && !c.separate) (builtins.attrValues t.components);
  # a reader is an actor with a Unix user: a thing's own units run as the
  # thing; a separate part (or instance) as its own user
  readerUsers = lib.foldl' (
    acc: n:
    let
      t = enabledThings.${n};
    in
    acc
    // lib.optionalAttrs (hasOwnUnit t) { ${n} = n; }
    // lib.foldl' (
      a: cn:
      let
        c = t.components.${cn};
      in
      a
      // builtins.listToAttrs (
        map (i: if i == null then lib.nameValuePair "${n}-${cn}" "${n}-${cn}" else lib.nameValuePair i "${n}-${i}") (
          if c.perInstance then c.instances else [ null ]
        )
      )
    ) { } (builtins.attrNames (separateOf t))
  ) { } (builtins.attrNames enabledThings);
  orgsOf = a: natsCfg.computed.orgsOf a;
  ownerHome = o: "/var/lib/${o}";
  sharesGroup = o: "${o}-shares";
  shareOf = g: (enabledThings.${g.owner} or { shares = { }; }).shares.${g.share} or null;
  grantOk = g: shareOf g != null && readerUsers ? ${g.reader} && g.reader != g.owner && hasOwnUnit enabledThings.${g.owner};
  okGrants = builtins.filter grantOk sharesCfg.grants;
  # one entry per (grant, org): the leaf the reader gets
  shareLeaves = lib.concatMap (
    g:
    let
      s = shareOf g;
      withOrg = lib.hasInfix "{org}" s.path;
      both = builtins.filter (o: builtins.elem o (orgsOf g.owner)) (orgsOf g.reader);
      orgs = if !withOrg then [ "-" ] else if g.orgs == "own" then both else builtins.filter (o: builtins.elem o both) g.orgs;
      base = "${ownerHome g.owner}/state/${s.state}";
      mount = if g.mount != null then g.mount else "/shares/${g.owner}/${g.share}";
    in
    map (
      org:
      let
        rel = builtins.replaceStrings [ "{org}" "{reader}" ] [ org g.reader ] s.path;
      in
      {
        inherit (g) owner share reader;
        inherit org base rel;
        readerUser = readerUsers.${g.reader};
        leaf = "${base}/${rel}";
        mount = if withOrg then "${mount}/${org}" else mount;
      }
    ) orgs
  ) okGrants;
  sharedStates = o: lib.unique (map (l: (shareOf l).state) (builtins.filter (l: l.owner == o) shareLeaves));
  dirEntry = user: group: mode: { d = { inherit user group mode; }; };
  # the folders below the shared state, up to each leaf: traverse only for
  # the owner's readers (0710), the leaf the reader's (2750, its group)
  shareDirs = lib.foldl' (
    acc: l:
    let
      parts = lib.splitString "/" l.rel;
      prefixes = lib.genList (i: lib.concatStringsSep "/" (lib.take (i + 1) parts)) (builtins.length parts - 1);
    in
    acc
    // { ${ownerHome l.owner} = dirEntry l.owner (sharesGroup l.owner) "0710"; }
    // builtins.listToAttrs (map (p: lib.nameValuePair "${l.base}/${p}" (dirEntry l.owner (sharesGroup l.owner) "0710")) prefixes)
    // { ${l.leaf} = dirEntry l.owner l.readerUser "2750"; }
  ) { } shareLeaves;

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
      # D055: who this unit is as a reader, the leaves it gets; as an owner,
      # the state folders it shares (traverse for its readers)
      readerId = if !u.part then u.thing else if u.instance == null then "${u.thing}-${u.compName}" else u.instance;
      myLeaves = builtins.filter (l: l.reader == readerId && l.readerUser == u.user) shareLeaves;
      isOwner = !u.part && u.home == ownerHome u.thing;
      lent = if isOwner then sharedStates u.thing else [ ];
      stateEntry = n: if builtins.elem n lent then dirEntry u.user (sharesGroup u.thing) "0710" else dirEntry u.user u.user "0700";
      sharesOut = lib.foldl' (
        acc: l:
        lib.recursiveUpdate acc { ${l.share}.${l.org} = (acc.${l.share}.${l.org} or [ ]) ++ [ l.reader ]; }
      ) { } (builtins.filter (l: isOwner && l.owner == u.thing) shareLeaves);
      sharedIn = lib.foldl' (
        acc: l: lib.recursiveUpdate acc { "${l.owner}.${l.share}".${l.org} = if u.container then l.mount else l.leaf; }
      ) { } myLeaves;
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
            inherit n;
            folder = g.folder;
            org = cfg.folders.${g.folder}.org;
            path = "/var/lib/bnox/shared/${g.folder}";
            mount = if several then "${s.mount}/${cfg.folders.${g.folder}.org}" else s.mount;
            ro = s.access == "ro";
          }) gs
        ) shared
      );
      nats = t.hardening.network.nats;
      # v0.10.0 (D082): a further install acts as <thing>~<suffix>
      actor = if u.actor != null then u.actor else if t.installOf == null then u.thing else "${t.installOf}~${t.suffix}";
      orgs = natsCfg.computed.orgsOf actor;
      served = if nats then natsCfg.computed.servedOrgs actor else orgs;
      addrs = config.bnox.inbound.addresses."${u.thing}.${u.compName}" or [ ];
      hosts = lib.unique (map (a: a.host) addrs);
      # v0.10.0 (D082): a bnox-id install gets only its own registry's packet
      sfx = if t.suffix != null then t.suffix else "";
      packetFile = packetFiles.${sfx} or null;
      packetAt = if sfx == "" then "/run/bnox/identity/packet.json" else "/run/bnox/identity/packet-${sfx}.json";
      packet = t.identityPacket && builtins.elem u.thing config.bnox.identity.readers && packetFile != null;
      deps = t.depsRanges;
    in
    {
      env =
        {
          # v0.10.0 (D082, D083): the thing, the install's name and suffix
          # (the default install: its thing's name, no suffix); the orgs it
          # serves, "-" included for the default (D080 point 5)
          BNOX_THING = if t.installOf != null then t.installOf else u.thing;
          BNOX_INSTALL = u.thing;
          BNOX_SUFFIX = if t.suffix != null then t.suffix else "";
          BNOX_PART = u.compName;
          BNOX_HOME = u.home;
          BNOX_ORGS = builtins.toJSON (lib.unique served);
          BNOX_DEPS = builtins.toJSON deps;
        }
        // lib.optionalAttrs (u.instance != null) { BNOX_INSTANCE = u.instance; }
        # v0.8.0 (D063): the thing's named ports
        // lib.mapAttrs' (n: p: lib.nameValuePair "BNOX_PORT_${lib.toUpper (builtins.replaceStrings [ "-" ] [ "_" ] n)}" (toString p)) (portsOf u.thing)
        # v0.8.0 (D062): the backup actor, for its reader's units
        // lib.optionalAttrs (natsCfg.backup.reader == u.thing) {
          BNOX_BACKUP_ACTOR = "bnox-backup";
          BNOX_BACKUP_INBOX = natsCfg.computed.backup.inbox;
          BNOX_BACKUP_STREAMS = builtins.toJSON natsCfg.computed.backup.streams;
        }
        # v0.12.0 (D140, D074): the restore actor, for its reader's units
        // lib.optionalAttrs (natsCfg.restore.reader == u.thing) (
          {
            BNOX_RESTORE_ACTOR = "bnox-restore";
            BNOX_RESTORE_INBOX = natsCfg.computed.restore.inbox;
          }
          // lib.optionalAttrs (natsCfg.restore.computed.writeOn or false) {
            BNOX_RESTORE_WRITE = natsCfg.restore.computed.writeSock;
          }
          // lib.optionalAttrs natsCfg.computed.scratch.on {
            BNOX_RESTORE_SCRATCH = "nats://${if u.container then "10.0.2.2" else "127.0.0.1"}:${toString natsCfg.computed.scratch.port}";
          }
        )
        # v0.12.0 (D152): the backup read helper's socket, and what it grants
        // lib.optionalAttrs (natsCfg.backup.reader == u.thing && natsCfg.backup.computed.helperOn) {
          BNOX_BACKUP_READ = natsCfg.backup.computed.sock;
          BNOX_BACKUP_GRANTS = builtins.toJSON natsCfg.backup.computed.grants;
        }
        // lib.optionalAttrs nats {
          NATS_URL = if u.container then "nats://10.0.2.2:4222" else "nats://127.0.0.1:4222";
          BNOX_NATS_ROOT = root;
          BNOX_NATS_ACTOR = actor;
          BNOX_NATS_INBOX = "${root}.inbox.${actor}";
          BNOX_NATS_CONTRACTS = natsCfg.contractsBucket;
          # D050: its grants and the orgs each covers
          BNOX_GRANTS = builtins.toJSON (natsCfg.computed.grantsTable actor);
          # v0.10.0 (D078, D083): the real stream ids, per common name and org
          BNOX_STREAMS = builtins.toJSON (natsCfg.computed.streamsTable u.thing actor);
          BNOX_BUCKETS = builtins.toJSON (natsCfg.computed.bucketsTable u.thing actor);
        }
        // lib.optionalAttrs (addrs != [ ]) { BNOX_INBOUND = builtins.toJSON addrs; }
        // lib.optionalAttrs (builtins.length hosts == 1) { BNOX_BASE_URL = "https://${builtins.head hosts}"; }
        // lib.mapAttrs' (n: _: lib.nameValuePair "BNOX_STATE_${lib.toUpper n}" (if u.container then state.${n}.mount else statePath n)) state
        # v0.10.0 (D083): state per state name and org; thing-wide ("*")
        # until the thing ships its split step
        // lib.optionalAttrs (state != { }) {
          BNOX_STATE = builtins.toJSON (lib.mapAttrs (n: _: { "*" = if u.container then state.${n}.mount else statePath n; }) state);
        }
        // lib.optionalAttrs packet { BNOX_IDENTITY_PACKET = packetAt; }
        // lib.optionalAttrs (sharesOut != { }) { BNOX_SHARES = builtins.toJSON sharesOut; }
        // lib.optionalAttrs (sharedIn != { }) { BNOX_SHARED_IN = builtins.toJSON sharedIn; }
        # v0.7.1 (D059): each granted shared folder's org and where the unit sees it
        // lib.optionalAttrs (sharedGrants != [ ]) {
          BNOX_SHARED = builtins.toJSON (
            lib.foldl' (acc: g: lib.recursiveUpdate acc { ${g.n}.${g.org} = if u.container then g.mount else g.path; }) { } sharedGrants
          );
        }
        // envFinal;
      # the folders a unit writes beyond its home, and those it only reads
      writable = map (g: g.path) (builtins.filter (g: !g.ro) sharedGrants);
      readOnly = map (g: g.path) (builtins.filter (g: g.ro) sharedGrants) ++ lib.optionals (!u.container) (map (l: l.leaf) myLeaves);
      # state folders as tmpfiles settings, keyed by path: the parent too,
      # owned by the user (v0.6.1: left to tmpfiles, `state` was made by
      # root and tmpfiles then refused the home → state transition, so
      # state/<name> was never made). A `d` line also fixes the mode and
      # owner of a folder that exists. Keyed by path, a home shared by two
      # units gives one entry; bnox-validate checks these.
      stateDirs = lib.optionalAttrs (state != { }) (
        { "${u.home}/state" = if lent != [ ] then dirEntry u.user (sharesGroup u.thing) "0710" else dirEntry u.user u.user "0700"; }
        // lib.genAttrs' (builtins.attrNames state) (n: lib.nameValuePair (statePath n) (stateEntry n))
      );
      groups = map (g: "bnox-shared-${g.folder}") sharedGrants ++ lib.unique (map (l: sharesGroup l.owner) myLeaves);
      inherit packet;
      # containers: mounts and options
      volumes =
        lib.mapAttrsToList (n: s: "${statePath n}:${s.mount}") state
        ++ map (g: "${g.path}:${g.mount}${lib.optionalString g.ro ":ro"}") sharedGrants
        ++ map (l: "${l.leaf}:${l.mount}:ro") myLeaves
        ++ lib.optional packet "${packetFile}:${packetAt}:ro"
        # v0.12.0 (D073): the restore write helper's socket folder
        ++ lib.optional (natsCfg.restore.reader == u.thing && (natsCfg.restore.computed.writeOn or false)) "/run/bnox/restore-write:/run/bnox/restore-write"
        # v0.12.0 (D152): the backup read helper's socket folder
        ++ lib.optional (natsCfg.backup.reader == u.thing && natsCfg.backup.computed.helperOn) (
          let d = natsCfg.backup.computed.sockDir; in "${d}:${d}"
        );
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

  packetFiles = lib.mapAttrs (x: f: builtins.path { path = f; name = if x == "" then "bnox-identity-packet.json" else "bnox-identity-packet-${x}.json"; }) config.bnox.identity.computed.packetFiles;

  errors =
    # v0.8.0 (D063): a {port:<name>} the manifest's ports do not name
    lib.concatLists (
      lib.mapAttrsToList (
        n: t:
        let
          strs = lib.concatMap (c: lib.optional (c.execStart != null) c.execStart ++ builtins.filter builtins.isString (builtins.attrValues c.envDeclared)) (builtins.attrValues t.components)
            ++ builtins.filter builtins.isString (builtins.attrValues t.envDeclared);
          used = lib.unique (lib.concatMap (x: map builtins.head (builtins.filter builtins.isList (builtins.split "\\{port:([^}]*)}" x))) strs);
        in
        map (p: "bnox: ${n} uses {port:${p}}, which its manifest does not name in ports (bnox D063)") (builtins.filter (p: !(builtins.elem p t.ports)) used)
      ) (lib.filterAttrs (_: t: t.enable) things)
    )
    # env: the host overrides declared keys only
    ++ lib.concatLists (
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
      # v0.7.1 (D059): one folder per org for a name, so <mount>/<org> and
      # BNOX_SHARED name exactly one
      ++ lib.optional (
        cfg.folders ? ${g.folder}
        && builtins.length (
          builtins.filter (h: h.thing == g.thing && h.name == g.name && cfg.folders ? ${h.folder} && cfg.folders.${h.folder}.org == cfg.folders.${g.folder}.org) cfg.grants
        ) > 1
      ) "bnox: bnox.shared.grants gives ${g.thing} \"${g.name}\" two folders of org \"${cfg.folders.${g.folder}.org}\" (bnox D059)"
    ) cfg.grants
    # D055: a share lives in a state folder of a thing with units of its own;
    # its path names the reader, stays inside, and is relative
    ++ lib.concatLists (
      lib.mapAttrsToList (
        n: t:
        let
          states = t.state // lib.foldl' (acc: c: acc // c.state) { } (builtins.filter (c: c.enable && !c.separate) (builtins.attrValues t.components));
        in
        lib.concatLists (
          lib.mapAttrsToList (
            sn: s:
            let
              w = "bnox: ${n} shares \"${sn}\"";
            in
            lib.optional (!(states ? ${s.state})) "${w} in state \"${s.state}\", which it does not declare (bnox D055)"
            ++ lib.optional (!(lib.hasInfix "{reader}" s.path)) "${w}: its path must contain {reader} (bnox D055)"
            ++ lib.optional (lib.hasPrefix "/" s.path || builtins.elem ".." (lib.splitString "/" s.path) || lib.hasSuffix "/" s.path)
              "${w}: its path \"${s.path}\" must be relative, without \"..\" (bnox D055)"
            ++ lib.optional (!(hasOwnUnit t)) "${w}, but every component is a separate part: no home to share from (bnox D055)"
          ) t.shares
        )
      ) enabledThings
    )
    ++ lib.concatMap (
      g:
      let
        w = "bnox: bnox.shares.grants: ${g.owner}.${g.share} for ${g.reader}";
        o = enabledThings.${g.owner} or null;
        both = builtins.filter (x: builtins.elem x (orgsOf g.owner)) (orgsOf g.reader);
      in
      lib.optional (o == null) "${w}: \"${g.owner}\" is no enabled thing"
      ++ lib.optional (o != null && !(o.shares ? ${g.share})) "${w}: ${g.owner} declares no share \"${g.share}\""
      ++ lib.optional (!(readerUsers ? ${g.reader})) "${w}: \"${g.reader}\" is no thing, agent or separate part with a user of its own"
      ++ lib.optional (g.reader == g.owner) "${w}: an owner does not share with itself"
      ++ lib.optionals (g.orgs != "own") (
        map (x: "${w}: org \"${x}\" is not in both ${g.reader}'s and ${g.owner}'s packet orgs") (builtins.filter (x: !(builtins.elem x both)) g.orgs)
      )
      ++ lib.optional (builtins.length (builtins.filter (h: h.owner == g.owner && h.share == g.share && h.reader == g.reader) sharesCfg.grants) > 1)
        "${w}: granted twice"
    ) sharesCfg.grants;
in
{
  options.bnox.shares = {
    grants = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          owner = lib.mkOption { type = lib.types.str; description = "The thing that shares (its host name)."; };
          share = lib.mkOption { type = lib.types.str; description = "The owner's shares.<name>."; };
          reader = lib.mkOption { type = lib.types.str; description = "A thing, agent or separate part (its actor name)."; };
          orgs = lib.mkOption {
            type = lib.types.either (lib.types.enum [ "own" ]) (lib.types.listOf lib.types.str);
            default = "own";
            description = "\"own\": the reader's packet orgs the owner also has; or a subset of them.";
          };
          mount = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "Containers: where it appears (default /shares/<owner>/<share>), one sub-folder per org."; };
        };
      });
      default = [ ];
      description = "Read-only sub-folders of a thing's state, lent to other things (bnox D055). Removing a grant unshares.";
    };
    computed = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      internal = true;
      readOnly = true;
      default = shareLeaves;
      description = "Each (grant, org): owner, share, reader, readerUser, org, leaf, mount.";
    };
  };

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
    users.groups =
      lib.mapAttrs' (f: _: lib.nameValuePair "bnox-shared-${f}" { }) cfg.folders
      // builtins.listToAttrs (map (l: lib.nameValuePair (sharesGroup l.owner) { }) shareLeaves);
    systemd.tmpfiles.settings.bnox-state = shareDirs;
    # v0.7.0-rc.3 (bghubtest): NixOS's user activation chowns a createHome
    # home to the user's primary group and chmods it to homeMode on every
    # switch, undoing the 0710 <owner>-shares above until the next boot.
    # A share owner's home is tmpfiles' alone.
    users.users = builtins.listToAttrs (map (l: lib.nameValuePair l.owner { createHome = lib.mkForce false; }) shareLeaves);
    systemd.tmpfiles.rules =
      lib.optional (cfg.folders != { }) "d /var/lib/bnox/shared 0755 root root -"
      ++ lib.mapAttrsToList (f: _: "d /var/lib/bnox/shared/${f} 2770 root bnox-shared-${f} -") cfg.folders
      ++ lib.optionals (packetFiles != { } && config.bnox.identity.readers != [ ]) (
        [ "d /run/bnox/identity 0755 root root -" ]
        ++ lib.mapAttrsToList (x: f: "L+ /run/bnox/identity/${if x == "" then "packet" else "packet-${x}"}.json - - - - ${f}") packetFiles
      );
  };
}
