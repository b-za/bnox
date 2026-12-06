# bnox v0.4.0 — the broker (bnox D008; bnox-bg D634–D637, its spec SP58).
#
# Subjects follow one grammar:
#     <root>.<kind>.<actor>.<org>.<owner>.<split>.<rest…>
#   kind   command | event | record (stored) | request | inbox (never stored)
#   actor  on whose behalf the message exists (thing, agent, person, host)
#   org    the organisation, "-" for none
#   owner  the thing whose space it is, or "host"
#   split  the owner's stream within a kind
#
# A cell is a subject pattern written without the root:
#     <kind>.<actor>.<org>.<owner>.<split>[.<rest…>]
# An owner's config (a thing's `.bnox` `space`, the host's `bnox.nats.host`)
# may only name cells in its own space; anything else is refused at
# evaluation. An offer's cells carry {actor} and {org} in those slots; the
# host's grant fills them, so an actor only ever acts as itself.
#
# v0.6.0 (bnox D012 item 6): the legacy path is gone; every NATS thing
# declares a space.
#
# Runtime: bnox-nats-keygen (one seed per identity, never regenerated,
# kept in /var/lib/bnox/nats) → bnox-nats-auth (auth.json from the computed
# permissions, checked, nats restarted on change) → nats → bnox-nats-streams.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.bnox.nats;
  root = cfg.root;
  hardening = import ../things/hardening.nix { inherit lib; };

  stateDir = "/var/lib/bnox/nats";
  seedPath = id: "${stateDir}/${id}.seed";
  natscli = pkgs.natscli;
  nkeyPy = ./nkey.py;
  keygenPy = pkgs.python3.withPackages (ps: [ ps.cryptography ]);
  natsEnabled = config.services.nats.enable;

  kinds = [
    "command"
    "event"
    "record"
    "request"
  ];
  storedKinds = [
    "command"
    "event"
    "record"
  ];
  actorTypes = [
    "thing"
    "agent"
    "person"
    "host"
  ];
  # v0.6.0: the host register holds host services only; persons and modes
  # come from bnox_id's packet, agents are things (D025, D033)
  hostActorTypes = [ "host" ];

  # ---- subject patterns --------------------------------------------------
  # covers b a: does pattern b match every subject pattern a matches?
  covers =
    b: a:
    let
      go =
        bs: as:
        if bs == [ ] then
          as == [ ]
        else
          let
            bh = builtins.head bs;
          in
          if bh == ">" then
            as != [ ]
          else if as == [ ] then
            false
          else
            let
              ah = builtins.head as;
            in
            if ah == ">" then
              false
            else if bh == "*" then
              go (builtins.tail bs) (builtins.tail as)
            else if ah == "*" then
              false
            else
              bh == ah && go (builtins.tail bs) (builtins.tail as);
    in
    go (lib.splitString "." b) (lib.splitString "." a);

  abs = c: "${root}.${c}";
  isWild = t: t == "*" || t == ">";

  # ---- owners ------------------------------------------------------------
  enabledThingsList = lib.mapAttrsToList (n: t: t // { name = n; }) (
    lib.filterAttrs (_: t: t.enable) config.bnox.things
  );
  natsThings = builtins.filter (t: t.hardening.network.nats) enabledThingsList;
  # things on the grammar: their manifest declares a space
  grammarThings = builtins.filter (t: t.space != null) natsThings;

  # every owner's config: the host's and each grammar thing's
  owners = {
    host = cfg.host;
  }
  // builtins.listToAttrs (map (t: lib.nameValuePair t.name t.space) grammarThings);

  # cell errors for an owner's cell; offer = true also wants {actor} and {org}
  cellErrors =
    owner: where: offer: c:
    let
      sp = owners.${owner};
      toks = lib.splitString "." c;
      n = builtins.length toks;
      at = i: builtins.elemAt toks i;
      kind = at 0;
      split = at 4;
      say = m: "bnox: ${where}: cell \"${c}\" ${m}";
    in
    if n < 5 then
      [ (say "is not <kind>.<actor>.<org>.<owner>.<split>[.<rest…>]") ]
    else if lib.any (i: at i == ">") [ 0 1 2 3 4 ] then
      [ (say "has \">\" before its rest") ]
    else if !(builtins.elem kind kinds) then
      [ (say "has kind \"${kind}\" (kinds: ${lib.concatStringsSep ", " kinds}; inboxes are derived)") ]
    else if at 3 != owner then
      [ (say "is outside ${owner}'s space (owner \"${at 3}\"): refused") ]
    else if builtins.elem kind storedKinds && (isWild split || !((sp.splits.${kind} or { }) ? ${split})) then
      [ (say "names split \"${split}\", which ${owner} does not declare under ${kind}") ]
    else if offer && (at 1 != "{actor}" || at 2 != "{org}") then
      [ (say "is an offer cell without {actor} and {org} in the actor and org slots") ]
    else if !offer && (lib.hasInfix "{actor}" c || lib.hasInfix "{org}" c) then
      [ (say "uses {actor} or {org} outside an offer") ]
    else
      [ ];

  cellsErrors =
    owner: where: offer: cells:
    lib.concatMap (cellErrors owner "${where} publish" offer) cells.publish
    ++ lib.concatMap (cellErrors owner "${where} subscribe" offer) cells.subscribe;

  ownerErrors = lib.concatLists (
    lib.mapAttrsToList (
      owner: sp:
      let
        who = if owner == "host" then "host space" else "thing \"${owner}\"";
      in
      cellsErrors owner "${who} own" false sp.own
      ++ lib.concatLists (
        lib.mapAttrsToList (o: cells: cellsErrors owner "${who} offer \"${o}\"" true cells) sp.offers
      )
      ++ lib.concatMap (
        kind:
        lib.optional (!(builtins.elem kind storedKinds))
          "bnox: ${who} declares splits under \"${kind}\": only ${lib.concatStringsSep ", " storedKinds} have streams"
      ) (builtins.attrNames sp.splits)
      ++ lib.concatLists (
        lib.mapAttrsToList (
          kind: splits:
          map (s: "bnox: ${who} split \"${kind}.${s}\" is not a plain token") (
            builtins.filter (s: s == "" || lib.hasInfix "." s || isWild s) (builtins.attrNames splits)
          )
        ) sp.splits
      )
    ) owners
  );

  # ---- streams: one per (kind, owner, split) -----------------------------
  streams = lib.concatLists (
    lib.mapAttrsToList (
      owner: sp:
      lib.concatLists (
        lib.mapAttrsToList (
          kind: splits:
          lib.mapAttrsToList (split: s: {
            name = "${owner}-${kind}-${split}";
            inherit owner kind split;
            subjects = [
              (abs "${kind}.*.*.${owner}.${split}")
              (abs "${kind}.*.*.${owner}.${split}.>")
            ];
            inherit (s) maxAgeDays maxBytes;
          }) (lib.filterAttrs (_: s: s.stored) splits)
        ) sp.splits
      )
    ) owners
  );
  streamOf = owner: kind: split: "${owner}-${kind}-${split}";

  # JetStream cells to consume one stream with durable pull consumers
  consumeCells = s: [
    "$JS.API.INFO"
    "$JS.API.STREAM.INFO.${s}"
    "$JS.API.CONSUMER.CREATE.${s}"
    "$JS.API.CONSUMER.CREATE.${s}.>"
    "$JS.API.CONSUMER.DURABLE.CREATE.${s}.>"
    "$JS.API.CONSUMER.INFO.${s}.>"
    "$JS.API.CONSUMER.DELETE.${s}.>"
    "$JS.API.CONSUMER.MSG.NEXT.${s}.>"
    "$JS.ACK.${s}.>"
  ];
  contractsCells = [
    "$JS.API.INFO"
    "$JS.API.STREAM.INFO.KV_${cfg.contractsBucket}"
    "$JS.API.DIRECT.GET.KV_${cfg.contractsBucket}.>"
  ];

  # ---- actors -----------------------------------------------------------
  # the actors bnox registers itself: grammar things, their separate parts
  # (modules/things/parts.nix fills bnox.nats.partActors), the services
  thingActors = builtins.listToAttrs (
    map (
      t:
      lib.nameValuePair t.name {
        type = t.actorType; # v0.6.0 (D033): thing | agent
        readers = t.name;
        owner = t.name;
        own = t.space.own;
        consume = map (s: s.name) (builtins.filter (s: s.owner == t.name) streams);
      }
    ) grammarThings
  );

  # each pinned thing's build unit publishes its deploy events in the host
  # space (the unpinned pipeline's host.deploy.* went in v0.6.0)
  deployActors = builtins.listToAttrs (
    map (
      t:
      lib.nameValuePair "bnox-deploy-${t.name}" {
        type = "host";
        readers = null; # the build unit runs as root
        owner = "host";
        own = {
          publish = [ "event.bnox-deploy-${t.name}.-.host.deploy.${t.name}.>" ];
          subscribe = [ ];
        };
        consume = [ ];
      }
    ) enabledThingsList
  );

  serviceActors = {
    # platform work only (streams, buckets): never ">" (bnox-bg D637)
    ops = {
      type = "host";
      readers = null;
      owner = "host";
      own = {
        publish = [ ];
        subscribe = [ ];
      };
      consume = [ ];
      extra = {
        publish = [ "$JS.API.>" ];
        subscribe = [ ];
      };
    };
  }
  // deployActors;

  hostActors = lib.mapAttrs (
    n: a:
    a
    // {
      owner = "host";
    }
  ) cfg.actors;

  # ---- persons and modes (bnox_id's packet; D025, D028) ------------------
  idc = config.bnox.identity.computed;
  hostUsers = builtins.attrNames (config.bnox.users or { });
  personActors =
    builtins.listToAttrs (
      map (
        p:
        lib.nameValuePair p {
          type = "person";
          # a person's shell sends as them (D038): the seed is theirs to read
          readers = if builtins.elem p hostUsers then p else null;
          owner = "host";
          own = { publish = [ ]; subscribe = [ ]; };
          consume = [ ];
        }
      ) idc.persons
    )
    // lib.mapAttrs (
      n: a:
      {
        type = "person";
        readers = if a.mode.heldBy == [ ] && builtins.elem a.mode.person hostUsers then a.mode.person else null;
        owner = "host";
        own = { publish = [ ]; subscribe = [ ]; };
        consume = [ ];
        inherit (a) mode;
      }
    ) idc.modeActors;

  # every grammar actor: name -> { type readers owner own consume extra }
  actors =
    serviceActors
    // thingActors
    // cfg.partActors
    // hostActors
    // personActors;

  # an actor's orgs from the packet (D025); a part without its own entry
  # takes its thing's (D032); a mode its own
  orgsOf =
    n:
    if idc.modeActors ? ${n} then
      idc.modeActors.${n}.orgs
    else if idc.actors ? ${n} then
      idc.actors.${n}.orgs
    else if cfg.partActors ? ${n} then
      (idc.actors.${cfg.partActors.${n}.thing} or { orgs = [ ]; }).orgs
    else
      [ ];

  # ---- grants -----------------------------------------------------------
  # a grant's orgs: "own", or a list in which "*" means the same (D025)
  grantOrgs =
    actor: g:
    let
      os = if g.orgs == "own" then [ "*" ] else g.orgs;
      expanded = lib.unique (lib.concatMap (o: if o == "*" then orgsOf actor else [ o ]) os);
    in
    if expanded == [ ] then [ "-" ] else expanded;
  grantName = g: "${g.owner}.${g.offer}";

  grantCells =
    actor: g:
    let
      sp = owners.${g.owner} or null;
      offer = if sp == null then null else sp.offers.${g.offer} or null;
      fill = org: c: builtins.replaceStrings [ "{actor}" "{org}" ] [ actor org ] c;
      orgs = g.filledOrgs or (grantOrgs actor g);
    in
    if offer == null then
      {
        publish = [ ];
        subscribe = [ ];
      }
    else
      {
        publish = lib.concatMap (org: map (c: abs (fill org c)) offer.publish) orgs;
        subscribe = lib.concatMap (org: map (c: abs (fill org c)) offer.subscribe) orgs;
      };

  # a mode's grants are its person's, named in the packet and filled for the
  # mode's orgs (D028); host config grants base actors only
  grantsOf =
    actor:
    if actors ? ${actor} && actors.${actor} ? mode then
      let
        m = actors.${actor}.mode;
        base = cfg.grants.${m.person} or [ ];
      in
      lib.concatMap (
        name:
        map (g: g // { filledOrgs = orgsOf actor; }) (builtins.filter (g: grantName g == name) base)
      ) m.grants
    else
      cfg.grants.${actor} or [ ];

  grantErrors = lib.concatLists (
    lib.mapAttrsToList (
      actor: gs:
      lib.optional (!(actors ? ${actor}))
        "bnox: grants name \"${actor}\", which is no registered actor"
      ++ lib.concatMap (
        g:
        if !(owners ? ${g.owner}) then
          [ "bnox: grant to \"${actor}\" names owner \"${g.owner}\", which has no space" ]
        else if !(owners.${g.owner}.offers ? ${g.offer}) then
          [
            "bnox: grant to \"${actor}\" names offer \"${g.offer}\" of ${g.owner}, which offers ${builtins.toJSON (builtins.attrNames owners.${g.owner}.offers)}"
          ]
        else
          let
            listed = if g.orgs == "own" then [ ] else builtins.filter (o: o != "*" && o != "-") g.orgs;
            mine = orgsOf actor;
          in
          map (o: "bnox: grant to \"${actor}\" on ${grantName g}: org \"${o}\" is not in the identity packet") (
            builtins.filter (o: !(builtins.elem o idc.orgIds)) listed
          )
          ++ map (o: "bnox: grant to \"${actor}\" on ${grantName g}: ${actor} does not act in org \"${o}\" (bnox D025)") (
            builtins.filter (o: builtins.elem o idc.orgIds && !(builtins.elem o mine)) listed
          )
          ++ lib.optional ((g.orgs == "own" || builtins.elem "*" g.orgs) && mine == [ ])
            "bnox: grant to \"${actor}\" on ${grantName g}: \"own\"/\"*\" but ${actor} has no orgs in the identity packet"
      ) gs
      # one grant per offer per actor (D028: the grant's name is <owner>.<offer>)
      ++ map (n: "bnox: \"${actor}\" is granted ${n} twice: merge the orgs into one grant (bnox D028)") (
        let ns = map grantName gs; in lib.unique (builtins.filter (n: lib.count (x: x == n) ns > 1) ns)
      )
      ++ lib.optional (idc.modeActors ? ${actor})
        "bnox: grants name the mode \"${actor}\": host config grants base actors only; a mode names its grants in the identity packet (bnox D028)"
    ) cfg.grants
  );

  # ---- the packet against the register (D018, D025, D028, D032) ----------
  registered = n: if actors ? ${n} then actors.${n}.type else null;
  packetErrors =
    # a packet entry of type thing, agent or host matches an actor bnox
    # registers with that type
    lib.concatLists (
      lib.mapAttrsToList (
        n: a:
        lib.optional (a.type != "person" && registered n == null)
          "bnox: the identity packet names ${a.type} \"${n}\", which this host does not register"
        ++ lib.optional (a.type != "person" && registered n != null && registered n != a.type)
          "bnox: the identity packet types \"${n}\" as ${a.type}; bnox registers it as ${registered n}"
        ++ lib.optional (a.type == "person" && (serviceActors // thingActors // cfg.partActors // hostActors) ? ${n})
          "bnox: the identity packet's person \"${n}\" has the name of an actor bnox registers"
      ) idc.actors
    )
    # every thing and agent needs an entry (D025); a part may inherit its
    # thing's, unless it is an agent (D032)
    ++ map (n: "bnox: ${thingActors.${n}.type} \"${n}\" has no entry in the identity packet, so no orgs (bnox D025)") (
      builtins.filter (n: !(idc.actors ? ${n})) (builtins.attrNames thingActors)
    )
    ++ map (n: "bnox: agent part \"${n}\" has no entry in the identity packet (bnox D032)") (
      builtins.filter (n: cfg.partActors.${n}.type == "agent" && !(idc.actors ? ${n})) (builtins.attrNames cfg.partActors)
    )
    ++ lib.concatMap (
      n:
      let
        thingOrgs = (idc.actors.${cfg.partActors.${n}.thing} or { orgs = [ ]; }).orgs;
      in
      map (o: "bnox: part \"${n}\" acts in org \"${o}\", which its thing does not (bnox D032)") (
        builtins.filter (o: !(builtins.elem o thingOrgs)) (idc.actors.${n}.orgs or [ ])
      )
    ) (builtins.filter (n: idc.actors ? ${n}) (builtins.attrNames cfg.partActors))
    # modes: grants held by the base actor, covered cell by cell (D028);
    # heldBy names a registered thing or agent (D018)
    ++ lib.concatLists (
      lib.mapAttrsToList (
        n: a:
        let
          m = a.mode;
          baseNames = map grantName (cfg.grants.${m.person} or [ ]);
          base = identities.${m.person} or { publish = [ ]; subscribe = [ ]; };
          # the mode's grants filled as its person (the actor slot aside),
          # for its own orgs, must be covered by the person's cells
          uncovered = dir: builtins.filter (c: !(lib.any (b: covers b c) base.${dir})) (
            lib.concatMap (g: g.${dir}) (map (grantCells m.person) (grantsOf n))
          );
        in
        map (g: "bnox: mode \"${n}\" names grant ${g}, which ${m.person} does not hold (bnox D028)") (
          builtins.filter (g: !(builtins.elem g baseNames)) m.grants
        )
        ++ map (c: "bnox: mode \"${n}\" reaches beyond ${m.person}: ${c} (bnox D028)") (uncovered "publish" ++ uncovered "subscribe")
        ++ map (h: "bnox: mode \"${n}\" may be held by \"${h}\", which is no registered thing or agent (bnox D018)") (
          builtins.filter (h: !(builtins.elem (registered h) [ "thing" "agent" ])) m.heldBy
        )
      ) idc.modeActors
    );

  # ---- identities -------------------------------------------------------
  grammarIdentity =
    name: a:
    let
      gs = map (grantCells name) (grantsOf name);
      extra =
        a.extra or {
          publish = [ ];
          subscribe = [ ];
        };
    in
    {
      inherit (a) readers;
      path = "grammar";
      inbox = "${root}.inbox.${name}";
      publish = lib.unique (
        map abs a.own.publish
        ++ lib.concatMap consumeCells a.consume
        ++ lib.optionals (a.type != "host" || a.contracts or false) contractsCells
        ++ lib.concatMap (g: g.publish) gs
        ++ extra.publish
      );
      subscribe = lib.unique (
        [ (abs "inbox.${name}.>") ] ++ map abs a.own.subscribe ++ lib.concatMap (g: g.subscribe) gs ++ extra.subscribe
      );
      publishDeny = [ ];
      # answer a request on its reply subject, whoever's inbox it is
      allowResponses = true;
    };

  identities = lib.mapAttrs grammarIdentity actors;

  # ---- register checks --------------------------------------------------
  actorErrors =
    lib.concatLists (
      lib.mapAttrsToList (
        n: a:
        lib.optional (!(builtins.elem a.type actorTypes)) "bnox: actor \"${n}\" has type \"${a.type}\""
        ++ lib.optional (n == "" || lib.hasInfix "." n || isWild n) "bnox: actor name \"${n}\" is not a plain token"
        ++ lib.optional (n == "host" || n == "-") "bnox: actor name \"${n}\" is reserved"
      ) actors
    )
    # one flat namespace: a host-registered actor may not reuse bnox's names
    ++ map (n: "bnox: actor \"${n}\" is registered by the host and by bnox (thing, part or service)") (
      builtins.filter (n: (serviceActors // thingActors // cfg.partActors) ? ${n}) (builtins.attrNames cfg.actors)
    )
    ++ map (n: "bnox: part actor \"${n}\" collides with a thing of the same name") (
      builtins.filter (n: thingActors ? ${n}) (builtins.attrNames cfg.partActors)
    )
    # a separate part's own cells: in its thing's space
    ++ lib.concatLists (
      lib.mapAttrsToList (
        n: a:
        if owners ? ${a.owner} then
          cellsErrors a.owner "part actor \"${n}\" own" false a.own
        else
          lib.optional (a.own.publish != [ ] || a.own.subscribe != [ ])
            "bnox: part actor \"${n}\" names cells, but its thing ${a.owner} declares no space"
      ) cfg.partActors
    )
    # a host actor's own cells: in the host space
    ++ lib.concatLists (lib.mapAttrsToList (n: a: cellsErrors "host" "host actor \"${n}\" own" false a.own) cfg.actors)
    ++ lib.concatLists (
      lib.mapAttrsToList (
        n: a:
        map (s: "bnox: host actor \"${n}\" consumes \"${s}\", which is no host stream") (
          builtins.filter (s: !(lib.any (st: st.name == s && st.owner == "host") streams)) a.consume
        )
      ) cfg.actors
    )
    # v0.6.0: a NATS thing declares a space (the legacy path is gone)
    ++ map (t: "bnox: thing \"${t.name}\" uses NATS but declares no space in its .bnox") (
      builtins.filter (t: t.space == null) natsThings
    );

  errors = ownerErrors ++ grantErrors ++ actorErrors ++ packetErrors;

  permissionsJson = pkgs.writeText "bnox-nats-permissions.json" (
    builtins.toJSON (
      lib.mapAttrs (_: i: {
        inherit (i) publish subscribe publishDeny allowResponses;
      }) identities
    )
  );

  # ---- streams' config ---------------------------------------------------
  # complete and explicit (G8): natscli applies no defaults for absent fields
  streamConfig =
    s:
    pkgs.writeText "${s.name}.json" (
      builtins.toJSON {
        inherit (s) name subjects;
        retention = "limits";
        max_consumers = -1;
        max_msgs_per_subject = -1;
        max_msgs = -1;
        max_bytes = if s.maxBytes == null then -1 else s.maxBytes;
        max_age =
          let
            cap = cfg.streamMaxAgeDaysCap;
            days = if cap == null || cap == 0 then s.maxAgeDays else if s.maxAgeDays == 0 || s.maxAgeDays > cap then cap else s.maxAgeDays;
          in
          days * 24 * 60 * 60 * 1000 * 1000 * 1000;
        max_msg_size = -1;
        storage = "file";
        discard = if s.maxBytes == null then "old" else "new";
        num_replicas = 1;
        duplicate_window = 2 * 60 * 1000 * 1000 * 1000;
      }
    );

  settingsFile = (pkgs.formats.json { }).generate "nats-settings.json" config.services.nats.settings;

  # ---- bnox-validate (bnox-bg D637 point 2) ------------------------------
  # Every allow pattern becomes one concrete probe subject (wildcards → the
  # token _bnox_validate_). Each identity is probed for refusal on every
  # probe it is not allowed, and for acceptance on its grammar cells that no
  # stream stores (request, unstored splits). Infrastructure subjects
  # ($JS.*, inboxes) are not probed.
  probeToken = "_bnox_validate_";
  concretize =
    p: lib.concatStringsSep "." (map (t: if isWild t then probeToken else t) (lib.splitString "." p));
  isInfra =
    p:
    lib.hasPrefix "$" p || lib.hasPrefix "${root}.inbox." p || p == ">";
  probes = lib.unique (
    map concretize (
      builtins.filter (p: !(isInfra p)) (lib.concatMap (i: i.publish) (builtins.attrValues identities))
    )
  );
  stored = subj: lib.any (s: lib.any (p: covers p subj) s.subjects) streams;
  # a grammar subject: <root>.<kind>.… (bnox's own extras, such as ops'
  # $JS.API.>, get refusal probes only)
  onGrammar = subj: builtins.elem (builtins.elemAt (lib.splitString "." subj ++ [ "" "" ]) 1) kinds && lib.hasPrefix "${root}." subj;
  allowed = i: subj: lib.any (a: covers a subj) i.publish && !(lib.any (d: covers d subj) i.publishDeny);
  checks = lib.mapAttrs (
    _: i:
    builtins.filter (c: c != null) (
      map (
        subject:
        if !(allowed i subject) then
          {
            inherit subject;
            expect = "reject";
          }
        else if onGrammar subject && !(stored subject) then
          {
            inherit subject;
            expect = "accept";
          }
        else
          null
      ) probes
    )
  ) identities;
  checksJson = pkgs.writeText "bnox-validate-checks.json" (builtins.toJSON checks);

  prober = pkgs.buildGoModule {
    pname = "bnox-nats-probe";
    version = "0.4.0";
    src = ../../pkgs/bnox-nats-probe;
    vendorHash = "sha256-nA1CVJflkPFIj2eZY/wjmDP+AN0yqXJPM+zmQmw/BqM=";
  };

  validate = pkgs.writeShellApplication {
    name = "bnox-validate";
    runtimeInputs = [ prober ];
    text = ''
      if [ "$(id -u)" != 0 ]; then echo "bnox-validate: run as root (reads the NATS seeds)" >&2; exit 2; fi
      export NATS_URL=nats://127.0.0.1:4222
      echo "== ${toString (builtins.length (builtins.attrNames identities))} identities × ${toString (builtins.length probes)} probes"
      exec nats-probe ${checksJson} ${stateDir}
    '';
  };

  cellsModule = {
    options = {
      publish = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
      };
      subscribe = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
      };
    };
  };

  splitModule = {
    options = {
      stored = lib.mkOption {
        type = lib.types.bool;
        default = true;
      };
      maxAgeDays = lib.mkOption {
        type = lib.types.int;
        default = 7;
        description = "0 = kept forever.";
      };
      maxBytes = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = null;
        description = "A cap; at the cap new writes are refused (nothing dropped).";
      };
    };
  };

  spaceModule = {
    options = {
      splits = lib.mkOption {
        type = lib.types.attrsOf (lib.types.attrsOf (lib.types.submodule splitModule));
        default = { };
        description = "splits.<kind>.<split>: the owner's streams (stored kinds only).";
      };
      own = lib.mkOption {
        type = lib.types.submodule cellsModule;
        default = { };
        description = "Cells the owner's own identity uses, in its space.";
      };
      offers = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule cellsModule);
        default = { };
        description = "Named sets of cells others may be granted; {actor} and {org} in their slots.";
      };
    };
  };

  actorModule = {
    options = {
      type = lib.mkOption { type = lib.types.enum hostActorTypes; default = "host"; };
      readers = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Group allowed to read the seed (0440 root:<group>); null = root only.";
      };
      own = lib.mkOption {
        type = lib.types.submodule cellsModule;
        default = { };
        description = "A host actor's cells in the host space.";
      };
      consume = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Host streams (host-<kind>-<split>) this actor consumes.";
      };
      contracts = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "A host actor reads the contracts bucket (things, agents and people always do).";
      };
    };
  };

  grantModule = {
    options = {
      owner = lib.mkOption { type = lib.types.str; };
      offer = lib.mkOption { type = lib.types.str; };
      orgs = lib.mkOption {
        type = lib.types.either (lib.types.enum [ "own" ]) (lib.types.listOf lib.types.str);
        default = [ "-" ];
        description = "Orgs filled into the org slot, from the grantee's packet orgs; \"own\" or \"*\": all of them (bnox D025).";
      };
    };
  };

  natsThingSlots = builtins.filter (t: identities ? ${t.name}) natsThings;
