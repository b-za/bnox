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
  # v0.10.0 (D082, J021): a further install acts as <installOf>~<suffix>,
  # serves its `orgs`, and owns nothing: the space is its default's
  installThings = builtins.filter (t: t.installOf != null) grammarThings;
  defaultThings = builtins.filter (t: t.installOf == null) grammarThings;
  actorOfThing = t: if t.installOf == null then t.name else "${t.installOf}~${t.suffix}";
  installActors = builtins.listToAttrs (map (t: lib.nameValuePair (actorOfThing t) t) installThings);
  installsOf = plain: builtins.filter (t: t.installOf == plain) installThings;
  takenOrgs = plain: lib.concatMap (t: t.orgs) (installsOf plain);
  # the thing an actor is an install of (itself for every other actor)
  plainOf = a: if installActors ? ${a} then installActors.${a}.installOf else a;
  # the actor of the install a unit belongs to: a part's thing's, not the part's
  baseActor = thing: actor: let t = lib.findFirst (x: x.name == thing) null grammarThings; in if t == null then actor else actorOfThing t;
  # the orgs an install serves: a further install its own; a default
  # install "-" and every org of its thing not given to another
  servedOrgs =
    a:
    if installActors ? ${a} then installActors.${a}.orgs
    else [ "-" ] ++ builtins.filter (o: !(builtins.elem o (takenOrgs a))) (orgsOf a);
  # the orgs whose streams an install reads: the default also the probe org
  streamServed = a: servedOrgs a ++ lib.optional (!(installActors ? ${a})) probeOrg;

  # every owner's config: the host's and each grammar thing's
  owners = {
    host = cfg.host;
  }
  // builtins.listToAttrs (map (t: lib.nameValuePair t.name t.space) defaultThings);

  # cell errors for an owner's cell; offer = true also wants {actor} and
  # {org}; offer = "watch" (D027) lets "*" stand in the actor slot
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
    else if offer == "watch" && (!(builtins.elem (at 1) [ "{actor}" "*" ]) || at 2 != "{org}") then
      [ (say "is a watch offer cell without {actor} or * in the actor slot and {org} in the org slot") ]
    else if offer == true && (at 1 != "{actor}" || at 2 != "{org}") then
      [ (say "is an offer cell without {actor} and {org} in the actor and org slots") ]
    else if offer == false && (lib.hasInfix "{actor}" c || lib.hasInfix "{org}" c) then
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
        lib.mapAttrsToList (
          o: of:
          let
            w = "${who} offer \"${o}\"";
          in
          cellsErrors owner w (if of.watch then "watch" else true) { inherit (of) publish subscribe; }
          # a watch offer is subscribe-only (D027)
          ++ lib.optional (of.watch && of.publish != [ ]) "bnox: ${w} is a watch offer and lists publish cells"
          ++ lib.concatLists (
            lib.mapAttrsToList (
              b: ba:
              lib.optional (!(sp.buckets ? ${b})) "bnox: ${w} names bucket \"${b}\", which ${owner} does not declare"
              ++ lib.optional (of.watch && ba.access == "write") "bnox: ${w} is a watch offer and grants write on bucket \"${b}\""
            ) of.buckets
          )
          # consume names a stored split of the owner's (D014)
          ++ map (c: "bnox: ${w} lets a grantee consume \"${c.split}\", which is no stored split of ${owner}") (
            builtins.filter (c: !(lib.any (st: st.owner == owner && "${st.kind}.${st.split}" == c.split) streams)) (offerConsumes of)
          )
          ++ map (c: "bnox: ${w} lets a grantee consume \"${c.split}\" but subscribes to none of its cells") (
            builtins.filter (c: offerFilter owner of c.split == [ ]) (offerConsumes of)
          )
        ) sp.offers
      )
      ++ lib.concatLists (
        lib.mapAttrsToList (
          b: bk:
          lib.optional (builtins.match "[a-z0-9_]+" b == null) "bnox: ${who} bucket \"${b}\" is not [a-z0-9_]+"
          ++ lib.optional (bk.history < 1 || bk.history > 64) "bnox: ${who} bucket \"${b}\" has history ${toString bk.history} (1–64)"
          ++ lib.optional (bk.ttl != null && parseDuration bk.ttl == null) "bnox: ${who} bucket \"${b}\" has ttl \"${bk.ttl}\" (<n>s|m|h|d)"
        ) sp.buckets
      )
      ++ lib.concatLists (
        lib.mapAttrsToList (
          c: cs:
          lib.optional (!(lib.any (st: st.owner == owner && "${st.kind}.${st.split}" == cs.split) streams))
            "bnox: ${who} consumer \"${c}\" is on \"${cs.split}\", which is no stored split of ${owner}"
          ++ lib.concatMap (cellErrors owner "${who} consumer \"${c}\" filter" false) cs.filter
        ) sp.consumers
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

  # ---- streams ------------------------------------------------------------
  # v0.10.0 (D083, J021): a thing's data belongs to it and an org. Each
  # stored (kind, owner, split) of a thing has one stream per org it serves,
  # "-" included: <owner>-<org>-<kind>-<split> ("none" for "-"), capturing
  # only that org. Its common name stays <owner>-<kind>-<split> (what units
  # are told in BNOX_STREAMS). The host's own streams are not a thing's data
  # and stay one each, capturing every org (org = null).
  orgToken = org: if org == "-" then "none" else org;
  # v0.10.0 (D096): the probe org: no packet can name it ([a-z][a-z0-9]*);
  # things' checks reach a thing there without touching data
  probeOrg = "validate-none";
  # D098 (261218044046-CRXU): a probe stream keeps its newest 1000 probes (no byte cap: a
  # record stream is never capped in bytes, D015); 1 MiB counts as its size
  probeMaxMsgs = 1000;
  streamOrgs = owner: if owner == "host" then [ null ] else lib.unique ([ "-" ] ++ orgsOf owner ++ takenOrgs owner ++ [ probeOrg ]);
  # v0.10.0 (D078, spec 2737 §7): an org's stream may be swapped for
  # another generation: bnox.nats.map.<common>.<org>.generation (0: none)
  generationOf = common: org: ((cfg.map.${common} or { }).${org} or { generation = 0; }).generation;
  streamOf =
    owner: kind: split: org:
    if org == null then "${owner}-${kind}-${split}"
    else
      let g = generationOf "${owner}-${kind}-${split}" org; in
      "${owner}-${orgToken org}-${kind}-${split}${lib.optionalString (g > 0) "-g${toString g}"}";
  streams = lib.concatLists (
    lib.mapAttrsToList (
      owner: sp:
      lib.concatLists (
        lib.mapAttrsToList (
          kind: splits:
          lib.concatLists (
            lib.mapAttrsToList (
              split: s:
              map (org: {
                name = streamOf owner kind split org;
                # the id without its generation: every generation is <base> or <base>-g<n>
                base = if org == null then "${owner}-${kind}-${split}" else "${owner}-${orgToken org}-${kind}-${split}";
                common = "${owner}-${kind}-${split}";
                inherit owner kind split org;
                subjects = [
                  (abs "${kind}.*.${if org == null then "*" else org}.${owner}.${split}")
                  (abs "${kind}.*.${if org == null then "*" else org}.${owner}.${split}.>")
                ];
              }
              // (if org == probeOrg then { inherit (s) maxAgeDays; maxBytes = null; softBytes = 1048576; maxMsgs = probeMaxMsgs; discardOld = true; } else { inherit (s) maxAgeDays maxBytes softBytes; maxMsgs = null; discardOld = false; })) (streamOrgs owner)
            ) (lib.filterAttrs (_: s: s.stored) splits)
          )
        ) sp.splits
      )
    ) owners
  );
  # the streams of one (owner, kind, split) for the given orgs: those that
  # exist (an org the owner does not serve has none)
  streamsFor =
    owner: kind: split: orgs:
    builtins.filter (
      st: st.owner == owner && st.kind == kind && st.split == split && (st.org == null || builtins.elem st.org orgs)
    ) streams;
  # a filter's org slot (abs: <root>.<kind>.<actor>.<org>.…) narrowed to one org
  narrowOrg =
    org: f:
    let
      t = lib.splitString "." f;
      at = builtins.length (lib.splitString "." root) + 2;
    in
    if org == null || builtins.length t <= at then f
    else if builtins.elemAt t at == "*" then lib.concatStringsSep "." (lib.take at t ++ [ org ] ++ lib.drop (at + 1) t)
    else f;

  # ---- sizes and durations ----------------------------------------------
  units = { B = 1; KiB = 1024; MiB = 1048576; GiB = 1073741824; TiB = 1099511627776; };
  parseSize =
    v:
    if v == null then null
    else if builtins.isInt v then v
    else
      let
        m = builtins.match "([0-9]+)(B|KiB|MiB|GiB|TiB)" v;
      in
      if m == null then throw "bnox: size \"${v}\" is not <n>B|KiB|MiB|GiB|TiB" else lib.toInt (builtins.elemAt m 0) * units.${builtins.elemAt m 1};
  secondsOf = { s = 1; m = 60; h = 3600; d = 86400; };
  parseDuration =
    v:
    let
      m = builtins.match "([0-9]+)(s|m|h|d)" v;
    in
    if m == null then null else lib.toInt (builtins.elemAt m 0) * secondsOf.${builtins.elemAt m 1};
  ns = sec: sec * 1000 * 1000 * 1000;

  # ---- buckets (D013) ----------------------------------------------------
  buckets = lib.concatLists (
    lib.mapAttrsToList (
      owner: sp:
      lib.mapAttrsToList (b: bk: {
        name = "${owner}-${b}";
        stream = "KV_${owner}-${b}";
        inherit owner;
        bucket = b;
        inherit (bk) history ttl maxBytes softBytes memoryOnly;
      }) sp.buckets
    ) owners
  );
  bucketName = owner: b: "${owner}-${b}";

  # D039, D042: a separate part pulls and acks the durables it names and
  # reads or writes the buckets it names, all of its thing's
  partUseCells =
    a:
    lib.concatMap (
      d:
      lib.concatMap (k: [
        "$JS.API.STREAM.INFO.${k.stream}"
        "$JS.API.CONSUMER.INFO.${k.stream}.${d}"
        "$JS.API.CONSUMER.MSG.NEXT.${k.stream}.${d}"
        "$JS.ACK.${k.stream}.${d}.>"
      ]) (builtins.filter (k: k.owner == a.owner && k.durable == d) ownConsumers)
    ) (a.consumersUsed or [ ])
    ++ lib.concatLists (
      lib.mapAttrsToList (
        b: access:
        let
          B = bucketName a.owner b;
        in
        [
          "$JS.API.STREAM.INFO.KV_${B}"
          "$JS.API.DIRECT.GET.KV_${B}.>"
          "$JS.API.CONSUMER.CREATE.KV_${B}.*.$KV.${B}.>"
          "$JS.FC.KV_${B}.>"
        ]
        ++ lib.optional (access == "write") "$KV.${B}.>"
      ) (a.bucketsUsed or { })
    );
  # ---- v0.8.0 (D062): the backup actor's coverage ------------------------
  bk = cfg.backup;
  backupOn = bk.reader != null;
  # v0.9.2 (D087, J023): "host" = no thing gets the key; root uses it by hand
  backupByHost = bk.reader == "host";
  ownerStreams = o: map (st: st.name) (builtins.filter (st: st.owner == o) streams) ++ map (b: b.stream) (builtins.filter (b: b.owner == o) buckets);
  backupStreams = lib.unique (
    lib.concatMap ownerStreams bk.owners
    ++ map (st: st.name) (builtins.filter (st: builtins.elem st.common bk.streams || builtins.elem st.name bk.streams) streams)
    ++ map (b: "KV_${b}") (builtins.filter (n: lib.any (b: b.name == n) buckets) bk.buckets)
  );
  backupErrors = lib.optionals backupOn (
    lib.optional (!backupByHost && !(lib.any (t: t.name == bk.reader) natsThings))
      "bnox.nats.backup.reader: \"${bk.reader}\" is no enabled thing that uses NATS, nor \"host\" (bnox D062, D087)"
    ++ map (o: "bnox.nats.backup.owners: \"${o}\" owns no stream or bucket (bnox D062)") (builtins.filter (o: ownerStreams o == [ ]) bk.owners)
    ++ map (n: "bnox.nats.backup.streams: \"${n}\" is no stream bnox makes (bnox D062)") (builtins.filter (n: !(lib.any (st: st.name == n || st.common == n) streams)) bk.streams)
    ++ map (n: "bnox.nats.backup.buckets: \"${n}\" is no bucket bnox makes (<owner>-<bucket>; bnox D062)") (builtins.filter (n: !(lib.any (b: b.name == n) buckets)) bk.buckets)
    ++ lib.optional (backupStreams == [ ]) "bnox.nats.backup: a reader but nothing listed to back up (bnox D062)"
  );

  # ---- v0.12.0 (D140, D073, D074): the restore actor, its switch, the
  # scratch broker ----------------------------------------------------------
  rs = cfg.restore;
  restoreOn = rs.reader != null;
  restoreByHost = rs.reader == "host";
  scratchOn = cfg.scratch.enable;
  switchFile = "${stateDir}/restore-switch";
  # what the switch adds on the live broker (D073 point 3): restore a stream
  # from a snapshot, delete the one it replaces, copy messages in by hand
  # (D074 point 4); never the contracts bucket's stream
  restoreSwitched = {
    publish = [
      "$JS.API.STREAM.RESTORE.*"
      "$JS.SNAPSHOT.RESTORE.*.>"
      "$JS.API.STREAM.DELETE.*"
      "$JS.API.STREAM.UPDATE.*"
    ] ++ map (k: abs "${k}.>") storedKinds;
    publishDeny = [
      "$JS.API.STREAM.RESTORE.KV_${cfg.contractsBucket}"
      "$JS.SNAPSHOT.RESTORE.KV_${cfg.contractsBucket}.>"
      "$JS.API.STREAM.DELETE.KV_${cfg.contractsBucket}"
      "$JS.API.STREAM.UPDATE.KV_${cfg.contractsBucket}"
    ];
  };
  restoreErrors =
    lib.optional (restoreOn && !restoreByHost && !(lib.any (t: t.name == rs.reader) natsThings))
      "bnox.nats.restore.reader: \"${rs.reader}\" is no enabled thing that uses NATS, nor \"host\" (bnox D140)"
    ++ lib.optional (restoreOn && !restoreByHost && rs.reader == bk.reader)
      "bnox.nats.restore.reader: the backup actor's reader \"${rs.reader}\" may not also restore (bnox D062, D140 point 3)"
    ++ lib.optional (scratchOn && !restoreOn) "bnox.nats.scratch: on, but there is no restore actor to use it (bnox D074 point 2)";

  partUseErrors = lib.concatLists (
    lib.mapAttrsToList (
      n: a:
      map (d: "bnox: part \"${n}\" uses durable \"${d}\", which ${a.owner} does not declare in space.consumers (bnox D039)") (
        builtins.filter (d: !(lib.any (k: k.owner == a.owner && k.durable == d) ownConsumers)) (a.consumersUsed or [ ])
      )
      ++ map (b: "bnox: part \"${n}\" uses bucket \"${b}\", which ${a.owner} does not declare (bnox D042)") (
        builtins.filter (b: !(lib.any (bk: bk.owner == a.owner && bk.bucket == b) buckets)) (builtins.attrNames (a.bucketsUsed or { }))
      )
    ) cfg.partActors
  );

  # ---- the file store (D015) ---------------------------------------------
  # contracts bucket (the host's): small, history kept
  contractsBucketEntry = {
    name = cfg.contractsBucket;
    stream = "KV_${cfg.contractsBucket}";
    owner = "host";
    bucket = "contracts";
    history = 10;
    ttl = null;
    maxBytes = null;
    softBytes = 64 * 1048576;
    memoryOnly = false;
  };
  storage =
    let
      onDisk = map (st: st // { what = "stream ${st.name}"; }) streams
        ++ map (bk: bk // { what = "bucket ${bk.name}"; }) (builtins.filter (bk: !bk.memoryOnly) (buckets ++ [ contractsBucketEntry ]));
      sizeOf = x: if x.maxBytes != null then x.maxBytes else if x.softBytes != null then x.softBytes else 0;
      declared = lib.foldl' (acc: x: acc + sizeOf x) 0 onDisk;
      max = parseSize cfg.storeMax;
      headroom = parseSize cfg.storeHeadroom;
    in
    {
      inherit declared headroom max;
      need = declared + headroom;
      uncapped = map (x: x.what) (builtins.filter (x: x.maxBytes == null && x.softBytes == null) onDisk);
      soft = map (x: { inherit (x) what; stream = x.stream or x.name; softBytes = x.softBytes; }) (
        builtins.filter (x: x.softBytes != null) onDisk
      );
      fits = max == null || declared + headroom <= max;
    };
  gib = b: "${toString (b / 1073741824)} GiB (${toString b} bytes)";
  storageErrors =
    lib.optional (natsEnabled && cfg.storeMax == null)
      "bnox: set bnox.nats.storeMax, JetStream's fixed file store (bnox D015), e.g. \"40GiB\""
    ++ lib.optional (natsEnabled && !storage.fits && cfg.storeFit == "refuse")
      "bnox: the declared streams and buckets need ${gib storage.need} with headroom, above storeMax ${gib storage.max}: raise bnox.nats.storeMax or lower a cap (bnox D015; storeFit = \"warn\" switches anyway)";
  storageWarnings =
    lib.optional (!storage.fits && cfg.storeFit == "warn")
      "bnox: the declared streams and buckets need ${gib storage.need} with headroom, above storeMax ${gib storage.max} (bnox D015)"
    ++ map (w: "bnox: ${w} has neither maxBytes nor softBytes: it counts as zero (bnox D015)") storage.uncapped;

  # the owner's own access to its buckets: read, write, delete, watch
  ownBucketCells =
    owner:
    lib.concatMap (bk: [
      "$KV.${bk.name}.>"
      "$JS.API.STREAM.INFO.${bk.stream}"
      "$JS.API.DIRECT.GET.${bk.stream}.>"
      "$JS.FC.${bk.stream}.>"
    ] ++ consumeCells bk.stream) (builtins.filter (bk: bk.owner == owner) buckets);

  # ---- offers: consume and buckets (D014, D027) ---------------------------
  # consume = [ "<kind>.<split>" | { split; ephemeral = true; } ]
  offerConsumes =
    of:
    map (c: if builtins.isString c then { split = c; ephemeral = false; } else { inherit (c) split; ephemeral = c.ephemeral or false; }) of.consume;
  # an offer's subscribe cells on one split (the consumer's filter)
  offerFilter =
    owner: of: split:
    builtins.filter (
      c:
      let
        t = lib.splitString "." c;
      in
      builtins.length t >= 5 && "${builtins.elemAt t 0}.${builtins.elemAt t 4}" == split
    ) of.subscribe;

  # JetStream cells to consume one stream with durable pull consumers
  # (v0.6.0, bnox-graph C1T9: an owner also gets single messages from its
  # own streams, by sequence or last-per-subject)
  consumeCells = s: [
    "$JS.API.INFO"
    "$JS.API.STREAM.INFO.${s}"
    "$JS.API.STREAM.MSG.GET.${s}"
    "$JS.API.DIRECT.GET.${s}"
    "$JS.API.DIRECT.GET.${s}.>"
    "$JS.API.CONSUMER.CREATE.${s}"
    "$JS.API.CONSUMER.CREATE.${s}.>"
    "$JS.API.CONSUMER.DURABLE.CREATE.${s}.>"
    "$JS.API.CONSUMER.INFO.${s}.>"
    "$JS.API.CONSUMER.DELETE.${s}.>"
    "$JS.API.CONSUMER.MSG.NEXT.${s}.>"
    "$JS.ACK.${s}.>"
  ];
  # v0.6.2 (D053): read-only info on a stream and its consumers
  inspectCells = s: [
    "$JS.API.INFO"
    "$JS.API.STREAM.INFO.${s}"
    "$JS.API.CONSUMER.INFO.${s}.>"
    "$JS.API.CONSUMER.NAMES.${s}"
    "$JS.API.CONSUMER.LIST.${s}"
  ];
  hasOwnUnit = t: lib.any (c: c.enable && !c.separate) (builtins.attrValues t.components);
  # the owner's streams of the orgs an install serves (the host's own:
  # every org)
  ownStreams = t: let a = actorOfThing t; o = plainOf a; in
    map (s: s.name) (builtins.filter (s: s.owner == o && (s.org == null || builtins.elem s.org (streamServed a))) streams);
  # an own cell's actor slot naming the thing names the install instead
  ownCellFor = t: c: let tk = lib.splitString "." c; in
    if t.installOf != null && builtins.length tk > 1 && builtins.elemAt tk 1 == t.installOf
    then lib.concatStringsSep "." ([ (builtins.head tk) (actorOfThing t) ] ++ lib.drop 2 tk) else c;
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
      lib.nameValuePair (actorOfThing t) ({
        type = t.actorType; # v0.6.0 (D033): thing | agent
        readers = t.name;
        owner = plainOf (actorOfThing t);
        own = {
          publish = map (ownCellFor t) t.space.own.publish;
          subscribe = map (ownCellFor t) t.space.own.subscribe;
        };
        # D040: a thing whose every component is a separate part runs no
        # process as itself: no consumer rights on its streams. D053: it
        # reads their info and its durables' info (its checks run as it)
        consume = if hasOwnUnit t then ownStreams t else [ ];
        inspect = if hasOwnUnit t then [ ] else ownStreams t;
      }
      # v0.12.0 (D153, D071): every thing hears the backup actor's pause and
      # resume requests, whenever the host has one; routing by org (D082)
      # takes a request to the install serving its org
      // lib.optionalAttrs backupOn {
        extra = {
          publish = [ ];
          subscribe = [ (abs (pauseCell (plainOf (actorOfThing t)))) ];
        };
      })
    ) grammarThings
  );
  # v0.12.0 (D153): request.bnox-backup.<org>.<owner>.backup.{pause,resume}
  pauseCell = owner: "request.bnox-backup.*.${owner}.backup.>";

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
        # streams, buckets, consumers; the contracts it publishes (D038)
        publish = [
          "$JS.API.>"
          "$KV.${cfg.contractsBucket}.>"
          # v0.8.0 (D062 point 4): a person restores by hand as ops
          "$JS.SNAPSHOT.RESTORE.>"
        ];
        subscribe = [ ];
      };
    };
    # D015: publishes the storage attention events
    bnox-store = {
      type = "host";
      readers = null;
      owner = "host";
      own = {
        publish = [ "event.bnox-store.-.host.attention.>" ];
        subscribe = [ ];
      };
      consume = [ ];
    };
  }
  // lib.optionalAttrs backupOn {
    # v0.8.0 (D062): reads the streams and buckets the host lists, all
    # orgs; snapshots them; never creates, changes, deletes or restores
    bnox-backup = {
      type = "host";
      readers = null; # root only; its reader (unless "host") gets the slot nats_seed_bnox-backup
      owner = "host";
      own = {
        publish = [ ];
        subscribe = [ ];
      };
      consume = [ ];
      extra = {
        publish = [
          "$JS.API.INFO"
          "$JS.API.STREAM.NAMES"
          "$JS.API.STREAM.LIST"
        ]
        ++ lib.concatMap (st: [
          "$JS.API.STREAM.INFO.${st}"
          "$JS.API.STREAM.SNAPSHOT.${st}"
          "$JS.API.CONSUMER.NAMES.${st}"
          "$JS.API.CONSUMER.LIST.${st}"
          "$JS.API.CONSUMER.INFO.${st}.*"
          "$JS.SNAPSHOT.ACK.${st}.>"
        ]) backupStreams
        # v0.12.0 (D153): pause and resume requests to any thing
        ++ [ (abs (pauseCell "*")) ];
        subscribe = [ ];
      };
    };
  }
  // lib.optionalAttrs restoreOn {
    # v0.12.0 (D140, D073): reads stream info on the live broker; restores
    # only while the restore switch is on (restoreSwitched, merged by
    # bnox-nats-auth); full rights in the scratch broker (D074)
    bnox-restore = {
      type = "host";
      readers = null; # root only; its reader (unless "host") gets the slot nats_seed_bnox-restore
      owner = "host";
      own = { publish = [ ]; subscribe = [ ]; };
      consume = [ ];
      extra = {
        publish = [ "$JS.API.INFO" "$JS.API.STREAM.NAMES" "$JS.API.STREAM.LIST" "$JS.API.STREAM.INFO.*" ];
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
  # a person who is a host user reads their own seeds through a group that
  # holds only them (D038)
  personGroup = p: "bnox-person-${p}";
  shellPersons = builtins.filter (p: builtins.elem p hostUsers) idc.persons;
  personActors =
    builtins.listToAttrs (
      map (
        p:
        lib.nameValuePair p {
          type = "person";
          # a person's shell sends as them (D038): the seed is theirs to read
          # (rc.3: a person's own group; a NixOS user's primary group is the
          # shared "users", and there is no group named after the user)
          readers = if builtins.elem p hostUsers then personGroup p else null;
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
        readers = if a.mode.heldBy == [ ] && builtins.elem a.mode.person hostUsers then personGroup a.mode.person else null;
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
      # v0.10.2 (D104): a thing's "own"/"*" include its further installs' orgs
      expanded = lib.unique (lib.concatMap (o: if o == "*" then orgsOf actor ++ takenOrgs actor else [ o ]) os);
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
        publish =
          lib.concatMap (org: map (c: abs (fill org c)) offer.publish) orgs
          # buckets through the offer, keys filled (D014)
          ++ lib.concatLists (
            lib.mapAttrsToList (
              b: ba:
              let
                B = bucketName g.owner b;
                keys = lib.unique (map (org: fill org ba.keys) orgs);
              in
              [
                "$JS.API.STREAM.INFO.KV_${B}"
                "$JS.FC.KV_${B}.>"
              ]
              ++ map (k: "$JS.API.DIRECT.GET.KV_${B}.$KV.${B}.${k}") keys
              ++ map (k: "$JS.API.CONSUMER.CREATE.KV_${B}.*.$KV.${B}.${k}") keys
              ++ lib.optionals (ba.access == "write") (map (k: "$KV.${B}.${k}") keys)
            ) offer.buckets
          )
          # consumers through the offer (D014): a bnox-made durable the
          # grantee pulls and acks; or filtered push (ephemeral) consumers
          ++ lib.concatMap (
            c:
            let
              kv = lib.splitString "." c.split;
              D = "${plainOf actor}-${g.offer}";
            in
            lib.concatMap (
              st:
              let
                S = st.name;
                filters = lib.concatMap (org: map (x: abs (fill org x)) (offerFilter g.owner offer c.split)) (
                  if st.org == null then orgs else [ st.org ]
                );
              in
            if c.ephemeral then
              [ "$JS.API.STREAM.INFO.${S}" "$JS.FC.${S}.>" ] ++ map (f: "$JS.API.CONSUMER.CREATE.${S}.*.${f}") filters
            else
              [
                "$JS.API.STREAM.INFO.${S}"
                "$JS.API.CONSUMER.INFO.${S}.${D}"
                "$JS.API.CONSUMER.MSG.NEXT.${S}.${D}"
                "$JS.ACK.${S}.${D}.>"
              ]
            ) (streamsFor g.owner (builtins.elemAt kv 0) (builtins.elemAt kv 1) orgs)
          ) (offerConsumes offer);
        subscribe = lib.concatMap (org: map (c: abs (fill org c)) offer.subscribe) orgs;
      };

  # the durables bnox makes for grantees (D014): one per grant, offer and
  # consumed split
  grantedConsumers = lib.concatLists (
    lib.mapAttrsToList (
      actor: _:
      lib.concatMap (
        g:
        let
          offer = (owners.${g.owner} or { offers = { }; }).offers.${g.offer} or null;
          orgs = g.filledOrgs or (grantOrgs actor g);
          fill = org: c: builtins.replaceStrings [ "{actor}" "{org}" ] [ actor org ] c;
        in
        if offer == null then
          [ ]
        else
          lib.concatMap (
            c:
            let
              kv = lib.splitString "." c.split;
            in
            map (st: {
              stream = st.name;
              durable = "${plainOf actor}-${g.offer}";
              owner = g.owner;
              org = st.org;
              filters = lib.concatMap (org: map (x: abs (fill org x)) (offerFilter g.owner offer c.split)) (
                if st.org == null then orgs else [ st.org ]
              );
              deliver = "all";
              ackWaitSec = 60;
              maxDeliver = -1;
              maxAckPending = 1000;
            }) (streamsFor g.owner (builtins.elemAt kv 0) (builtins.elemAt kv 1) orgs)
          ) (builtins.filter (c: !c.ephemeral) (offerConsumes offer))
      ) (grantsOf actor)
    ) actors
  );
  # an owner's own durables on its own streams
  ownConsumers = lib.concatLists (
    lib.mapAttrsToList (
      owner: sp:
      lib.concatLists (
        lib.mapAttrsToList (
          c: cs:
          let
            kv = lib.splitString "." cs.split;
          in
          let
            # a filter naming another org than the stream's has no place in it
            fits = st: f: let t = lib.splitString "." f; i = builtins.length (lib.splitString "." root) + 2; in
              st.org == null || builtins.length t <= i || builtins.elem (builtins.elemAt t i) [ "*" ">" st.org ];
            on = st: map (f: narrowOrg st.org f) (builtins.filter (fits st) (map abs cs.filter));
          in
          map (st: {
            stream = st.name;
            durable = c;
            inherit owner;
            org = st.org;
            filters = if cs.filter == [ ] then [ ] else on st;
            inherit (cs) deliver ackWaitSec maxDeliver maxAckPending;
          }) (builtins.filter (st: st.owner == owner && st.kind == builtins.elemAt kv 0 && st.split == builtins.elemAt kv 1 && (cs.filter == [ ] || on st != [ ])) streams)
        ) sp.consumers
      )
    ) owners
  );

  # a mode's grants are its person's, named in the packet and filled for the
  # mode's orgs (D028); host config grants base actors only. "-" is no org:
  # a person's grant on "-" stays the mode's too (D066)
  grantsOf =
    actor:
    # v0.10.0 (D082, J021): an install has its thing's grants, for the
    # orgs it serves; a default install keeps the rest
    if installActors ? ${actor} then
      # v0.10.2 (D104): and "-" when the thing's grant has it; its "-" calls
      # go to the callee's install with its suffix, else the default (D084)
      map (g: g // { filledOrgs = builtins.filter (o: o == "-" || builtins.elem o (servedOrgs actor)) (g.filledOrgs or (grantOrgs (plainOf actor) g)); }) (grantsOfBase (plainOf actor))
    else if installsOf actor != [ ] then
      map (g: g // { filledOrgs = builtins.filter (o: !(builtins.elem o (takenOrgs actor))) (g.filledOrgs or (grantOrgs actor g)); }) (grantsOfBase actor)
    else
      grantsOfBase actor;
  grantsOfBase =
    actor:
    if actors ? ${actor} && actors.${actor} ? mode then
      let
        m = actors.${actor}.mode;
        base = cfg.grants.${m.person} or [ ];
        fill = g: orgsOf actor ++ lib.optional (builtins.elem "-" (grantOrgs m.person g)) "-";
      in
      lib.concatMap (
        name:
        map (g: g // { filledOrgs = fill g; }) (builtins.filter (g: grantName g == name) base)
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
            # v0.10.2 (D104): a thing acts in its further installs' orgs too
            mine = orgsOf actor ++ takenOrgs actor;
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
      builtins.filter (n: !(idc.actors ? ${n}) && !(installActors ? ${n})) (builtins.attrNames thingActors)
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
        ++ lib.concatMap inspectCells (a.inspect or [ ])
        ++ partUseCells a
        ++ lib.optionals (a.type != "person" && a.owner == plainOf name) (ownBucketCells (plainOf name))
        ++ lib.optionals (a.type != "host" || a.contracts or false) contractsCells
        ++ lib.concatMap (g: g.publish) gs
        ++ extra.publish
      );
      subscribe = lib.unique (
        [ (abs "inbox.${name}.>") ] ++ map abs a.own.subscribe ++ lib.concatMap (g: g.subscribe) gs ++ extra.subscribe
      );
      publishDeny = [ ];
      subscribeDeny = routeDeny name a;
      # answer a request on its reply subject, whoever's inbox it is; a
      # thing may declare many replies per request (D029)
      allowResponses =
        let
          r = (owners.${plainOf name} or { responses = null; }).responses or null;
        in
        if r != null && a.owner == plainOf name then { max = r.max; expires = "${toString r.expiresSec}s"; } else true;
    };

  identities = lib.mapAttrs grammarIdentity actors;

  # ---- v0.10.0 (D082, D083, D084; spec 2737 §4): routing by deny ----------
  # Subjects carry org and actor, so the broker routes a thing's traffic
  # between its installs by deny lists on subscribe (nats-server drops a
  # denied message at delivery to a wider wildcard subscription). An
  # install is denied every org of its thing it does not serve; org "-" is
  # routed by the caller's actor token: a suffixed caller's "-" traffic
  # goes to the callee's install with the same suffix, else to the default.
  suffixOfActor = n: let p = lib.splitString "~" n; in if builtins.length p > 1 then lib.last p else null;
  routeDeny =
    name: a:
    let
      plain = plainOf name;
      sfx = if installActors ? ${name} then installActors.${name}.suffix else null;
      instSfxs = map (t: t.suffix) (installsOf plain);
      isThingActor = (a.owner or null) == plain && plain != "host" && builtins.elem (a.type or "") [ "thing" "agent" ] && owners ? ${plain};
      thingOrgs = lib.unique (orgsOf plain ++ takenOrgs plain ++ [ probeOrg ]);
      # v0.10.2 (b-za/bghub#3): the default install also serves the probe
      # org (its probe streams); servedOrgs alone denied it its own probes
      served = streamServed name;
      # who the "-" traffic of actor n goes to
      dashTo = n: let s' = suffixOfActor n; in if s' != null && builtins.elem s' instSfxs then s' else null;
      others = builtins.filter (n: dashTo n != sfx) (builtins.attrNames actors);
    in
    lib.optionals (isThingActor && installsOf plain != [ ]) (
      map (o: abs "*.*.${o}.${plain}.>") (builtins.filter (o: !(builtins.elem o served)) thingOrgs)
      ++ map (n: abs "*.${n}.-.${plain}.>") others
    );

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

  # v0.10.0 (D082, spec 2737 §1): what a further install may not be
  installErrors =
    let
      say = t: m: "bnox: thing \"${t.name}\" (installOf ${t.installOf}): ${m} (bnox D082)";
      byName = builtins.listToAttrs (map (t: lib.nameValuePair t.name t) enabledThingsList);
    in
    lib.concatMap (
      t:
      lib.optional (!(byName ? ${t.installOf})) (say t "names no enabled thing")
      ++ lib.optional (byName ? ${t.installOf} && byName.${t.installOf}.installOf != null) (say t "names a further install, not a default install")
      ++ lib.optional (t.suffix == null || t.suffix == "" || lib.hasInfix "." t.suffix || lib.hasInfix "~" t.suffix || isWild t.suffix) (say t "needs a suffix that is a plain token")
      ++ lib.optional (t.orgs == [ ]) (say t "serves no orgs")
      ++ map (o: say t "org \"${o}\" is not one of ${t.installOf}'s orgs in the identity packet") (
        builtins.filter (o: o == "-" || !(builtins.elem o (orgsOf t.installOf ++ orgsOf (actorOfThing t)))) t.orgs
      )
      ++ lib.optional (lib.any (c: c.separate) (builtins.attrValues t.components)) (say t "has separate parts, which a further install cannot have yet")
    ) (builtins.filter (t: t.installOf != null) enabledThingsList)
    ++ lib.concatMap (
      plain:
      let
        is = installsOf plain;
        orgs = lib.concatMap (t: t.orgs) is;
        sufs = map (t: t.suffix) is;
      in
      map (o: "bnox: org \"${o}\" of ${plain} is given to two installs (bnox D082)") (lib.unique (builtins.filter (o: lib.count (x: x == o) orgs > 1) orgs))
      ++ map (x: "bnox: two installs of ${plain} have the suffix \"${x}\" (bnox D082)") (lib.unique (builtins.filter (x: lib.count (y: y == x) sufs > 1) sufs))
    ) (lib.unique (map (t: t.installOf) installThings));

  # v0.10.0 (D078): a map entry names a thing stream and one of its orgs
  mapErrors = lib.concatLists (
    lib.mapAttrsToList (
      common: byOrg:
      lib.mapAttrsToList (org: _: "bnox: bnox.nats.map.\"${common}\".${org}: no such stream of a thing for that org (bnox D078)") (
        lib.filterAttrs (org: _: !(lib.any (st: st.common == common && st.org == org) streams)) byOrg
      )
    ) (builtins.removeAttrs cfg.map [ "keepDays" ])
  );

  errors = ownerErrors ++ grantErrors ++ actorErrors ++ packetErrors ++ storageErrors ++ partUseErrors ++ backupErrors ++ restoreErrors ++ installErrors ++ mapErrors;

  permissionsJson = pkgs.writeText "bnox-nats-permissions.json" (
    builtins.toJSON (
      lib.mapAttrs (_: i: {
        inherit (i) publish subscribe publishDeny subscribeDeny allowResponses;
      }) identities
    )
  );

  # v0.12.0: run as the unit's start (a switch), the broker is reloaded as a
  # job; run as its reload (bnox-restore-switch), a job for nats would wait on
  # this one (nats is ordered after it), so the broker is signalled instead
  authScriptWith = reloadNats: restartNats: ''
            set -euo pipefail
            dir=${stateDir}
            jqargs=()
            for id in $(jq -r 'keys[]' ${permissionsJson}); do
              jqargs+=(--arg "$id" "$(python3 ${nkeyPy} "$dir/$id.seed")")
            done
            # v0.12.0 (D073 point 3): while the restore switch is on and not
            # expired, bnox-restore gets the live restore rights; an expired
            # switch is removed here
            sw=false
            if [ -f ${switchFile} ]; then
              if [ "$(cat ${switchFile} 2>/dev/null || echo 0)" -gt "$(date +%s)" ] 2>/dev/null; then sw=true
              else rm -f ${switchFile}; echo "bnox: the restore switch has ended"; fi
            fi
            jq -n "''${jqargs[@]}" --argjson sw "$sw" --slurpfile perms ${permissionsJson} --slurpfile swp ${restoreSwitchJson} '
              ($perms[0] | if $sw and has("bnox-restore")
                then .["bnox-restore"].publish += $swp[0].publish | .["bnox-restore"].publishDeny += $swp[0].publishDeny
                else . end) as $p
              | {authorization: {users: [ ($p | to_entries[])
                | {nkey: $ARGS.named[.key],
                   permissions: ({publish: ({allow: .value.publish}
                                           + (if (.value.publishDeny | length) > 0 then {deny: .value.publishDeny} else {} end)),
                                 subscribe: ({allow: .value.subscribe}
                                             + (if ((.value.subscribeDeny // []) | length) > 0 then {deny: .value.subscribeDeny} else {} end))}
                                + (if (.value.allowResponses | type) == "object" then {allow_responses: .value.allowResponses}
                                   elif .value.allowResponses then {allow_responses: true} else {} end))} ]}}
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

            # v0.6.0 (D022): reload when only users or permissions changed,
            # restart only when the settings did (or a reload is refused)
            newset="settings=$(readlink "$dir/settings.json")"
            newauth="auth=$(sha256sum "$dir/auth.json" | cut -d' ' -f1)"
            old=$(cat "$dir/.applied" 2>/dev/null || true)
            oldset=$(printf '%s' "$old" | cut -d' ' -f1)
            oldauth=$(printf '%s' "$old" | cut -d' ' -f2)
            if [ "$newset" != "$oldset" ]; then
              echo "bnox: nats settings changed: restarting the broker"
              ${restartNats}
            elif [ "$newauth" != "$oldauth" ]; then
              echo "bnox: nats users or permissions changed: reloading the broker"
              if ! systemctl is-active --quiet nats.service; then
                echo "bnox: the broker is not running: nothing to reload"
              elif ! ${reloadNats}; then
                echo "bnox: the reload was refused: restarting the broker instead" >&2
                ${restartNats}
              fi
            fi
            printf '%s %s' "$newset" "$newauth" > "$dir/.applied"
  '';
  authScript = authScriptWith "systemctl reload nats.service" "systemctl try-restart nats.service";
  # v0.12.0 (D158): run as this unit's reload, at a switch or by the restore
  # switch; a job for nats queued from inside it must not wait on it (nats is
  # ordered after this unit), so the restart is queued without blocking
  # A switch queues reloads without order (D158): the keys are made first, so
  # a new identity's seed exists; keygen does not wait on this unit.
  authReloadScript = ''
    systemctl reload bnox-nats-keygen.service
  '' + authScriptWith "systemctl kill --kill-whom=main --signal=HUP nats.service" "systemctl --no-block try-restart nats.service";
  restoreSwitchJson = pkgs.writeText "bnox-nats-restore-switched.json" (builtins.toJSON restoreSwitched);

  # ---- streams' config ---------------------------------------------------
  # complete and explicit (G8): natscli applies no defaults for absent fields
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
  # v0.6.0 (D037): subscriptions too (they store nothing): each identity is
  # refused where it may not subscribe and accepted where it may
  subProbes = lib.unique (
    map concretize (
      builtins.filter (p: !(isInfra p)) (lib.concatMap (i: i.subscribe) (builtins.attrValues identities))
    )
  );
  subChecks = lib.mapAttrs (
    # v0.10.2 (b-za/bghub#3): a subscribe deny (routing, D084) refuses too
    _: i: map (subject: { inherit subject; expect = if lib.any (a: covers a subject) i.subscribe && !(lib.any (d: covers d subject) (i.subscribeDeny or [ ])) then "accept" else "reject"; }) subProbes
  ) identities;
  # D029: an owner that answers many times is asked once by a grantee of a
  # request cell and must reply min(3, max) times
  responseChecks = lib.concatLists (
    lib.mapAttrsToList (
      owner: sp:
      let
        r = sp.responses or null;
        grantees = lib.concatLists (
          lib.mapAttrsToList (
            actor: gs:
            lib.concatMap (
              g:
              let
                offer = sp.offers.${g.offer} or null;
                reqs = if offer == null then [ ] else builtins.filter (c: lib.hasPrefix "request." c) offer.publish;
              in
              lib.optionals (g.owner == owner) (map (c: { inherit actor; subject = concretize (abs (builtins.replaceStrings [ "{actor}" "{org}" ] [ actor (builtins.head (grantOrgs actor g)) ] c)); }) reqs)
            ) gs
          ) cfg.grants
        );
      in
      lib.optional (r != null && r.max > 1 && grantees != [ ] && identities ? ${owner}) {
        responder = owner;
        requester = (builtins.head grantees).actor;
        subject = (builtins.head grantees).subject;
        replies = lib.min 3 r.max;
      }
    ) owners
  );
  checksJson = pkgs.writeText "bnox-validate-checks.json" (
    builtins.toJSON {
      publish = checks;
      subscribe = subChecks;
      responses = responseChecks;
    }
  );

  prober = pkgs.buildGoModule {
    pname = "bnox-nats-probe";
    version = "0.6.0";
    src = ../../pkgs/bnox-nats-probe;
    vendorHash = "sha256-nA1CVJflkPFIj2eZY/wjmDP+AN0yqXJPM+zmQmw/BqM=";
  };

  # v0.6.0 (D037): bnox-validate is assembled in ../validate.nix; the broker
  # probe is its first part
  brokerProbe = ''
    echo "== broker: ${toString (builtins.length (builtins.attrNames identities))} identities × ${toString (builtins.length probes)} probes"
    if NATS_URL=nats://127.0.0.1:4222 BNOX_VALIDATE_ROOT=${root} ${prober}/bin/nats-probe ${checksJson} ${stateDir}; then pass=$((pass + 1)); else fail=$((fail + 1)); fi
  '';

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
      softBytes = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = null;
        description = "The expected size: crossing it raises attention, never refuses (bnox D015).";
      };
    };
  };
  bucketModule = {
    options = {
      history = lib.mkOption { type = lib.types.int; default = 1; };
      ttl = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "<n>s|m|h|d; null: no expiry."; };
      maxBytes = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
      softBytes = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
      memoryOnly = lib.mkOption { type = lib.types.bool; default = false; description = "In memory: lost when the broker restarts (bnox D013)."; };
    };
  };
  consumerModule = {
    options = {
      split = lib.mkOption { type = lib.types.str; description = "<kind>.<split> of the owner's."; };
      filter = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; description = "Cells in that split; empty: all of it."; };
      deliver = lib.mkOption { type = lib.types.enum [ "all" "new" "last" ]; default = "all"; };
      ackWaitSec = lib.mkOption { type = lib.types.int; default = 30; };
      maxDeliver = lib.mkOption { type = lib.types.int; default = -1; };
      maxAckPending = lib.mkOption { type = lib.types.int; default = 1000; };
    };
  };
  offerModule = {
    options = cellsModule.options // {
      watch = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Subscribe-only; \"*\" may stand in the actor slot (bnox D027).";
      };
      consume = lib.mkOption {
        type = lib.types.listOf (lib.types.either lib.types.str (lib.types.attrsOf lib.types.anything));
        default = [ ];
        description = "Splits a grantee consumes: \"<kind>.<split>\" (a bnox-made durable) or { split; ephemeral = true; } (bnox D014).";
      };
      buckets = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule {
          options = {
            access = lib.mkOption { type = lib.types.enum [ "read" "write" ]; default = "read"; };
            keys = lib.mkOption { type = lib.types.str; default = ">"; description = "A key pattern; {actor} and {org} filled by the grant."; };
          };
        });
        default = { };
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
      buckets = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule bucketModule);
        default = { };
        description = "The owner's KV buckets, named <owner>-<bucket> on the broker (bnox D013).";
      };
      consumers = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule consumerModule);
        default = { };
        description = "The owner's durable consumers on its own streams.";
      };
      responses = lib.mkOption {
        type = lib.types.nullOr (lib.types.submodule {
          options = {
            max = lib.mkOption { type = lib.types.ints.positive; };
            expiresSec = lib.mkOption { type = lib.types.ints.positive; default = 600; };
          };
        });
        default = null;
        description = "Many replies per request (bnox D029); null: one.";
      };
      offers = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule offerModule);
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

  natsThingSlots = builtins.filter (t: identities ? ${actorOfThing t}) natsThings;
