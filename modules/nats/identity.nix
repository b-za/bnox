# v0.6.0 — bnox_id's config packet (bnox D012 item 4; D018, D025, D028,
# D031, D032; bnox-bg D650, D656, D662; bnox-id FHLT, S68U, I2L2, 9W98,
# W1OI, G9U5, PLAI, 6ZTC).
#
# Level 1: one JSON document in the host repo, read at evaluation:
#   { "packetVersion": 1,
#     "orgs":   { "<org>": {} },
#     "actors": { "<name>": { "type": "person"|"agent"|"thing"|"host",
#                             "orgs": [ "<org>" … ],            # non-empty
#                             "bnoxId": "<uuid>",               # persons only, optional
#                             "modes": { "<m>": { "orgs": [ … ],      # ⊆ the person's
#                                                 "grants": [ "<owner>.<offer>" … ],
#                                                 "heldBy": [ "<thing or agent>" … ] } } } } }
# Read strictly: an unknown key at any level, or an unknown packetVersion,
# fails evaluation. This file checks the packet on its own; the checks
# against what bnox registers (types, grants, heldBy) are in ./default.nix.
#
# v0.10.0 (D082, spec 2737 §2, J021): several registries. `packets` lists
# them; one without a suffix is the default registry, whose names are
# plain. A suffixed registry's actors act as <name>~<suffix> (modes as
# <p>_<m>~<suffix>, their holders likewise). Orgs and bnoxIds must not
# repeat across packets. `packet` alone is the one default registry.
{ lib, config, ... }:
let
  cfg = config.bnox.identity;
  versions = [ 1 ];

  packetList =
    if cfg.packets != [ ] then cfg.packets
    else lib.optional (cfg.packet != null) { packet = cfg.packet; suffix = null; };

  readOne =
    entry:
    let
      packet = lib.importJSON entry.packet;
      sfx = entry.suffix;
      nm = n: if sfx == null then n else "${n}~${sfx}";
      orgIds = builtins.attrNames (packet.orgs or { });
      actorsIn = packet.actors or { };
      persons = lib.filterAttrs (_: a: (a.type or null) == "person") actorsIn;
      errors = map (m: if sfx == null then m else "${m} (packet ${sfx})") (checkPacket packet orgIds actorsIn persons);
      modeActors = lib.concatMapAttrs (
        p: a:
        lib.mapAttrs' (
          m: md:
          lib.nameValuePair (nm "${p}_${m}") {
            type = "person";
            orgs = md.orgs or [ ];
            mode = {
              person = nm p;
              name = m;
              grants = md.grants or [ ];
              heldBy = map nm (md.heldBy or [ ]);
            };
          }
        ) (a.modes or { })
      ) persons;
    in
    {
      inherit errors orgIds modeActors packet;
      suffix = sfx;
      actors = lib.mapAttrs' (n: a: lib.nameValuePair (nm n) { inherit (a) type; orgs = a.orgs or [ ]; }) actorsIn;
      persons = map nm (builtins.attrNames persons);
      bnoxIds = lib.concatMap (a: lib.optional (a ? bnoxId) a.bnoxId) (builtins.attrValues persons);
    };
  read = map readOne packetList;
  orgIds = lib.concatMap (r: r.orgIds) read;
  merged = {
    actors = lib.foldl' (acc: r: acc // r.actors) { } read;
    modeActors = lib.foldl' (acc: r: acc // r.modeActors) { } read;
    persons = lib.concatMap (r: r.persons) read;
  };
  sfxs = map (r: r.suffix) read;
  acrossErrors =
    lib.optional (cfg.packet != null && cfg.packets != [ ]) "bnox: identity: set bnox.identity.packets or packet, not both"
    ++ map (o: "bnox: identity packet: org \"${o}\" is in more than one packet (bnox D082)") (lib.unique (builtins.filter (o: lib.count (x: x == o) orgIds > 1) orgIds))
    ++ (let ids = lib.concatMap (r: r.bnoxIds) read; in
      map (i: "bnox: identity packet: bnoxId ${i} is in more than one packet (bnox D082)") (lib.unique (builtins.filter (i: lib.count (x: x == i) ids > 1) ids)))
    ++ lib.optional (lib.count (x: x == null) sfxs > 1) "bnox: identity: more than one packet without a suffix (one default registry, bnox D082)"
    ++ map (x: "bnox: identity: two packets have the suffix \"${x}\" (bnox D082)") (lib.unique (builtins.filter (x: x != null && lib.count (y: y == x) sfxs > 1) sfxs))
    ++ map (x: "bnox: identity: packet suffix \"${x}\" is not [a-z][a-z0-9]*") (builtins.filter (x: x != null && !(isName x)) sfxs);

  isName = n: builtins.match "[a-z][a-z0-9]*" n != null;
  isActorName = n: builtins.match "[a-z][a-z0-9_-]*" n != null;
  isUuid =
    u:
    builtins.isString u
    && builtins.match "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}" u != null;

  say = m: "bnox: identity packet: ${m}";
  unknownKeys =
    where: allowed: v:
    if !builtins.isAttrs v then
      [ (say "${where} is not an object") ]
    else
      map (k: say "${where} has an unknown key \"${k}\" (strict reading, bnox D031)") (
        builtins.filter (k: !(builtins.elem k allowed)) (builtins.attrNames v)
      );
  modeErrorsWith =
    orgListErrors: p: pa: m: md:
    let
      where = "actors.${p}.modes.${m}";
    in
    unknownKeys where [ "orgs" "grants" "heldBy" ] md
    ++ lib.optional (!isName m) (say "${where}: a mode name is [a-z][a-z0-9]*")
    ++ orgListErrors where (md.orgs or [ ])
    ++ map (o: say "${where} names org \"${o}\", which ${p} does not act in") (
      builtins.filter (o: !(builtins.elem o (pa.orgs or [ ]))) (md.orgs or [ ])
    )
    ++ lib.optional (!(builtins.isList (md.grants or [ ]))) (say "${where}.grants is not a list")
    ++ lib.optional (!(builtins.isList (md.heldBy or [ ]))) (say "${where}.heldBy is not a list");

  actorErrorsWith =
    orgListErrors: modeErrors: n: a:
    let
      where = "actors.${n}";
      type = a.type or null;
    in
    unknownKeys where (
      [ "type" "orgs" ]
      ++ lib.optionals (type == "person") [ "modes" "bnoxId" ]
    ) a
    ++ lib.optional (!(builtins.elem type [ "person" "agent" "thing" "host" ])) (
      say "${where} has type ${builtins.toJSON type} (person, agent, thing, host)"
    )
    ++ lib.optional (type == "person" && !(isName n)) (say "${where}: a person's name is [a-z][a-z0-9]*")
    ++ lib.optional (type != "person" && !(isActorName n)) (say "${where}: not an actor name")
    ++ orgListErrors where (a.orgs or [ ])
    ++ lib.optional (type == "person" && a ? bnoxId && !(isUuid a.bnoxId)) (
      say "${where}.bnoxId is not a UUID"
    )
    ++ lib.concatLists (lib.mapAttrsToList (modeErrors n a) (if type == "person" then a.modes or { } else { }));

  checkPacket =
    packet: orgIds: actorsIn: persons:
    let
      orgListErrors =
        where: os:
        if !(builtins.isList os) then
          [ (say "${where}.orgs is not a list") ]
        else
          lib.optional (os == [ ]) (say "${where}.orgs is empty")
          ++ map (o: say "${where} names org \"${o}\", which is not in orgs") (
            builtins.filter (o: !(builtins.elem o orgIds)) os
          );
      modeErrors = modeErrorsWith orgListErrors;
      actorErrors = actorErrorsWith orgListErrors modeErrors;
    in
    (
      unknownKeys "the packet" [ "packetVersion" "orgs" "actors" ] packet
      ++ lib.optional (!(builtins.elem (packet.packetVersion or null) versions)) (
        say "packetVersion ${builtins.toJSON (packet.packetVersion or null)} is unknown to this bnox (knows ${builtins.toJSON versions})"
      )
      ++ lib.concatLists (lib.mapAttrsToList (o: v: unknownKeys "orgs.${o}" [ ] v) (packet.orgs or { }))
      ++ map (o: say "org \"${o}\" is not [a-z][a-z0-9]*") (builtins.filter (o: !(isName o)) orgIds)
      ++ lib.concatLists (lib.mapAttrsToList actorErrors actorsIn)
      # no actor other than a person's mode is named <person>_…
      ++ lib.concatMap (
        p: map (n: say "actor \"${n}\" is named like ${p}'s mode (the ${p}_ prefix is ${p}'s)") (
          builtins.filter (n: lib.hasPrefix "${p}_" n) (builtins.attrNames actorsIn)
        )
      ) (builtins.attrNames persons)
      # bnoxId unique across persons
      ++ (
        let
          ids = lib.concatMap (a: lib.optional (a ? bnoxId) a.bnoxId) (builtins.attrValues persons);
        in
        map (i: say "bnoxId ${i} is carried by more than one person") (
          lib.unique (builtins.filter (i: lib.count (x: x == i) ids > 1) ids)
        )
      )
    );

  errors = acrossErrors ++ lib.concatMap (r: r.errors) read;