in
{
  imports = [ ./identity.nix ];

  options.bnox.nats = {
    root = lib.mkOption {
      type = lib.types.str;
      default = "bnox";
      description = "The subject root (bnox-bg: agenthub).";
    };
    contractsBucket = lib.mkOption {
      type = lib.types.str;
      default = "${root}-contracts";
    };
    host = lib.mkOption {
      type = lib.types.submodule spaceModule;
      default = { };
      description = "The host space: its streams, its offers.";
    };
    actors = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule actorModule);
      default = { };
      description = "The host's actor register: agents, people, host services.";
    };
    partActors = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
      internal = true;
      description = "Separate parts' actors (set by modules/things/parts.nix).";
    };
    grants = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf (lib.types.submodule grantModule));
      default = { };
      description = "grants.<actor> = [ { owner; offer; orgs; } ].";
    };
    streamMaxAgeDaysCap = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      description = "The host's cap on any stream's age (days, 0 = none).";
    };
    computed = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      readOnly = true;
      internal = true;
      description = "identities, streams and errors, for tests.";
    };
  };

  options.bnox.things = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options.space = lib.mkOption {
          type = lib.types.nullOr (lib.types.submodule spaceModule);
          default = null;
          description = "From .bnox `space`: the thing's streams, own cells and offers (bnox D008).";
        };
      }
    );
  };

  config = lib.mkMerge [
    {
      bnox.nats.computed = {
        inherit identities streams errors checks;
      };
    }
    (lib.mkIf natsEnabled {
      assertions = map (m: {
        assertion = false;
        message = m;
      }) errors;

      services.nats.settings.host = lib.mkDefault "127.0.0.1";

      environment.systemPackages = [ validate ];

      # host config default: the deploy events' split
      bnox.nats.host.splits.event.deploy = lib.mkDefault { maxAgeDays = 30; };

      systemd.services = {
        nats = {
          after = [ "bnox-nats-auth.service" ];
          requires = [ "bnox-nats-auth.service" ];
          serviceConfig.ExecStart = lib.mkForce "${pkgs.nats-server}/bin/nats-server -c ${stateDir}/nats.conf";
        };

        bnox-nats-keygen = {
          description = "bnox: NATS nkey per identity (generated once, never regenerated) + nats_seed slots";
          wantedBy = [ "multi-user.target" ];
          after = [ "systemd-tmpfiles-setup.service" ];
          path = [
            keygenPy
            pkgs.coreutils
            pkgs.diffutils
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            StateDirectory = "bnox/nats";
          }
          // (hardening.bundle {
            writablePaths = [
              stateDir
              "/var/lib/bnox/secrets"
            ];
          })
          // {
            # chown seeds to reader groups; traverse thing-owned 0750 slot dirs
            CapabilityBoundingSet = "CAP_CHOWN CAP_DAC_OVERRIDE";
          };
          script = ''
            set -euo pipefail
            umask 077
            for id in ${lib.concatStringsSep " " (builtins.attrNames identities)}; do
              if [ ! -f "${stateDir}/$id.seed" ]; then
                python3 ${nkeyPy} | head -n1 > "${stateDir}/$id.seed.tmp"
                mv "${stateDir}/$id.seed.tmp" "${stateDir}/$id.seed"
                echo "generated nkey for $id"
              fi
              chown root:root "${stateDir}/$id.seed"
              chmod 0600 "${stateDir}/$id.seed"
              python3 ${nkeyPy} "${stateDir}/$id.seed" > "${stateDir}/$id.pub.tmp"
              mv "${stateDir}/$id.pub.tmp" "${stateDir}/$id.pub"
              chmod 0644 "${stateDir}/$id.pub"
            done
            ${lib.concatStringsSep "\n" (
              lib.mapAttrsToList (id: i: ''
                chown root:${i.readers} "${seedPath id}"
                chmod 0440 "${seedPath id}"
              '') (lib.filterAttrs (_: i: i.readers != null) identities)
            )}
            # the implied nats_seed slots (D-016): written only on change, so a
            # slot's path unit does not restart things on every boot
            slot() { # identity slot-file
              tmp=$(mktemp)
              printf 'NATS_SEED=%s\n' "$(cat ${stateDir}/$1.seed)" > "$tmp"
              if ! cmp -s "$tmp" "$2"; then
                install -m 0600 -o root -g root "$tmp" "$2"
                echo "wrote $2"
              fi
              rm -f "$tmp"
            }
            ${lib.concatMapStringsSep "\n" (
              t: "slot ${t.name} /var/lib/bnox/secrets/${t.name}/nats_seed"
            ) natsThingSlots}
            ${lib.concatStringsSep "\n" (
              lib.mapAttrsToList (n: a: "slot ${n} /var/lib/bnox/secrets/${a.thing}/nats_seed_${n}") cfg.partActors
            )}
          '';
        };

        bnox-nats-auth = {
          description = "bnox: assemble NATS authorization (computed permissions + runtime nkeys)";
          wantedBy = [ "multi-user.target" ];
          requires = [ "bnox-nats-keygen.service" ];
          after = [ "bnox-nats-keygen.service" ];
          restartTriggers = [
            permissionsJson
            settingsFile
          ];
          path = [
            keygenPy
            pkgs.jq
            pkgs.coreutils
            pkgs.systemd
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            StateDirectory = "bnox/nats";
          }
          // (hardening.bundle { writablePaths = [ stateDir ]; })
          // {
            # systemctl try-restart talks to pid 1 over a unix socket
            RestrictAddressFamilies = "AF_INET AF_INET6 AF_UNIX";
            CapabilityBoundingSet = "CAP_CHOWN";
          };
          script = ''
            set -euo pipefail
            dir=${stateDir}
            jqargs=()
            for id in $(jq -r 'keys[]' ${permissionsJson}); do
              jqargs+=(--arg "$id" "$(python3 ${nkeyPy} "$dir/$id.seed")")
            done
            jq -n "''${jqargs[@]}" --slurpfile perms ${permissionsJson} '
              {authorization: {users: [ ($perms[0] | to_entries[])
                | {nkey: $ARGS.named[.key],
                   permissions: ({publish: ({allow: .value.publish}
                                           + (if (.value.publishDeny | length) > 0 then {deny: .value.publishDeny} else {} end)),
                                 subscribe: {allow: .value.subscribe}}
                                + (if .value.allowResponses then {allow_responses: true} else {} end))} ]}}
            ' > "$dir/auth.json.new"
            chown root:nats "$dir/auth.json.new"
            chmod 0640 "$dir/auth.json.new"

            ln -sfn "${settingsFile}" "$dir/settings.json"
            printf 'include "settings.json"\ninclude "auth.json"\n' > "$dir/nats.conf"
            chmod 0644 "$dir/nats.conf"

            # validate the full config with the new auth before it can reach a restart (G9)
            printf 'include "settings.json"\ninclude "auth.json.new"\n' > "$dir/nats.conf.check"
            ${pkgs.nats-server}/bin/nats-server -c "$dir/nats.conf.check" -t
            rm -f "$dir/nats.conf.check"
            mv "$dir/auth.json.new" "$dir/auth.json"

            # restart nats iff auth or settings changed since the last applied state
            # (a rebuild may report this restart as a failed unit — G59)
            newstate="settings=$(readlink "$dir/settings.json") auth=$(sha256sum "$dir/auth.json" | cut -d' ' -f1)"
            oldstate=$(cat "$dir/.applied" 2>/dev/null || true)
            if [ "$newstate" != "$oldstate" ]; then
              echo "auth state changed, restarting nats"
              systemctl try-restart nats.service
              printf '%s' "$newstate" > "$dir/.applied"
            fi
          '';
        };

        bnox-nats-streams = lib.mkIf (config.services.nats.jetstream && streams != [ ]) {
          description = "bnox: one JetStream stream per (kind, owner, split)";
          wantedBy = [ "multi-user.target" ];
          after = [ "nats.service" ];
          requires = [ "nats.service" ];
          restartTriggers = map streamConfig streams;
          environment.NATS_NKEY = seedPath "ops";
          path = [ natscli ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          }
          // (hardening.bundle {
            writablePaths = [ ];
            ipAddressAllow = [ "127.0.0.1" ];
          });
          script = ''
            set -uo pipefail
            ensure() {
              for _ in $(seq 1 15); do
                if nats --inbox-prefix ${identities.ops.inbox} stream info "$1" >/dev/null 2>&1; then
                  nats --inbox-prefix ${identities.ops.inbox} stream update "$1" --config "$2" --force >/dev/null 2>&1 && return 0
                elif nats --inbox-prefix ${identities.ops.inbox} stream add "$1" --config "$2" --defaults >/dev/null 2>&1; then
                  echo "created stream $1"
                  return 0
                fi
                sleep 1
              done
              echo "stream $1 could not be created/updated" >&2
              return 1
            }
            rc=0
            ${lib.concatMapStringsSep "\n" (s: "ensure ${s.name} ${streamConfig s} || rc=1") streams}
            exit $rc
          '';
        };
      };
    })
  ];
}