in
{
  imports = [
    ./identity.nix
    ./space.nix
    ./facets.nix
    ./restore.nix
  ];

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
    # v0.10.0 (D078, spec 2737 §7): swaps, and how long a replaced or
    # retired stream is kept
    map = lib.mkOption {
      type = lib.types.submodule {
        freeformType = lib.types.attrsOf (lib.types.attrsOf (lib.types.submodule {
          options.generation = lib.mkOption { type = lib.types.ints.unsigned; default = 0; description = "The org's generation of this stream; 0 is the first."; };
        }));
        options.keepDays = lib.mkOption { type = lib.types.ints.positive; default = 14; description = "Days a replaced or retired stream is kept before a timer deletes it."; };
      };
      default = { };
      description = "Host: per common stream name and org, the generation in use (bnox D078).";
    };
    # v0.10.0 (spec 2737 §9, D086): the move to streams per org
    move.waitSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3600;
      description = "How long the move waits for the org streams' sources to catch up.";
    };
    move.requestSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = "How long each of the move's JetStream requests waits for its answer (a large stream's update can hold the API for a minute).";
    };
    move.readySec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 600;
      description = "How long the move, its prepare and the retire timer wait for JetStream to answer after a broker (re)start before stopping.";
    };
    # v0.8.0 (D062): the read-only backup actor, bnox-backup
    backup = {
      reader = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "The thing whose units get bnox-backup's key (slot nats_seed_bnox-backup, as BNOX_BACKUP_SEED); \"host\" = the actor without a reader, its seed root-only in /var/lib/bnox/nats (v0.9.2, D087); null = no backup actor.";
      };
      owners = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Owners whose every stream and bucket bnox-backup may snapshot.";
      };
      streams = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Single streams (<owner>-<kind>-<split>) bnox-backup may snapshot.";
      };
      buckets = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Single buckets (<owner>-<bucket>) bnox-backup may snapshot.";
      };
    };
    # v0.12.0 (D140, D073): the restore actor, bnox-restore
    restore = {
      reader = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "The thing whose units get bnox-restore's key (slot nats_seed_bnox-restore, as BNOX_RESTORE_SEED), normally bnox_restore (D140); \"host\" = the actor without a reader, its seed root-only; null = no restore actor.";
      };
      switchMaxMinutes = lib.mkOption {
        type = lib.types.ints.positive;
        default = 120;
        description = "The longest the restore switch may stay on; it turns off by itself (D073 point 3).";
      };
    };
    # v0.12.0 (D074): the scratch broker
    scratch = {
      enable = lib.mkEnableOption "the scratch broker: a second broker on its own port and folder, reachable only by bnox-restore (D074)";
      port = lib.mkOption { type = lib.types.port; default = 4223; description = "The scratch broker's port, on 127.0.0.1."; };
      storeMax = lib.mkOption { type = lib.types.str; default = "10GiB"; description = "The scratch broker's file store limit."; };
    };
    grants = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf (lib.types.submodule grantModule));
      default = { };
      description = "grants.<actor> = [ { owner; offer; orgs; } ].";
    };
    # v0.6.0 (bnox D015): JetStream's file store
    storeMax = lib.mkOption {
      type = lib.types.nullOr (lib.types.either lib.types.int lib.types.str);
      default = null;
      example = "40GiB";
      description = "JetStream's max_file_store, fixed (bnox D015). Required when the host has streams or buckets.";
    };
    storeHeadroom = lib.mkOption {
      type = lib.types.either lib.types.int lib.types.str;
      default = "10GiB";
    };
    storeFit = lib.mkOption {
      type = lib.types.enum [ "refuse" "warn" ];
      default = "refuse";
      description = "When the declared need exceeds storeMax: refuse the switch, or warn and raise attention.";
    };
    attention = {
      soft = lib.mkOption { type = lib.types.listOf lib.types.float; default = [ 1.0 1.5 2.0 ]; description = "usage / softBytes levels: notice, warning, urgent."; };
      host = lib.mkOption { type = lib.types.listOf lib.types.float; default = [ 0.70 0.85 0.95 ]; description = "total usage / storeMax levels."; };
      # v0.10.0 (D095): the disk JetStream stores on
      disk = lib.mkOption { type = lib.types.listOf lib.types.float; default = [ 0.80 0.90 0.95 ]; description = "used / size of the store's file system: notice, warning, urgent."; };
      intervalMin = lib.mkOption { type = lib.types.ints.positive; default = 15; };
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
        inherit identities streams errors checks subChecks responseChecks buckets grantedConsumers ownConsumers storage owners;
        maxAgeDays =
          st:
          let
            cap = cfg.streamMaxAgeDaysCap;
          in
          if cap == null || cap == 0 then st.maxAgeDays else if st.maxAgeDays == 0 || st.maxAgeDays > cap then cap else st.maxAgeDays;
        contractsBucket = contractsBucketEntry;
        inherit orgsOf brokerProbe actorOfThing servedOrgs plainOf;
        keepDays = cfg.map.keepDays;
        # v0.10.0 (D079, spec 2737 §6): each thing's further installs
        installsOf = plain: map (t: { inherit (t) name orgs suffix; }) (installsOf plain);
        # D050: an actor's grants, name -> the orgs each covers
        grantsTable = actor: builtins.listToAttrs (map (g: lib.nameValuePair (grantName g) (g.filledOrgs or (grantOrgs actor g))) (grantsOf actor));
        # v0.10.0 (D078, D083): BNOX_STREAMS, { common: { org: real id } },
        # for the streams a thing owns and those it reads through a grant;
        # a host stream (one for every org) under "*"
        # rc.2 on bghubtest (b-za/bghub#3, 7819077533): a separate part acts
        # as <thing>-<part>, so its own streams are its thing's (the install
        # it belongs to), not the part actor's; else it is told none of them
        streamsTable =
          thing: actor:
          let
            base = baseActor thing actor;
            own = builtins.filter (st: st.owner == plainOf base && (st.org == null || builtins.elem st.org (streamServed base))) streams;
            granted = lib.concatMap (
              g:
              let
                offer = (owners.${g.owner} or { offers = { }; }).offers.${g.offer} or null;
                orgs = g.filledOrgs or (grantOrgs actor g);
              in
              if offer == null then [ ]
              else lib.concatMap (c: let kv = lib.splitString "." c.split; in streamsFor g.owner (builtins.elemAt kv 0) (builtins.elemAt kv 1) orgs) (offerConsumes offer)
            ) (grantsOf actor);
          in
          lib.foldl' (acc: st: lib.recursiveUpdate acc { ${st.common}.${if st.org == null then "*" else st.org} = st.name; }) { } (own ++ granted);
        # BNOX_BUCKETS, { common: { "*": real id } }: thing-wide until a thing
        # ships its split step (D083); its own and those through a grant
        bucketsTable =
          thing: actor:
          let
            own = map (b: { common = b.bucket; owner = b.owner; }) (builtins.filter (b: b.owner == plainOf (baseActor thing actor)) buckets);
            granted = lib.concatMap (
              g:
              let
                offer = (owners.${g.owner} or { offers = { }; }).offers.${g.offer} or null;
              in
              if offer == null then [ ] else map (b: { common = b; owner = g.owner; }) (builtins.attrNames offer.buckets)
            ) (grantsOf actor);
          in
          lib.foldl' (acc: b: acc // { "${b.owner}-${b.common}" = { "*" = bucketName b.owner b.common; }; }) { } (own ++ granted);
        opsInbox = identities.ops.inbox;
        # v0.8.0 (D062)
        backup = { on = backupOn; streams = backupStreams; inbox = "${root}.inbox.bnox-backup"; };
        restore = { on = restoreOn; byHost = restoreByHost; inbox = "${root}.inbox.bnox-restore"; inherit switchFile; switchedFile = restoreSwitchJson; };
        scratch = { on = scratchOn; inherit (cfg.scratch) port; };
      };
    }
    (lib.mkIf natsEnabled {
      assertions = map (m: {
        assertion = false;
        message = m;
      }) errors;

      services.nats.settings.host = lib.mkDefault "127.0.0.1";
      users.groups = builtins.listToAttrs (map (p: lib.nameValuePair (personGroup p) { }) shellPersons);
      # D038 point 3: a person's login shell sends as them; bnox-as runs one
      # command as one of their modes
      environment.extraInit = lib.mkIf (shellPersons != [ ]) ''
        case "$(id -un 2>/dev/null)" in
        ${lib.concatMapStrings (p: ''
          ${p})
            export NATS_URL=nats://127.0.0.1:4222 BNOX_NATS_ROOT=${root} BNOX_NATS_ACTOR=${p} \
              BNOX_NATS_INBOX=${root}.inbox.${p} NATS_NKEY=${seedPath p} \
              NATS_CONTEXT=/etc/bnox/nats-context/${p}.json ;;
        '') shellPersons}
        esac
      '';
      # natscli takes the inbox prefix only from a context (rc.8 on bghubtest):
      # one per person and person-held mode, no secrets in it
      environment.etc = builtins.listToAttrs (
        map (a: lib.nameValuePair "bnox/nats-context/${a}.json" {
          text = builtins.toJSON {
            description = "bnox: ${a}";
            url = "nats://127.0.0.1:4222";
            nkey = seedPath a;
            inbox_prefix = "${root}.inbox.${a}";
          };
        }) (shellPersons ++ builtins.attrNames (lib.filterAttrs (_: m: m.mode.heldBy == [ ] && builtins.elem m.mode.person shellPersons) idc.modeActors))
      );
      environment.systemPackages = lib.optional (shellPersons != [ ]) (pkgs.writeShellApplication {
        name = "bnox-as";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          if [ $# -lt 2 ]; then echo "usage: bnox-as <mode> <command…>   (runs the command as <you>_<mode>)" >&2; exit 2; fi
          mode=$1; shift
          actor="$(id -un)_$mode"
          seed=${stateDir}/$actor.seed
          if [ ! -r "$seed" ]; then echo "bnox-as: you hold no key for $actor (a mode the identity packet gives you, not held by a thing)" >&2; exit 1; fi
          export NATS_URL=nats://127.0.0.1:4222 BNOX_NATS_ROOT=${root} BNOX_NATS_ACTOR="$actor" \
            BNOX_NATS_INBOX="${root}.inbox.$actor" NATS_NKEY="$seed" \
            NATS_CONTEXT="/etc/bnox/nats-context/$actor.json"
          exec "$@"
        '';
      });
      users.users = builtins.listToAttrs (map (p: lib.nameValuePair p { extraGroups = [ (personGroup p) ]; }) shellPersons);
      # D015: the file store is the host's fixed storeMax
      services.nats.settings.jetstream.max_file_store = lib.mkIf (cfg.storeMax != null) (parseSize cfg.storeMax);
      warnings = storageWarnings;


      # host config default: the deploy events' split
      bnox.nats.host.splits.event.deploy = lib.mkDefault { maxAgeDays = 30; softBytes = 16 * 1048576; };
      bnox.nats.host.splits.event.attention = lib.mkDefault { maxAgeDays = 30; softBytes = 16 * 1048576; };

      systemd.services = {
        nats = {
          after = [ "bnox-nats-auth.service" ];
          requires = [ "bnox-nats-auth.service" ];
          serviceConfig.ExecStart = lib.mkForce "${pkgs.nats-server}/bin/nats-server -c ${stateDir}/nats.conf";
          # D022: a reload applies new users and permissions without a restart
          serviceConfig.ExecReload = lib.mkForce "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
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
          # v0.12.0 (D158): a changed unit is rerun in place at a switch, not
          # stopped: a stop would stop bnox-nats-auth and nats, which require it
          # (3XMZ). The script is idempotent: a key is generated only once.
          reloadIfChanged = true;
          reload = config.systemd.services.bnox-nats-keygen.script;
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
            slot() { # identity slot-file [variable]
              tmp=$(mktemp)
              printf '%s=%s\n' "''${3:-NATS_SEED}" "$(cat ${stateDir}/$1.seed)" > "$tmp"
              if ! cmp -s "$tmp" "$2"; then
                install -m 0600 -o root -g root "$tmp" "$2"
                echo "wrote $2"
              fi
              rm -f "$tmp"
            }
            ${lib.concatMapStringsSep "\n" (
              t: "slot ${actorOfThing t} /var/lib/bnox/secrets/${t.name}/nats_seed"
            ) natsThingSlots}
            ${lib.concatStringsSep "\n" (
              lib.mapAttrsToList (n: a: "slot ${n} /var/lib/bnox/secrets/${a.thing}/nats_seed_${n}") cfg.partActors
            )}
            ${lib.optionalString (backupOn && !backupByHost && identities ? bnox-backup)
              # v0.8.0 (D062): its own variable, beside the reader's own NATS_SEED
              "slot bnox-backup /var/lib/bnox/secrets/${bk.reader}/nats_seed_bnox-backup BNOX_BACKUP_SEED"}
            ${lib.optionalString (restoreOn && !restoreByHost && identities ? bnox-restore)
              # v0.12.0 (D140): the restore actor's key, for its reader
              "slot bnox-restore /var/lib/bnox/secrets/${rs.reader}/nats_seed_bnox-restore BNOX_RESTORE_SEED"}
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
          # v0.12.0 (D158): a changed unit is reloaded at a switch, not
          # restarted: a restart would restart nats, which requires it (3XMZ);
          # the reload keeps D022's choice of reload or restart for the broker
          reloadIfChanged = true;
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
            # v0.12.0: a reload reruns the script without restarting this unit
            # (a restart of it would restart nats, which requires it): a switch
            # (D158) and bnox-restore-switch use it
            ExecReload = "${pkgs.writeShellScript "bnox-nats-auth-reload" authReloadScript}";
          };
          script = authScript;
        };

        # v0.6.0 (D035): one setup unit per owner, ./space.nix
      };
    })
  ];
}
