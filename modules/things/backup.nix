# v0.12.0 — the backup actor's reader may read what the host grants, and
# pause things (bnox D148 items 2 and 3; D152, D153; from D070 point 4,
# D071, D081 points 1 and 2, D143 point 3).
#
# The host grants, beside the broker coverage of D062:
#   bnox.nats.backup.state  = [ "<thing>" "<thing>.<state name>" … ];
#   bnox.nats.backup.shared = [ "<folder>" … ];        bnox.shared.folders
#   bnox.nats.backup.slots  = [ "<thing>/<slot>" … ];  secret slot files
#   bnox.nats.backup.stop   = [ "<unit>" … ];          units it may stop and start
#
# Things' files are their own (0700/0600), so the reader gets no mounts or
# groups on them: the backup read helper (pkgs/bnox-backup-read.sh), run as
# root per connection on /run/bnox/backup-read/sock, streams a granted
# folder or slot, and stops and starts granted units under a lease (D152).
# The reader's units are told BNOX_BACKUP_READ (the socket) and
# BNOX_BACKUP_GRANTS (what is granted, JSON); a container sees the socket's
# folder at the same path.
#
# Pause (D153): when the host has a backup actor, every thing on the broker
# may hear request.bnox-backup.<org>.<owner>.backup.{pause,resume} (the
# permissions are in modules/nats/default.nix).
{
  lib,
  config,
  pkgs,
  ...
}:
let
  bk = config.bnox.nats.backup;
  things = lib.filterAttrs (_: t: t.enable) config.bnox.things;
  reader = bk.reader;
  byThing = reader != null && reader != "host";

  # a thing's state names in its own home: its own and its non-separate
  # components' (a separate part has its own home)
  stateNames = t: lib.unique (builtins.attrNames t.state ++ lib.concatMap (c: lib.optionals (c.enable && !c.separate) (builtins.attrNames c.state)) (builtins.attrValues t.components));
  slotNames = t: lib.unique (t.secrets ++ lib.concatMap (c: lib.optionals c.enable c.secrets) (builtins.attrValues t.components));

  split1 = sep: s: let i = lib.strings.splitString sep s; in { a = builtins.head i; b = lib.concatStringsSep sep (builtins.tail i); n = builtins.length i; };

  stateEntries = lib.concatMap (
    e:
    let
      p = split1 "." e;
    in
    if !(things ? ${p.a}) then [ ]
    else if p.n == 1 then map (n: "${p.a}.${n}") (stateNames things.${p.a})
    else [ e ]
  ) bk.state;

  grants = {
    state = lib.unique stateEntries;
    shared = lib.unique bk.shared;
    slots = lib.unique bk.slots;
    stop = lib.unique bk.stop;
    stopLeaseMaxSec = bk.stopLeaseMaxSec;
  };
  anyGrant = grants.state != [ ] || grants.shared != [ ] || grants.slots != [ ] || grants.stop != [ ];
  helperOn = byThing && anyGrant;
  grantsFile = pkgs.writeText "bnox-backup-grants.json" (builtins.toJSON grants);
  sockDir = "/run/bnox/backup-read";
  sock = "${sockDir}/sock";

  helper = pkgs.writeShellApplication {
    name = "bnox-backup-read";
    runtimeInputs = [ pkgs.jq pkgs.gnutar pkgs.coreutils pkgs.systemd ];
    text = builtins.readFile ../../pkgs/bnox-backup-read.sh;
  };

  # ---- coverage (D148 item 1, 5KJN): what each backup facet key may name
  # that the build covers. Keys are <thing>.facet.backup (default install)
  # and <thing>.org.<org>.facet.backup (a further install, D109 F3).
  nc = config.bnox.nats.computed;
  covStreams = nc.backup.streams or [ ];
  backupFiles = builtins.filter (f: f.facet == "backup") (config.bnox.facets.computed.files or [ ]);
  keyOrg = k: let m = builtins.match "[^.]+\\.org\\.([^.]+)\\.facet\\.backup" k; in if m == null then null else builtins.head m;
  coverage = builtins.listToAttrs (lib.concatMap (
    f:
    let
      t = config.bnox.things.${f.install};
      owner = if t.installOf != null then t.installOf else f.install;
    in
    map (
      k:
      let
        org = keyOrg k;
        mine = st: st.owner == owner && (org == null || st.org == null || st.org == org);
      in
      lib.nameValuePair k {
        install = f.install;
        streams = lib.unique (map (st: "${st.kind}.${st.split}") (builtins.filter (st: mine st && builtins.elem st.name covStreams) (nc.streams or [ ])));
        buckets = map (b: b.bucket) (builtins.filter (b: b.owner == owner && builtins.elem b.stream covStreams) (nc.buckets or [ ]));
        state = map (e: lib.removePrefix "${f.install}." e) (builtins.filter (e: lib.hasPrefix "${f.install}." e) grants.state);
      }
    ) f.keys
  ) backupFiles);

  listed = bk.state != [ ] || bk.shared != [ ] || bk.slots != [ ] || bk.stop != [ ];
  tok = s: builtins.match "[A-Za-z0-9_][A-Za-z0-9_.@~-]*" s != null && !(lib.hasInfix ".." s);
  errors =
    lib.optional (listed && reader == null) "bnox.nats.backup: state, shared, slots or stop are granted, but there is no reader (bnox D152)"
    ++ lib.optional (listed && reader == "host") "bnox.nats.backup: state, shared, slots and stop are for a reader thing, not \"host\" (root reads by hand; bnox D152)"
    ++ lib.concatMap (
      e:
      let
        p = split1 "." e;
      in
      if !(things ? ${p.a}) then [ "bnox.nats.backup.state: \"${e}\" names no enabled thing (bnox D152)" ]
      else if p.n > 1 && !(builtins.elem p.b (stateNames things.${p.a})) then
        [ "bnox.nats.backup.state: ${p.a} declares no state \"${p.b}\" in its own home (bnox D152)" ]
      else if p.n == 1 && stateNames things.${p.a} == [ ] then [ "bnox.nats.backup.state: ${p.a} declares no state (bnox D152)" ]
      else [ ]
    ) bk.state
    ++ map (f: "bnox.nats.backup.shared: \"${f}\" is no folder in bnox.shared.folders (bnox D081, D152)") (
      builtins.filter (f: !(config.bnox.shared.folders ? ${f})) bk.shared
    )
    ++ lib.concatMap (
      e:
      let
        p = split1 "/" e;
      in
      if p.n != 2 || !(things ? ${p.a}) then [ "bnox.nats.backup.slots: \"${e}\" is not <enabled thing>/<slot> (bnox D081, D152)" ]
      else if !(builtins.elem p.b (slotNames things.${p.a})) then [ "bnox.nats.backup.slots: ${p.a} declares no secret slot \"${p.b}\" (bnox D081, D152)" ]
      else [ ]
    ) bk.slots
    ++ map (u: "bnox.nats.backup.stop: \"${u}\" is not a unit of an enabled thing (a name starting with the thing's, bnox D071, D153)") (
      builtins.filter (u: !(tok u) || !(lib.any (n: u == n || lib.hasPrefix "${n}-" u || lib.hasPrefix "podman-${n}" u) (builtins.attrNames things))) bk.stop
    )
    ++ map (e: "bnox.nats.backup: \"${e}\" is not a plain name") (builtins.filter (e: !(tok e) && !(lib.hasInfix "/" e)) (bk.state ++ bk.shared));
