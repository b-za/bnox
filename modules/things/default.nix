{ lib, config, ... }:
let
  top = config;
  hardening = import ./hardening.nix { inherit lib; };
  loader = import ./loader.nix { inherit lib; };

  componentSubmodule =
    { name, ... }:
    {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
        };
        shape = lib.mkOption {
          type = lib.types.enum [
            "static-site"
            "webapp"
            "http-api"
            "nats-api"
            "daemon"
          ];
        };
        runtime = lib.mkOption {
          type = lib.types.enum [
            "container"
            "host-install"
          ];
          default = "container";
        };
        ingressPort = lib.mkOption {
          type = lib.types.nullOr lib.types.int;
          default = null;
        };
        natsSubject = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        secrets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        execStart = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
        };
        # v0.6.0 (D034): plain env (the manifest's; the host overrides
        # declared keys in the thing's env), state folders, tmp, shared asks
        envDeclared = lib.mkOption { type = lib.types.attrsOf lib.types.str; default = { }; internal = true; };
        state = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule { options.mount = lib.mkOption { type = lib.types.str; }; });
          default = { };
        };
        tmp = lib.mkOption { type = lib.types.nullOr (lib.types.either lib.types.bool (lib.types.attrsOf lib.types.int)); default = null; };
        shared = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {
            options = {
              access = lib.mkOption { type = lib.types.enum [ "rw" "ro" ]; default = "rw"; };
              mount = lib.mkOption { type = lib.types.str; };
            };
          });
          default = { };
        };
        # v0.6.0 (D033): host-install switches; (D038) a pinned package to
        # run; (D020) a static site's files
        hostInstall = lib.mkOption {
          type = lib.types.submodule {
            options = {
              loginShell = lib.mkOption { type = lib.types.bool; default = false; };
              nixLd = lib.mkOption { type = lib.types.bool; default = false; };
              unixSockets = lib.mkOption { type = lib.types.bool; default = false; };
            };
          };
          default = { };
        };
        package = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; };
        # v0.6.0 (D039, D042): a separate part's durables and buckets of its thing
        partConsumers = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
        partBuckets = lib.mkOption { type = lib.types.attrsOf (lib.types.enum [ "read" "write" ]); default = { }; };
        # v0.7.0 (D056): a separate part's share of its thing's dep offers
        partDepOffers = lib.mkOption { type = lib.types.attrsOf (lib.types.listOf lib.types.str); default = { }; };
        site = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; };
        # v0.5.0 (D009 point 5): the routes the component serves (path
        # prefixes) and the most exposure it accepts (modules/things/inbound.nix)
        routes = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        exposure = lib.mkOption {
          type = lib.types.enum [ "local" "tailnet" "public" ];
          default = "local";
        };
        # v0.5.0 (D009 point 1): a separate part's own outbound, as it
        # declares it (modules/things/outbound.nix)
        outbound = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        # v0.13.0 (D160): the proxy port a separate part asks for in its own
        # file (not for a part per instance: its instances are the host's)
        outboundPort = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = null;
        };
        # v0.4.0 (bnox D008, bnox-bg D636): a separate part has its own
        # user, hardening and actor (modules/things/parts.nix)
        separate = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        perInstance = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        actorType = lib.mkOption {
          type = lib.types.enum [ "thing" "agent" "person" ];
          default = "thing";
        };
        instances = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Host: the instances of a per-instance part (e.g. persona names).";
        };
        partHardening = lib.mkOption {
          type = lib.types.submodule {
            options = {
              capabilities = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
              writable = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Paths under the part's home it may write (its home itself is always writable).";
              };
              memoryMaxMiB = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
              tasksMax = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
              cpuQuotaPercent = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
              # v0.9.0 (D068): a soft memory limit, swap (0 for none), the OOM
              # score (raise only: 0-1000), CPU weight
              memoryHighMiB = lib.mkOption { type = lib.types.nullOr lib.types.ints.unsigned; default = null; };
              memorySwapMaxMiB = lib.mkOption { type = lib.types.nullOr lib.types.ints.unsigned; default = null; };
              oomScoreAdjust = lib.mkOption { type = lib.types.nullOr (lib.types.ints.between 0 1000); default = null; description = "OOMScoreAdjust: only raised (0-1000), so a thing can never protect itself."; };
              cpuWeight = lib.mkOption { type = lib.types.nullOr (lib.types.ints.between 1 10000); default = null; description = "CPUWeight (1-10000; systemd's default is 100)."; };
              network = lib.mkOption { type = lib.types.enum [ "localhost" "none" ]; default = "localhost"; };
              # v0.5.1 (D010 point 1): the loopback ports the part reaches
              # ("nats" for the broker); null = every loopback port (v0.5.0)
              loopback = lib.mkOption {
                type = lib.types.nullOr (lib.types.listOf (lib.types.either lib.types.port (lib.types.enum [ "nats" ])));
                default = null;
                description = "Loopback ports the part reaches (numbers, \"nats\"); null = every loopback port.";
              };
              # v0.5.1 (D010 point 2): a container part's image user, mapped
              # to the part's user (--userns=keep-id:uid=,gid=)
              imageUid = lib.mkOption {
                type = lib.types.nullOr lib.types.ints.unsigned;
                default = null;
                description = "Container parts: the uid the image runs as; it becomes the part's user on the host. null = container root is the part's user.";
              };
            };
          };
          default = { };
          description = "From .bnox: what the part needs.";
        };
        tighten = lib.mkOption {
          type = lib.types.submodule {
            options = {
              memoryMaxMiB = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
              tasksMax = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
              cpuQuotaPercent = lib.mkOption { type = lib.types.nullOr lib.types.int; default = null; };
              # v0.9.0 (D068): a soft memory limit, swap (0 for none), the OOM
              # score (raise only: 0-1000), CPU weight
              memoryHighMiB = lib.mkOption { type = lib.types.nullOr lib.types.ints.unsigned; default = null; };
              memorySwapMaxMiB = lib.mkOption { type = lib.types.nullOr lib.types.ints.unsigned; default = null; };
              oomScoreAdjust = lib.mkOption { type = lib.types.nullOr (lib.types.ints.between 0 1000); default = null; description = "OOMScoreAdjust: only raised (0-1000), so a thing can never protect itself."; };
              cpuWeight = lib.mkOption { type = lib.types.nullOr (lib.types.ints.between 1 10000); default = null; description = "CPUWeight (1-10000; systemd's default is 100)."; };
              network = lib.mkOption { type = lib.types.nullOr (lib.types.enum [ "none" ]); default = null; };
            };
          };
          default = { };
          description = "Host: tighter limits for a component (never looser; the stricter value wins, D068).";
        };
        reads = lib.mkOption {
          type = lib.types.listOf (lib.types.submodule {
            options = {
              part = lib.mkOption { type = lib.types.str; };
              path = lib.mkOption { type = lib.types.str; };
            };
          });
          default = [ ];
          description = "From .bnox: another separate part's home paths this part reads (never writes).";
        };
        own = lib.mkOption {
          type = lib.types.attrsOf (lib.types.listOf lib.types.str);
          default = { };
          description = "From .bnox: the part actor's cells (publish, subscribe) in the thing's space.";
        };
      };
    };

  thingOptionsModule =
    { name, config, ... }:
    {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        # v0.6.0 (D023): set from the thing's pin; a host may not set it.
        # Only bnox's own fixtures and tests set it directly (fixture = true).
        source = lib.mkOption {
          type = lib.types.str;
          internal = true;
          description = "Where bnox reads the thing's .bnox: its pinned commit (set from the pin).";
        };
        fixture = lib.mkOption {
          type = lib.types.bool;
          default = false;
          internal = true;
          description = "bnox's own fixtures and tests: source set directly, no pin (D023, D026).";
        };
        # v0.6.0 (bnox-bg D648, spec §2): callee -> the contract range it
        # expects ("" = any version)
        # v0.7.0 (D056): or { range; offers; }, the offers it needs granted
        deps = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.either lib.types.str (lib.types.submodule {
              options = {
                range = lib.mkOption { type = lib.types.str; default = ""; };
                offers = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
              };
            })
          );
          default = { };
          description = "Callee host name -> contract range (or { range; offers; }). From .bnox; the host may set it per install, replacing the manifest's (bnox D064).";
        };
        # v0.7.0 (D057): the only host name the thing may have
        fixedName = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; };
        # v0.8.0 (D063): the ports the manifest names; bnox numbers them per
        # host name (bnox.ports.computed); the host may pin a number
        ports = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
        portPins = lib.mkOption {
          type = lib.types.attrsOf lib.types.port;
          default = { };
          description = "Host: a fixed number for a named port of this thing (bnox D063).";
        };
        # v0.3.2 (bnox-bg D630 point 5): versioned deps. A thing's manifest
        # may name the contract version it serves (`contract = 24;`) and the
        # range it accepts from each dependency (`depContracts.bnox_graph =
        # ">=24 <30";`: space-separated >=N >N <=N <N =N or N). Checked at
        # evaluation; a pinned deploy cannot change a manifest (D631), so the
        # check also holds at deploy.
        contract = lib.mkOption {
          type = lib.types.nullOr lib.types.int;
          default = null;
        };
        depsRanges = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          internal = true;
          readOnly = true;
          default = lib.mapAttrs (_: d: if builtins.isString d then d else d.range) config.deps;
        };
        depsOffers = lib.mkOption {
          type = lib.types.attrsOf (lib.types.listOf lib.types.str);
          internal = true;
          readOnly = true;
          default = lib.mapAttrs (_: d: if builtins.isString d then [ ] else d.offers) config.deps;
        };
        secrets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        # v0.5.0 (D009 point 2): the thing's containers run rootless, as the
        # thing's own user, so its traffic is told apart by user. A host
        # setting, not the manifest's: a host turns it off for a thing whose
        # host config still assumes root (root-owned state, root-only proxies)
        # until that thing moves.
        rootless = lib.mkOption {
          type = lib.types.bool;
          default = true;
        };
        # v0.5.0 (D009 point 1): the destinations the thing declares in its
        # manifest (`outbound`); the host's ceiling is bnox.outbound.grants
        outbound = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        # v0.13.0 (D160): the proxy port the thing asks for in its manifest
        outboundPort = lib.mkOption {
          type = lib.types.nullOr lib.types.port;
          default = null;
        };
        # v0.6.0 (D033): the thing's actor registers as a thing or an agent
        actorType = lib.mkOption {
          type = lib.types.enum [ "thing" "agent" ];
          default = "thing";
        };
        # v0.6.0 (D034): plain env (the manifest's; the host overrides
        # declared keys in the thing's env), state folders, tmp, shared asks
        envDeclared = lib.mkOption { type = lib.types.attrsOf lib.types.str; default = { }; internal = true; };
        state = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule { options.mount = lib.mkOption { type = lib.types.str; }; });
          default = { };
        };
        tmp = lib.mkOption { type = lib.types.nullOr (lib.types.either lib.types.bool (lib.types.attrsOf lib.types.int)); default = null; };
        shared = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {
            options = {
              access = lib.mkOption { type = lib.types.enum [ "rw" "ro" ]; default = "rw"; };
              mount = lib.mkOption { type = lib.types.str; };
            };
          });
          default = { };
        };
        # v0.7.0 (D055): sub-folders of one of its state folders it lends
        # read-only to other things, granted by bnox.shares.grants
        shares = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {
            options = {
              state = lib.mkOption { type = lib.types.str; description = "The state folder the share lives in."; };
              path = lib.mkOption { type = lib.types.str; description = "A path inside it, with {reader} and optionally {org}."; };
            };
          });
          default = { };
        };
        env = lib.mkOption { type = lib.types.attrsOf lib.types.str; default = { }; description = "Host: overrides of the env the thing declares (bnox D034)."; };
        # v0.6.0 (D033): agents' keys; kept but stopped; other things'
        # artifacts and host files; (D018) people's keys
        stopped = lib.mkOption { type = lib.types.bool; default = false; description = "Host: installed and keyed, not started at boot or deploy."; };
        usesSlots = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; internal = true; };
        uses = lib.mkOption {
          type = lib.types.attrsOf (lib.types.attrsOf (lib.types.submodule {
            options = {
              thing = lib.mkOption { type = lib.types.str; };
              artifact = lib.mkOption { type = lib.types.str; };
            };
          }));
          default = { };
          description = "Host: uses.<slot>.<name> = { thing; artifact; }, linked read-only at <home>/<slot>/<name>.";
        };
        hostFileDirs = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; internal = true; };
        hostFiles = lib.mkOption { type = lib.types.attrsOf lib.types.path; default = { }; description = "Host: files under the folders the thing declares."; };
        gateway = {
          mode = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "The mode it acts in for people. From .bnox; the host may set it per install (bnox D064). Units are told it as BNOX_GATEWAY_MODE (D065)."; };
          enable = lib.mkOption { type = lib.types.bool; default = false; description = "Host: place the people's keys the packet consents to (bnox D018)."; };
        };
        heldKeys = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; description = "Host: named mode keys the thing holds (consent in the packet's heldBy)."; };
        # v0.6.0 (D038, bnox-bg D657): the release's named artifacts, all from
        # the pinned commit; "contract" and "playbooks" are published by bnox
        artifacts = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {
            options = {
              path = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "A path in the pinned commit, relative to the .bnox folder's parent."; };
              package = lib.mkOption { type = lib.types.nullOr lib.types.str; default = null; description = "packages.<system>.<name> of the thing's flake, built at the pinned commit."; };
            };
          });
          default = { };
        };
        # v0.11.0 (D109 F1, F2; D108): the facets the thing uses, each a JSON
        # file another thing (its hosting thing) defines; published per org
        # at a deploy (modules/nats/facets.nix)
        facets = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submodule {
            options = {
              manifest = lib.mkOption { type = lib.types.str; description = "The facet file: a path in the pinned commit, relative to the .bnox folder's parent, outside .bnox/."; };
              optional = lib.mkOption { type = lib.types.bool; default = false; description = "Skipped with a notice where the hosting thing isn't on the host; else refused (D108)."; };
            };
          });
          default = { };
          description = "From .bnox: facets.<name> = { manifest; optional; } (bnox D109).";
        };
        # v0.6.0 (D046): files outside .bnox/ the manifest reads, so a deploy
        # without a rebuild can refuse when they change
        manifestInputs = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
        # v0.6.0 (D019): the thing's own checks, a package of its flake built at
        # the pinned commit; bnox-validate runs each executable in its bin/
        checks = lib.mkOption {
          type = lib.types.nullOr (lib.types.submodule { options.package = lib.mkOption { type = lib.types.str; }; });
          default = null;
        };
        # v0.10.0 (D082, D083, J021): a further install of another thing.
        # It acts as <installOf>~<suffix> on the broker, serves only `orgs`,
        # and holds no data: the thing's streams, buckets and state are its
        # default install's, per org (spec 2737 §1)
        installOf = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Host: this entry is a further install of the named thing (its default install); null = a thing's default install.";
        };
        suffix = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Host: a further install's name on the broker, <installOf>~<suffix>.";
        };
        orgs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Host: the orgs a further install serves; the default install serves - and every other org.";
        };
        # v0.6.0 (D031): the thing asks for bnox_id's packet; the host grants
        # it in bnox.identity.readers
        identityPacket = lib.mkOption {
          type = lib.types.bool;
          default = false;
        };
        components = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submoduleWith {
            modules = [ componentSubmodule loader.componentSubmodule ];
            specialArgs = {
              thingSource = config.source;
              thingName = name;
              # v0.10.1: the name "{thing}" takes in a component's own cells
              thingCellName = if config.installOf != null then config.installOf else name;
              thingEnable = config.enable;
              # v0.8.0 (D063)
              thingPorts = top.bnox.ports.computed.${name} or { };
            };
          });
          default = { };
        };
      };
    };

  enabledThingsList = lib.mapAttrsToList (
    thingName: thing: thing // { name = thingName; }
  ) (lib.filterAttrs (_: thing: thing.enable) config.bnox.things);

  enabledThingNames = map (thing: thing.name) enabledThingsList;

  enabledComponents = lib.concatMap (
    thing:
    lib.mapAttrsToList (
      compName: comp: comp // {
        thing = thing.name;
        component = compName;
      }
    ) (lib.filterAttrs (_: comp: comp.enable) thing.components)
  ) enabledThingsList;

  depErrors = lib.concatMap (
    thing:
    lib.concatMap (
      dep:
      lib.optional (!builtins.elem dep enabledThingNames)
        "bnox: thing \"${thing.name}\" declares dependency \"${dep}\", but no enabled thing named \"${dep}\" exists"
    ) (builtins.attrNames thing.deps)
  ) enabledThingsList;

  # versioned deps: "<op>N" terms, all must hold; "" is any version
  satisfies =
    range: v:
    lib.all (
      term:
      let
        m = builtins.match "(>=|<=|>|<|=)?([0-9]+)" term;
        op = if m == null then null else builtins.elemAt m 0;
        n = if m == null then 0 else lib.toInt (builtins.elemAt m 1);
      in
      if m == null then false
      else if op == ">=" then v >= n
      else if op == "<=" then v <= n
      else if op == ">" then v > n
      else if op == "<" then v < n
      else v == n
    ) (builtins.filter (t: t != "") (lib.splitString " " range));

  depContractErrors = lib.concatLists (
    map (
      thing:
      lib.mapAttrsToList (
        dep: range:
        let
          depThing = config.bnox.things.${dep} or null;
          enabled = depThing != null && depThing.enable;
        in
        if !enabled || range == "" then
          [ ]
        else if depThing.contract == null then
          [ "bnox: thing \"${thing.name}\" needs ${dep} contract \"${range}\", but ${dep}'s manifest names no contract version" ]
        else if !(satisfies range depThing.contract) then
          [ "bnox: thing \"${thing.name}\" needs ${dep} contract \"${range}\", but ${dep} (${if depThing.pin != null then depThing.pin.tag else "a fixture"}) serves contract ${toString depThing.contract}" ]
        else
          [ ]
      ) thing.depsRanges
    ) enabledThingsList
  );

  # v0.7.0 (D056): the offers a caller needs are granted to the actor that
  # calls: the thing's when it runs a unit of its own, each part's for the
  # offers its file names; a narrower org cover is warned
  natsGrants = config.bnox.nats.grants;
  orgsOf = a: config.bnox.nats.computed.orgsOf a;
  partActorsOf =
    thing: cn: c:
    map (i: if i == null then "${thing.name}-${cn}" else i) (if c.perInstance then c.instances else [ null ]);
  callers =
    thing:
    let
      enabledComps = lib.filterAttrs (_: c: c.enable) thing.components;
      own = lib.any (c: !c.separate) (builtins.attrValues enabledComps);
    in
    # v0.10.0 (D082): a further install has its thing's grants
    lib.optional own { actor = if thing.installOf != null then thing.installOf else thing.name; needs = thing.depsOffers; }
    ++ lib.concatLists (
      lib.mapAttrsToList (cn: c: map (a: { actor = a; needs = c.partDepOffers; part = cn; }) (partActorsOf thing cn c)) (
        lib.filterAttrs (_: c: c.separate) enabledComps
      )
    );
  offerChecks = lib.concatMap (
    thing:
    lib.concatMap (
      k:
      lib.concatLists (
        lib.mapAttrsToList (
          dep: offers:
          map (o: {
            inherit dep o;
            caller = thing.name;
            actor = k.actor;
            grant = lib.findFirst (g: g.owner == dep && g.offer == o) null (natsGrants.${k.actor} or [ ]);
            declared =
              let
                sp = (config.bnox.things.${dep} or { space = null; }).space;
              in
              sp != null && (sp.offers or { }) ? ${o};
          }) offers
        ) k.needs
      )
    ) (callers thing)
  ) (builtins.filter (t: t.hardening.network.nats) enabledThingsList);
  depOfferErrors =
    map (c: "bnox: ${c.caller} needs ${c.dep}'s offer \"${c.o}\", which ${c.dep} does not declare (bnox D056)") (
      builtins.filter (c: builtins.elem c.dep enabledThingNames && !c.declared) offerChecks
    )
    ++ map (c: "bnox: ${c.caller} needs ${c.dep}.${c.o} granted to ${c.actor}: add it to bnox.nats.grants.${c.actor} (bnox D056)") (
      builtins.filter (c: builtins.elem c.dep enabledThingNames && c.declared && c.grant == null) offerChecks
    )
    # a part names only offers its thing needs
    ++ lib.concatMap (
      thing:
      lib.concatLists (
        lib.mapAttrsToList (
          cn: c:
          lib.concatLists (
            lib.mapAttrsToList (
              dep: offers:
              map (o: "bnox: part ${thing.name}.${cn} uses ${dep}'s offer \"${o}\", which ${thing.name}'s deps do not name (bnox D056)") (
                builtins.filter (o: !(builtins.elem o (thing.depsOffers.${dep} or [ ]))) offers
              )
            ) c.partDepOffers
          )
        ) (lib.filterAttrs (_: c: c.enable) thing.components)
      )
    ) enabledThingsList;
  depOfferWarnings = lib.concatMap (
    c:
    let
      covered = if c.grant.orgs == "own" then orgsOf c.actor else c.grant.orgs;
      missing = builtins.filter (x: !(builtins.elem x covered)) (orgsOf c.actor);
    in
    # a grant of no org ("-": the offer has no org slot) covers nothing to
    # narrow (v0.7.1, bnox-gm's G2)
    lib.optional (missing != [ ] && !(builtins.elem "*" covered) && covered != [ "-" ])
      "bnox: ${c.caller} needs ${c.dep}.${c.o}; its grant to ${c.actor} leaves out the org(s) ${lib.concatStringsSep ", " missing} (bnox D056)"
  ) (builtins.filter (c: c.grant != null) offerChecks);

  # v0.7.0 (D057): a fixed name is the only host name
  fixedNameErrors = map (t: "bnox: \"${t.name}\" may only be installed as \"${t.fixedName}\" (its manifest's fixedName, bnox D057)") (
    # v0.10.0 (D082): a further install of the fixed name is that thing
    builtins.filter (t: t.fixedName != null && t.fixedName != t.name && t.installOf != t.fixedName) enabledThingsList
  );
  depContractErrorsFlat = lib.concatLists depContractErrors;

  portUsers = builtins.filter (comp: comp.ingressPort != null) enabledComponents;
  portGroups = lib.groupBy (comp: toString comp.ingressPort) portUsers;
  # ---- v0.8.0 (D063): named ports ------------------------------------------
  # sorted by thing, then name; pinned ones keep their number, the rest take
  # the next free one from the base
  wantedPorts = lib.sort (a: b: if a.thing == b.thing then a.name < b.name else a.thing < b.thing) (
    lib.concatMap (t: map (n: { thing = t.name; name = n; pin = t.portPins.${n} or null; }) t.ports) enabledThingsList
  );
  pinnedNumbers = builtins.filter (n: n != null) (map (w: w.pin) wantedPorts);
  nextFree = n: if builtins.elem n pinnedNumbers then nextFree (n + 1) else n;
  assignedPorts =
    (builtins.foldl' (
      acc: w:
      if w.pin != null then
        acc // { out = acc.out ++ [ (w // { port = w.pin; }) ]; }
      else
        let n = nextFree acc.next; in { next = n + 1; out = acc.out ++ [ (w // { port = n; }) ]; }
    ) { next = top.bnox.ports.base; out = [ ]; } wantedPorts).out;
  portsComputed = lib.mapAttrs (_: ws: builtins.listToAttrs (map (w: lib.nameValuePair w.name w.port) ws)) (
    lib.groupBy (w: w.thing) assignedPorts
  );
  proxyPorts = builtins.attrValues (top.bnox.egress.computed.ports or { });
  namedPortErrors =
    lib.concatMap (
      t:
      map (n: "bnox: ${t.name} names port \"${n}\": a port name is lowercase letters, digits, - and _ (bnox D063)") (
        builtins.filter (n: builtins.match "[a-z0-9_-]+" n == null) t.ports
      )
      ++ map (n: "bnox: bnox.things.${t.name}.portPins.${n}: ${t.name} names no port \"${n}\" (bnox D063)") (
        builtins.filter (n: !(builtins.elem n t.ports)) (builtins.attrNames t.portPins)
      )
    ) enabledThingsList
    ++ lib.concatLists (
      lib.mapAttrsToList (
        port: ws:
        lib.optional (builtins.length ws > 1) "bnox: named port ${port} is given to ${lib.concatMapStringsSep ", " (w: "${w.thing}.${w.name}") ws} (bnox D063)"
      ) (lib.groupBy (w: toString w.port) assignedPorts)
    )
    ++ map (w: "bnox: named port ${w.thing}.${w.name} (${toString w.port}) is an outbound proxy's port (bnox D063)") (
      builtins.filter (w: builtins.elem w.port proxyPorts) assignedPorts
    );

  portCollisions = lib.concatMap (
    port:
    let users = portGroups.${port}; in
    lib.optional (builtins.length users > 1)
      (
        "bnox: ingressPort ${port} declared by multiple enabled components: "
        + lib.concatMapStringsSep ", " (u: "${u.thing}.${u.component}") users
      )
  ) (builtins.attrNames portGroups);

  subjectUsers = builtins.filter (comp: comp.natsSubject != null) enabledComponents;
  subjectGroups = lib.groupBy (comp: comp.natsSubject) subjectUsers;
  subjectCollisions = lib.concatMap (
    subject:
    let users = subjectGroups.${subject}; in
    lib.optional (builtins.length users > 1)
      (
        "bnox: natsSubject \"${subject}\" declared by multiple enabled components: "
        + lib.concatMapStringsSep ", " (u: "${u.thing}.${u.component}") users
      )
  ) (builtins.attrNames subjectGroups);
in
{
  imports = [
    ./user.nix
    ./pins.nix
    ./parts.nix
    ./outbound.nix
    ./inbound.nix
    ./declared.nix
    ./agents.nix
    ./order.nix
    ./backup.nix
    ./units.nix
    ./runtimes/default.nix
    loader.topLevel
  ];

  # v0.8.0 (D063)
  options.bnox.ports = {
    base = lib.mkOption {
      type = lib.types.port;
      default = 19000;
      description = "Named ports are numbered from here, by thing and name (bnox D063).";
    };
    computed = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.port);
      internal = true;
      readOnly = true;
      default = portsComputed;
      description = "Each thing's named ports: thing -> name -> number.";
    };
  };

  options.bnox.things = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule [
        thingOptionsModule
        hardening.overrideModule
        loader.thingSubmodule
      ]
    );
    default = { };
  };

  config.assertions = map (
    msg: {
      assertion = false;
      message = msg;
    }
  ) (depErrors ++ depContractErrorsFlat ++ depOfferErrors ++ fixedNameErrors ++ portCollisions ++ subjectCollisions ++ namedPortErrors);
  config.warnings = depOfferWarnings;
}
