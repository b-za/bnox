{ lib }:
let
  readManifest =
    source:
    let p = "${source}/.bnox/thing.nix";
    in if builtins.pathExists p then import p else { };

  # v0.5.1 (bnox D011): "{thing}" in a manifest's cells is the host's name
  # for the thing, so one repo and tag can run under several names (each
  # its own owner on the grammar)
  expandThing =
    thingName: v:
    if builtins.isString v then
      builtins.replaceStrings [ "{thing}" ] [ thingName ] v
    else if builtins.isList v then
      map (expandThing thingName) v
    else if builtins.isAttrs v then
      lib.mapAttrs (_: expandThing thingName) v
    else
      v;

  thingSubmodule =
    { name, config, ... }:
    let
      manifest = if config.enable then readManifest config.source else { };
    in
    {
      config = lib.mkIf config.enable {
        deps = lib.mkDefault (manifest.deps or { });
        fixedName = lib.mkDefault (manifest.fixedName or null);
        ports = lib.mkDefault (manifest.ports or [ ]);
        contract = lib.mkDefault (manifest.contract or null);
        secrets = lib.mkDefault (manifest.secrets or [ ]);
        hardening.network.nats = lib.mkDefault (manifest.nats or false);
        # v0.4.0 (bnox D008): the thing's space on the broker's grammar
        # v0.10.1 (b-za/bghub#3, 7853759704): on the grammar "{thing}" names
        # the thing, so a further install's cells (and offers) take its
        # default install's name; ownCellFor then puts the install's actor in
        # the actor slot. Outbound, routes, env and state keep the entry's name.
        space = lib.mkDefault (expandThing (if config.installOf != null then config.installOf else name) (manifest.space or null));
        # v0.5.0 (bnox D009): the thing's outbound destinations
        outbound = lib.mkDefault (expandThing name (manifest.outbound or [ ]));
        # v0.13.0 (D160): the proxy port it asks for
        outboundPort = lib.mkDefault (manifest.outboundPort or null);
        actorType = lib.mkDefault (manifest.actorType or "thing");
        identityPacket = lib.mkDefault (manifest.identityPacket or false);
        artifacts = lib.mkDefault (manifest.artifacts or { });
        checks = lib.mkDefault (manifest.checks or null);
        manifestInputs = lib.mkDefault (manifest.manifestInputs or [ ]);
        # v0.11.0 (D109): the facets it uses
        facets = lib.mkDefault (manifest.facets or { });
        envDeclared = lib.mkDefault (expandThing name (manifest.env or { }));
        state = lib.mkDefault (expandThing name (manifest.state or { }));
        tmp = lib.mkDefault (manifest.tmp or null);
        shared = lib.mkDefault (manifest.shared or { });
        shares = lib.mkDefault (manifest.shares or { });
        usesSlots = lib.mkDefault (builtins.attrNames (manifest.uses or { }));
        hostFileDirs = lib.mkDefault (manifest.hostFiles or [ ]);
        gateway.mode = lib.mkDefault ((manifest.gateway or { }).mode or null);
      };
    };

  componentSubmodule =
    { name, thingSource, thingEnable, thingName, thingCellName, thingPorts, ... }:
    let
      # v0.8.0 (D063): "{port:<name>}" is the thing's number for that name
      port =
        v:
        let
          m = if builtins.isString v then builtins.match "\\{port:([^}]*)}" v else null;
          n = builtins.head m;
        in
        if m == null then v
        else thingPorts.${n} or (throw "bnox: ${thingName}.${name} uses {port:${n}}, which ${thingName}'s manifest does not name in ports (bnox D063)");
      manifest = if thingEnable then readManifest thingSource else { };
      manifestComponents = manifest.components or [ ];
      inManifest = builtins.elem name manifestComponents;
      compPath = "${thingSource}/.bnox/${name}.nix";
      hasFile = builtins.pathExists compPath;
      loadable = thingEnable && inManifest && hasFile;
      comp = if hasFile then import compPath else { };
    in
    {
      config = lib.mkIf loadable {
        shape = lib.mkDefault comp.shape;
        runtime = lib.mkDefault (comp.runtime or "container");
        ingressPort = lib.mkDefault (port (comp.ingressPort or null));
        natsSubject = lib.mkDefault (comp.natsSubject or null);
        secrets = lib.mkDefault (comp.secrets or [ ]);
        execStart = lib.mkDefault (comp.execStart or null);
        # v0.4.0 (bnox D008, bnox-bg D636): separate parts
        separate = lib.mkDefault (comp.separate or false);
        perInstance = lib.mkDefault (comp.perInstance or false);
        actorType = lib.mkDefault (comp.actorType or "thing");
        partHardening = lib.mkDefault (
          let h = comp.hardening or { }; in
          h // lib.optionalAttrs ((h.loopback or null) != null) { loopback = map port h.loopback; }
        );
        reads = lib.mkDefault (comp.reads or [ ]);
        own = lib.mkDefault (expandThing thingCellName (comp.own or { }));
        outbound = lib.mkDefault (expandThing thingName (comp.outbound or [ ]));
        outboundPort = lib.mkDefault (comp.outboundPort or null);
        routes = lib.mkDefault (expandThing thingName (comp.routes or [ ]));
        exposure = lib.mkDefault (comp.exposure or "local");
        envDeclared = lib.mkDefault (expandThing thingName (comp.env or { }));
        state = lib.mkDefault (expandThing thingName (comp.state or { }));
        tmp = lib.mkDefault (comp.tmp or null);
        shared = lib.mkDefault (comp.shared or { });
        hostInstall = lib.mkDefault (comp.hostInstall or { });
        package = lib.mkDefault (comp.package or null);
        partConsumers = lib.mkDefault (comp.consumers or [ ]);
        partBuckets = lib.mkDefault (comp.buckets or { });
        partDepOffers = lib.mkDefault (comp.depOffers or { });
        site = lib.mkDefault (comp.site or null);
      };
    };

  topLevel =
    { config, ... }:
    let
      enabledThings = lib.mapAttrsToList (n: v: { name = n; value = v; })
        (lib.filterAttrs (_: t: t.enable) config.bnox.things);

      messages = lib.concatMap (
        thing:
        let
          thingName = thing.name;
          source = thing.value.source;
          manifestPath = "${source}/.bnox/thing.nix";
          hasManifest = builtins.pathExists manifestPath;
          manifest = if hasManifest then import manifestPath else { };
          manifestComponents = manifest.components or [ ];
          hostComponents = builtins.attrNames thing.value.components;

          manifestMsg = lib.optional (!hasManifest)
            "bnox: thing \"${thingName}\" is enabled but has no .bnox/thing.nix at \"${source}/.bnox/\" (expected the thing-intrinsic manifest per Q9.5)";

          compMsgs = lib.concatMap (
            compName:
            if !builtins.elem compName manifestComponents then
              [ "bnox: host declares component \"${compName}\" on thing \"${thingName}\", but \"${compName}\" is not in the thing's .bnox manifest (${builtins.toJSON manifestComponents})" ]
            else if !builtins.pathExists "${source}/.bnox/${compName}.nix" then
              [ "bnox: thing \"${thingName}\" manifest lists component \"${compName}\" but \"${source}/.bnox/${compName}.nix\" is missing" ]
            else
              [ ]
          ) hostComponents;
        in
        manifestMsg ++ compMsgs
      ) enabledThings;
    in
    {
      config.assertions = map (msg: { assertion = false; message = msg; }) messages;
    };
in
{
  inherit topLevel thingSubmodule componentSubmodule;
}