in
{
  options.bnox.identity = {
    packet = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "bnox_id's config packet (JSON), read at evaluation (level 1; bnox D031).";
    };
    packets = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          packet = lib.mkOption { type = lib.types.path; description = "The registry's packet (JSON)."; };
          suffix = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "null for the default registry; else its actors act as <name>~<suffix>."; };
        };
      });
      default = [ ];
      description = "v0.10.0 (D082): one packet per registry; each bnox-id install gets the packet of its own suffix.";
    };
    readers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Things granted the packet (they ask with identityPacket = true; bnox D031).";
    };
    computed = lib.mkOption {
      type = lib.types.anything;
      readOnly = true;
      internal = true;
      default = {
        inherit errors orgIds;
        inherit (merged) modeActors actors persons;
        # the default registry's packet, and every registry's by suffix
        # ("" for the default), for the bnox-id install of that suffix
        packet = let d = lib.findFirst (r: r.suffix == null) null read; in if d == null then null else d.packet;
        packetFiles = builtins.listToAttrs (map (e: lib.nameValuePair (if e.suffix == null then "" else e.suffix) e.packet) packetList);
      };
      description = "The packet as bnox reads it (for ./default.nix and tests).";
    };
  };

  config = {
    assertions =
      map (m: {
        assertion = false;
        message = m;
      }) errors
      # D031: a grant without an ask is refused
      ++ map (t: {
        assertion = false;
        message = "bnox: bnox.identity.readers names \"${t}\", which is no enabled thing asking for the packet (identityPacket = true)";
      }) (builtins.filter (t: !((config.bnox.things.${t} or { enable = false; }).enable && config.bnox.things.${t}.identityPacket)) cfg.readers);
    # D031: an ask without a grant is warned and gets nothing
    warnings = map (t: "bnox: thing \"${t}\" asks for the identity packet; the host does not grant it (bnox.identity.readers)") (
      builtins.filter (t: !(builtins.elem t cfg.readers)) (
        builtins.attrNames (lib.filterAttrs (_: t: t.enable && t.identityPacket) config.bnox.things)
      )
    );
  };
}