in
{
  options.bnox.nats.backup = {
    state = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "State folders the backup reader may read through the helper: \"<thing>\" (all its state in its home) or \"<thing>.<state name>\" (bnox D070, D152).";
    };
    shared = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Shared folders (bnox.shared.folders) the backup reader may read through the helper (bnox D081, D152).";
    };
    slots = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Secret slot files, \"<thing>/<slot>\", the backup reader may read through the helper; off unless listed (bnox D081, D143, D152).";
    };
    stop = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Units of things that cannot pause themselves, which the backup reader may stop and start through the helper, under a lease (bnox D071, D153).";
    };
    stopLeaseMaxSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 900;
      description = "The longest lease a stop may ask for; the unit is started again when it ends.";
    };
    computed = lib.mkOption {
      type = lib.types.attrs;
      internal = true;
      default = { };
    };
  };

  config = lib.mkMerge [
    {
      bnox.nats.backup.computed = {
        inherit grants helperOn sock sockDir coverage;
        coverageFile = pkgs.writeText "bnox-backup-coverage.json" (builtins.toJSON coverage);
      };
      assertions = map (m: { assertion = false; message = m; }) errors;
    }
    (lib.mkIf helperOn {
      systemd.sockets.bnox-backup-read = {
        description = "bnox: the backup read helper's socket (D152)";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ sock ];
        socketConfig = {
          Accept = true;
          SocketUser = reader;
          SocketGroup = reader;
          SocketMode = "0600";
          DirectoryMode = "0755";
          MaxConnections = 8;
        };
      };
      systemd.services."bnox-backup-read@" = {
        description = "bnox: the backup read helper, one connection (D152)";
        serviceConfig = {
          ExecStart = "${helper}/bin/bnox-backup-read ${grantsFile}";
          StandardInput = "socket";
          StandardOutput = "socket";
          StandardError = "journal";
          User = "root";
          # reads any granted file; writes nothing but its lease timers
          CapabilityBoundingSet = [ "CAP_DAC_READ_SEARCH" ];
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateNetwork = true;
          NoNewPrivileges = true;
          RestrictAddressFamilies = [ "AF_UNIX" ];
        };
      };
    })
  ];
}
