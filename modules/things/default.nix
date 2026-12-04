{ lib, config, ... }:
let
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
        domain = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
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
        source = lib.mkOption {
          type = lib.types.str;
        };
        branch = lib.mkOption {
          type = lib.types.str;
          default = "main";
        };
        deps = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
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
        depContracts = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
        };
        secrets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
        };
        components = lib.mkOption {
          type = lib.types.attrsOf (lib.types.submoduleWith {
            modules = [ componentSubmodule loader.componentSubmodule ];
            specialArgs = {
              thingSource = config.source;
              thingName = name;
              thingEnable = config.enable;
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
    ) thing.deps
  ) enabledThingsList;

  # versioned deps: "<op>N" terms, all must hold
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

  depContractErrors = lib.concatMap (
    thing:
    lib.concatMap (
      dep:
      let
        range = thing.depContracts.${dep};
        depThing = config.bnox.things.${dep} or null;
        enabled = depThing != null && depThing.enable;
      in
      if !builtins.elem dep thing.deps then
        [ "bnox: thing \"${thing.name}\" sets depContracts.${dep}, but \"${dep}\" is not in its deps" ]
      else if !enabled then
        [ ] # depErrors reports it
      else if depThing.contract == null then
        [ "bnox: thing \"${thing.name}\" needs ${dep} contract \"${range}\", but ${dep}'s manifest names no contract version" ]
      else if !(satisfies range depThing.contract) then
        [ "bnox: thing \"${thing.name}\" needs ${dep} contract \"${range}\", but ${dep} (${if depThing.pin != null then depThing.pin.tag else "unpinned"}) serves contract ${toString depThing.contract}" ]
      else
        [ ]
    ) (builtins.attrNames thing.depContracts)
  ) enabledThingsList;

  portUsers = builtins.filter (comp: comp.ingressPort != null) enabledComponents;
  portGroups = lib.groupBy (comp: toString comp.ingressPort) portUsers;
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
    ./shapes/default.nix
    ./runtimes/default.nix
    loader.topLevel
  ];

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
  ) (depErrors ++ depContractErrors ++ portCollisions ++ subjectCollisions);
}
