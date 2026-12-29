# Evaluation tests for v0.4.0's broker and separate parts (bnox D008).
# `nix flake check` builds checks.<linux>.broker, which fails naming every
# expectation that does not hold. Evaluated only: nothing runs.
{ nixpkgs, bnoxModule, system }:
let
  lib = nixpkgs.lib;
  fx = ../fixtures/broker;

  host =
    extra:
    nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        bnoxModule
        {
          networking.hostName = "broker-test";
          system.stateVersion = "26.05";
          fileSystems."/" = { device = "/dev/null"; fsType = "ext4"; };
          boot.loader.grub.enable = false;
          bnox.nats.root = "test";
          bnox.nats.storeMax = "20GiB";
          bnox.things.shop = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; components.front = { }; };
          bnox.things.agentbox = {
            enable = true;
            fixture = true; source = "${fx}/agentbox";
            components.proxy = { };
            components.sandbox.instances = [ "kiem" ];
          };
          bnox.things.p_kiem = { enable = true; fixture = true; source = "${fx}/persona"; components.main = { }; components.sandbox = { }; };
          bnox.things.p_zed = { enable = true; fixture = true; source = "${fx}/persona"; components.main = { }; components.sandbox = { }; };
          bnox.nats.host = {
            splits.command.echo = { };
            splits.event.echo = { };
            offers.echo = {
              publish = [ "command.{actor}.{org}.host.echo.>" ];
              subscribe = [ "event.{actor}.{org}.host.echo.>" ];
            };
          };
          bnox.nats.actors = {
            echo = {
              type = "host";
              consume = [ "host-command-echo" ];
              own.publish = [ "event.*.*.host.echo.>" ];
            };
          };
          # v0.6.0: persons, modes and every actor's orgs from bnox_id's packet
          bnox.identity.packet = "${fx}/packet.json";
          bnox.users.bh = { keys = [ ]; };
          bnox.things.che = {
            enable = true; fixture = true; source = "${fx}/agent"; components.main = { };
            uses.plugins.shop = { thing = "shop"; artifact = "plugin"; };
            hostFiles."briefs/shop.md" = "${fx}/shop/playbooks/buy.md";
            heldKeys = [ "bh_mcp" ];
            stopped = true;
          };
          bnox.things.gw = { enable = true; fixture = true; source = "${fx}/gateway"; components.main = { }; gateway.enable = true; };
          bnox.fixtures.echo.enable = true;
          bnox.validate.checks = [ (nixpkgs.legacyPackages.${system}.writeShellScriptBin "host-ok" "exit 0") ];
          bnox.things.allparts = { enable = true; fixture = true; source = "${fx}/allparts"; components.worker = { }; };
          bnox.things.caller = { enable = true; fixture = true; source = "${fx}/caller"; components.main = { }; };
          bnox.things.site = { enable = true; fixture = true; source = "${fx}/site"; components.web = { }; };
          bnox.inbound.grants = [ { thing = "site"; component = "web"; host = "site.test"; level = "public"; } ];
          bnox.nats.grants = {
            bh = [ { owner = "shop"; offer = "buyer"; orgs = "own"; } ];
            antonie = [ { owner = "shop"; offer = "buyer"; orgs = [ "*" ]; } ];
            che = [
              { owner = "host"; offer = "echo"; }
              { owner = "shop"; offer = "buyer"; orgs = [ "bg" "speirs" ]; }
            ];
            kiem = [ { owner = "shop"; offer = "buyer"; orgs = [ "bg" ]; } ];
            p_kiem = [ { owner = "shop"; offer = "watch"; orgs = "own"; } ];
            # v0.7.0 (D056): caller needs shop.buyer
            caller = [ { owner = "shop"; offer = "buyer"; orgs = "own"; } ];
          };
          # v0.8.0 (D062): caller holds the backup actor's key
          bnox.nats.backup = { reader = "caller"; owners = [ "shop" ]; streams = [ "agentbox-command-tasks" ]; buckets = [ "agentbox-notes" ]; };
        }
        extra
      ];
    };

  good = (host { }).config;
  backupBad = (host {
    bnox.nats.backup = lib.mkForce { reader = "nope"; owners = [ "ghost" ]; streams = [ "x-event-main" ]; buckets = [ "y-z" ]; };
  }).config;
  # v0.10.0 (D082, J021): further installs: shop_v2 serves speirs for
  # shop; caller_s serves bg for caller (a grantee)
  inst = (host {
    bnox.things.shop_v2 = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; installOf = "shop"; suffix = "v2"; orgs = [ "speirs" ]; };
    bnox.things.caller_s = { enable = true; fixture = true; source = "${fx}/caller"; components.main = { }; installOf = "caller"; suffix = "s"; orgs = [ "bg" ]; };
  }).config;
  # v0.10.0 (D082, J021): a second registry; its actors act as <name>~scratch
  regs = (host {
    bnox.identity.packet = lib.mkForce null;
    bnox.identity.packets = [ { packet = "${fx}/packet.json"; } { packet = "${fx}/packet-scratch.json"; suffix = "scratch"; } ];
    bnox.things.shop_scratch = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; installOf = "shop"; suffix = "scratch"; orgs = [ "scratch" ]; };
    # v0.10.2 (D104): a further install in the suffixed registry calls
    # another, through its thing's one grant (its orgs and "-")
    bnox.things.caller_scratch = { enable = true; fixture = true; source = "${fx}/caller"; components.main = { }; installOf = "caller"; suffix = "scratch"; orgs = [ "scratch" ]; };
    bnox.nats.grants.caller = lib.mkForce [ { owner = "shop"; offer = "buyer"; orgs = [ "*" "-" ]; } ];
  }).config;
  regsBad = (host {
    bnox.identity.packet = lib.mkForce null;
    bnox.identity.packets = [ { packet = "${fx}/packet.json"; } { packet = "${fx}/packet.json"; suffix = "Two"; } { packet = "${fx}/packet-scratch.json"; } ];
  }).config;
  # v0.10.0 (D078): a swap of shop's bg events to generation 2
  swap = (host { bnox.nats.map."shop-event-main".bg.generation = 2; bnox.nats.map.keepDays = 7; }).config;
  swapBad = (host { bnox.nats.map."shop-event-main".nope.generation = 1; bnox.nats.map."ghost-event-main".bg.generation = 1; }).config;
  instBad = (host {
    bnox.things.shop_a = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; installOf = "shop"; suffix = "a"; orgs = [ "speirs" "-" ]; };
    bnox.things.shop_b = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; installOf = "shop"; suffix = "a"; orgs = [ "speirs" "nope" ]; };
    bnox.things.shop_c = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; installOf = "ghost"; suffix = "c"; orgs = [ "bg" ]; };
  }).config;
  # v0.12.0 (D152, D153): the backup read helper's grants
  keeperThing = { enable = true; fixture = true; source = "${fx}/keeper"; components.main = { }; };
  bkGrants = (host {
    bnox.things.keeper = keeperThing;
    bnox.shared.folders.media = { org = "bg"; };
    bnox.nats.backup.state = [ "keeper" ];
    bnox.nats.backup.shared = [ "media" ];
    bnox.nats.backup.slots = [ "keeper/api_key" ];
    bnox.nats.backup.stop = [ "keeper-main.service" ];
  }).config;
  bkGrantsBad = (host {
    bnox.things.keeper = keeperThing;
    bnox.nats.backup.state = [ "keeper.nope" "ghost" ];
    bnox.nats.backup.shared = [ "nofolder" ];
    bnox.nats.backup.slots = [ "keeper/nokey" "keeper" ];
    bnox.nats.backup.stop = [ "sshd.service" ];
  }).config;
  bkGrantsHost = (host {
    bnox.things.keeper = keeperThing;
    bnox.nats.backup = lib.mkForce { reader = "host"; owners = [ "shop" ]; streams = [ ]; buckets = [ ]; state = [ "keeper" ]; };
  }).config;
  # v0.12.0 (D148 item 1): coverage of a published backup facet
  bkCov = (host {
    bnox.things.backuphost = { enable = true; fixture = true; source = "${fx}/backuphost"; components.main = { }; };
    bnox.things.bkuser = { enable = true; fixture = true; source = "${fx}/bkuser"; components.main = { }; };
    bnox.nats.backup = lib.mkForce { reader = "caller"; owners = [ ]; streams = [ "bkuser-event-main" ]; buckets = [ "bkuser-notes" ]; state = [ "bkuser.db" ]; };
  }).config;
  # v0.12.0 (D140, D073, D074): the restore actor, its switch, the scratch broker
  rsHost = (host {
    bnox.things.keeper = keeperThing;
    bnox.nats.restore.reader = "keeper";
    bnox.nats.scratch.enable = true;
  }).config;
  rsWrite = (host {
    bnox.things.keeper = keeperThing;
    bnox.things.bkuser = { enable = true; fixture = true; source = "${fx}/bkuser"; components.main = { }; };
    bnox.nats.restore.reader = "bkuser";
    bnox.nats.backup.state = [ "keeper.db" ];
    bnox.nats.backup.slots = [ "keeper/api_key" ];
  }).config;
  rsSameReader = (host { bnox.nats.restore.reader = "caller"; }).config;
  rsScratchOnly = (host { bnox.nats.scratch.enable = true; }).config;
  rsNope = (host { bnox.nats.restore.reader = "nope"; }).config;
  noBackupIds = (host { bnox.nats.backup = lib.mkForce { reader = null; owners = [ ]; streams = [ ]; buckets = [ ]; }; }).config.bnox.nats.computed.identities;
  bkMsg = cfg: m: lib.any (a: !a.assertion && lib.hasInfix m a.message) cfg.assertions;
  # v0.9.2 (D087, J023): the backup actor with no reader, its key root-only
  hostReader = (host {
    bnox.nats.backup = lib.mkForce { reader = "host"; owners = [ "shop" ]; streams = [ ]; buckets = [ ]; };
  }).config;
  # v0.11.0 (D109, D108): facets. graphhost hosts the graph facet;
  # facetuser uses it, and an optional backup facet no thing hosts
  facetThings = {
    bnox.things.graphhost = { enable = true; fixture = true; source = "${fx}/graphhost"; components.main = { }; };
    bnox.things.facetuser = { enable = true; fixture = true; source = "${fx}/facetuser"; components.main = { }; };
  };
  fac = (host facetThings).config;
  facInst = (host (lib.recursiveUpdate facetThings {
    bnox.things.facetuser_s = { enable = true; fixture = true; source = "${fx}/facetuser"; components.main = { }; installOf = "facetuser"; suffix = "s"; orgs = [ "speirs" ]; };
  })).config;
  facNoHost = (host {
    bnox.things.facetuser = { enable = true; fixture = true; source = "${fx}/facetuser"; components.main = { }; };
  }).config;
  facBad = (host (lib.recursiveUpdate facetThings {
    bnox.things.facetuser.facets = lib.mkForce {
      graph = { manifest = ".bnox/thing.nix"; };
      backup = { manifest = "graph/manifest.json"; };
      third = { manifest = "nope.json"; optional = true; };
    };
    bnox.things.graphhost.artifacts = lib.mkForce { "facet-graph" = { path = "facets/graph.json"; }; "facet-third" = { path = "facets/missing.json"; }; };
  })).config;
  facPlan = fac.bnox.facets.computed.plan;
  # pinned (a fake pin, as pinnedChe): its deploy reads, checks and publishes
  facPinned = (host (lib.recursiveUpdate facetThings {
    bnox.pins.file = "${fx}/pins-facet.json";
    bnox.pins.repoPath = "hosts/test/pins.json";
    bnox.things.facetuser.fixture = lib.mkForce false;
  })).config;
  # v0.11.1 (LQ3I): a pinned further install's deploy writes its org keys
  facInstPinned = (host (lib.recursiveUpdate facetThings {
    bnox.pins.file = "${fx}/pins-facet-inst.json";
    bnox.pins.repoPath = "hosts/test/pins.json";
    bnox.things.facetuser.fixture = lib.mkForce false;
    bnox.things.facetuser_s = { enable = true; fixture = false; source = "${fx}/facetuser"; components.main = { }; installOf = "facetuser"; suffix = "s"; orgs = [ "speirs" ]; };
  })).config;

  # v0.11.2 (D146): a narHash with junk after it is refused
  badHash = (host (lib.recursiveUpdate facetThings {
    bnox.pins.file = "${fx}/pins-badhash.json";
    bnox.pins.repoPath = "hosts/test/pins.json";
    bnox.things.facetuser.fixture = lib.mkForce false;
  })).config;

  bad = (host {
    bnox.things.rogue = { enable = true; fixture = true; source = "${fx}/rogue"; components.main = { }; };
    bnox.nats.actors.shop = { }; # a host service with a thing's name
  }).config;

  cycle = (host {
    bnox.things.loopa = { enable = true; fixture = true; source = "${fx}/loopa"; components.main = { }; };
    bnox.things.loopb = { enable = true; fixture = true; source = "${fx}/loopb"; components.main = { }; };
  }).config;
  partsBad = (host {
    bnox.things.agentbox.components.sandbox.partConsumers = lib.mkForce [ "nope" ];
    bnox.things.agentbox.components.sandbox.partBuckets = lib.mkForce { nope = "read"; };
  }).config;
  gwc = (host {
    bnox.identity.packet = lib.mkForce "${fx}/packet-gwc.json";
    bnox.things.gwc = { enable = true; fixture = true; source = "${fx}/gateway-container"; components.main = { }; gateway.enable = true; };
  }).config;
  keysBad = (host { bnox.things.gw.heldKeys = [ "bh_admin" ]; }).config;
  # v0.8.2 (D064, D065): two installs of one gateway repo; the host sets the
  # second's callees and mode (plain values over the manifest's)
  perInstall = (host {
    bnox.identity.packet = lib.mkForce "${fx}/packet-d064.json";
    bnox.things.gw2 = {
      enable = true; fixture = true; source = "${fx}/gateway"; components.main = { };
      gateway.enable = true; gateway.mode = "admin";
      deps = { shop = ">=3 <4"; };
    };
  }).config;
  perInstallBad = (host {
    bnox.identity.packet = lib.mkForce "${fx}/packet-d064.json";
    bnox.things.gw2 = {
      enable = true; fixture = true; source = "${fx}/gateway"; components.main = { };
      gateway.enable = true; gateway.mode = "mcp";
      deps = { nope = ""; };
    };
  }).config;
  # v0.8.1 (D066): a person's grant on "-" (no org) stays their modes' too
  dash = (host {
    bnox.nats.grants.bh = lib.mkForce [ { owner = "shop"; offer = "buyer"; orgs = [ "-" "bg" "speirs" ]; } ];
  }).config;
  agentsBad = (host {
    bnox.things.che.uses.toys.x = { thing = "shop"; artifact = "plugin"; };
    bnox.things.che.hostFiles."../etc/passwd" = "${fx}/shop/playbooks/buy.md";
  }).config;
  # v0.6.0: the removed options and an unpinned thing
  # D015: storage
  tight = (host { bnox.nats.storeMax = lib.mkForce "10GiB"; }).config;
  tightWarn = (host { bnox.nats.storeMax = lib.mkForce "10GiB"; bnox.nats.storeFit = "warn"; }).config;
  noMax = (host { bnox.nats.storeMax = lib.mkForce null; }).config;
  # v0.6.0: a broken packet and grants against it
  packetBad = (host {
    bnox.identity.packet = lib.mkForce "${fx}/packet-bad.json";
  }).config;
  grantsBad = (host {
    bnox.nats.grants.bh = lib.mkForce [ { owner = "shop"; offer = "buyer"; orgs = [ "speirs" ]; } ];
    bnox.nats.grants.antonie = lib.mkForce [
      { owner = "shop"; offer = "buyer"; orgs = [ "bg" ]; }
      { owner = "shop"; offer = "buyer"; orgs = [ "zz" ]; }
    ];
    bnox.nats.grants.bh_admin = [ { owner = "shop"; offer = "buyer"; } ];
    bnox.identity.readers = [ "shop" ];
  }).config;
  removed = (host {
    bnox.nats.legacy.old.publish = [ "agenthub.old.>" ];
    bnox.nats.validate.storedSubjects = [ "agenthub.x.>" ];
    bnox.things.loose = { enable = true; source = "${fx}/shop"; components.main = { }; };
  }).config;
  # v0.7.0 (D056, D057)
  noGrant = (host { bnox.nats.grants.caller = lib.mkForce [ ]; }).config;
  # che (bg, speirs) needs shop.buyer, granted for bg only
  narrow = (host {
    bnox.things.che.deps = lib.mkForce { shop = { offers = [ "buyer" ]; }; };
    bnox.nats.grants.che = lib.mkForce [ { owner = "host"; offer = "echo"; } { owner = "shop"; offer = "buyer"; orgs = [ "bg" ]; } ];
  }).config;
  # a grant of no org ("-") is not narrowed
  noOrg = (host { bnox.nats.grants.caller = lib.mkForce [ { owner = "shop"; offer = "buyer"; } ]; }).config;
  undeclared = (host { bnox.things.caller.deps = lib.mkForce { shop = { range = ">=3 <4"; offers = [ "buyer" "nope" ]; }; }; }).config;
  partNeeds = (host {
    bnox.things.allparts.deps = lib.mkForce { shop = { offers = [ "buyer" ]; }; };
    bnox.things.allparts.components.worker.partDepOffers = { shop = [ "buyer" "watch" ]; };
  }).config;
  renamed = (host {
    bnox.things.caller.enable = lib.mkForce false;
    bnox.things.caller2 = { enable = true; fixture = true; source = "${fx}/caller"; components.main = { }; };
  }).config;
  # v0.6.4: more things kept stopped — a callee (shop, which caller wants)
  # and a thing with a separate part (agentbox)
  stoppedMore = (host {
    bnox.things.shop.stopped = true;
    bnox.things.agentbox.stopped = true;
  }).config;
  # v0.6.4: che pinned (a fake pin: its source stays the fixture's, so only
  # its units are read, never its assertions, which would fetch the pin)
  pinnedChe = (host {
    bnox.pins.file = "${fx}/pins.json";
    bnox.pins.repoPath = "hosts/test/pins.json";
    bnox.things.che.fixture = lib.mkForce false;
    bnox.things.che.source = lib.mkForce "${fx}/agent";
  }).config;
  # nothing pulls in a stopped unit: no unit or target Wants, Requires,
  # Requisite, BindsTo or Upholds it, and it is wanted by nothing
  pulls = u: (u.wants or [ ]) ++ (u.requires or [ ]) ++ (u.requisite or [ ]) ++ (u.bindsTo or [ ]) ++ (u.upholds or [ ]);
  pulledBy = u: (u.wantedBy or [ ]) ++ (u.requiredBy or [ ]) ++ (u.upheldBy or [ ]);
  noPull =
    c:
    let
      stopped = c.bnox.computed.stoppedUnits;
      units = builtins.attrValues c.systemd.services ++ builtins.attrValues c.systemd.targets
        ++ builtins.attrValues c.systemd.paths ++ builtins.attrValues c.systemd.timers ++ builtins.attrValues c.systemd.sockets;
    in
    stopped != [ ]
    && lib.all (s: c.systemd.services ? ${s} && pulledBy c.systemd.services.${s} == [ ]) stopped
    && !(lib.any (u: lib.any (x: builtins.elem (lib.removeSuffix ".service" x) stopped) (pulls u)) units);
  allErrors = c: map (a: a.message) (builtins.filter (a: !a.assertion) c.assertions);
  anyErr = c: frag: lib.any (m: lib.hasInfix frag m) (allErrors c);

  bnoxErrors = c: map (a: a.message) (builtins.filter (a: !a.assertion && lib.hasPrefix "bnox" a.message) c.assertions);
  ids = good.bnox.nats.computed.identities;
  streamNames = map (s: s.name) good.bnox.nats.computed.streams;
  has = l: x: builtins.elem x l;
  anyMsg = c: frag: lib.any (m: lib.hasInfix frag m) (bnoxErrors c);
  svc = good.systemd.services."agentbox-sandbox-kiem".serviceConfig;

  expectations = {
    # v0.11.0 (D109, D108): facets
    "facets: a used, hosted facet passes evaluation and is in the plan" =
      !(anyErr fac "D109") && !(anyErr fac "D108")
      && facPlan.facets.graph.host == "graphhost"
      && lib.hasSuffix "/facets/graph-manifest.schema.json" facPlan.facets.graph.schema
      && facPlan.installs.facetuser == {
        thing = "facetuser"; default = true; orgs = [ "-" ]; facets = [ "graph" ];
        self = { streams = [ "event.main" ]; buckets = [ ]; state = [ ]; };
      }
      && map (f: f.keys) fac.bnox.facets.computed.files == [ [ "facetuser.facet.graph" ] ];
    "facets: an optional facet no thing hosts is skipped with a notice (D108)" =
      lib.any (w: lib.hasInfix "facetuser's optional facet backup is skipped" w) fac.warnings
      && !(facPlan.installs.facetuser.facets != [ "graph" ]);
    "facets: bnox-nats-facets checks and publishes after the space units" =
      let u = fac.systemd.services.bnox-nats-facets; in
      lib.hasInfix "bnox-facet check -plan" u.script
      && lib.hasInfix "cp \"$f\" \"$d/facetuser.facet.graph\"" u.script
      && builtins.elem "bnox-nats-space-facetuser.service" u.after
      && builtins.elem "bnox-nats-space-host.service" u.requires;
    "facets: a further install's keys are per org (D109 F3)" =
      lib.sort (a: b: a < b) (lib.concatMap (f: f.keys) facInst.bnox.facets.computed.files) == [ "facetuser.facet.graph" "facetuser.org.speirs.facet.graph" ]
      && facInst.bnox.facets.computed.plan.installs.facetuser_s.orgs == [ "speirs" ]
      && facInst.bnox.facets.computed.plan.installs.facetuser_s.thing == "facetuser";
    "facets: a deploy checks the release's facet files before building, then publishes them (D109 F4, F5)" =
      let sc = facPinned.systemd.services.facetuser-build.script; in
      lib.hasInfix "show \"$rev:graph/manifest.json\" >\"$fnew/graph\"" sc
      && lib.hasInfix "check -plan" sc && lib.hasInfix "-changed \"\${changed#,}\"" sc
      && lib.hasInfix "kv put test-contracts facetuser.facet.graph <\"$fnew/graph\"" sc
      && lib.hasInfix "/var/lib/bnox/pins/facets/facetuser/graph.json.rev" sc
      && lib.hasInfix "facets are refused" sc;
    "deploy (v0.11.1, LQ3I): a further install writes <thing>.org.<org>.version, the default <thing>.version" =
      let d = facInstPinned.systemd.services.facetuser-build.script; f = facInstPinned.systemd.services.facetuser_s-build.script; in
      lib.hasInfix "kv put test-contracts facetuser.version" d
      && lib.hasInfix "kv put test-contracts facetuser.org.speirs.version" f
      && !(lib.hasInfix "facetuser_s.version" f)
      && !(lib.hasInfix ".org.speirs.version" d);
    "deploy (v0.11.1, DPA4): a facet refusal names its first problem; the status shows the build's own lines" =
      lib.hasInfix "msg=\"its facets are refused at $tag: $first" facPinned.systemd.services.facetuser-build.script
      && lib.hasInfix "_SYSTEMD_UNIT=\"$name-build.service\"" facPinned.systemd.services.bnox-pins.script
      && lib.hasInfix "_SYSTEMD_INVOCATION_ID" facPinned.systemd.services.bnox-pins.script;
    "validate (v0.11.1, D134, D136): the contracts bucket: facet keys, bnox-facet check, stray keys" =
      let v = fac.bnox.validate.text; k = fac.bnox.nats.contractKeys; ik = inst.bnox.nats.contractKeys; in
      lib.hasInfix "== contracts bucket" v
      && lib.hasInfix "facet key facetuser.facet.graph published" v
      && lib.hasInfix "published facets pass bnox-facet check" v
      && lib.hasInfix "stray key $k" v
      && builtins.elem "facetuser.version" k && builtins.elem "shop.version" k && builtins.elem "shop.contract" k
      && !(builtins.elem "facetuser.facet.graph" k)
      && builtins.elem "shop.org.speirs.version" ik && !(builtins.elem "shop_v2.version" ik)
      && !(lib.hasInfix "facet key" good.bnox.validate.text) && lib.hasInfix "stray key" good.bnox.validate.text;
    "pins (v0.11.2, D146): a narHash not exactly an SRI sha256 is refused" =
      !(builtins.tryEval (builtins.deepSeq badHash.bnox.things.facetuser.pin.narHash true)).success
      && (builtins.tryEval (builtins.deepSeq facPinned.bnox.things.facetuser.pin.narHash true)).success;
    "facets: the space unit's org cleanup leaves facet keys alone" =
      lib.hasInfix "grep -Ev" fac.systemd.services.bnox-nats-space-facetuser.script
      # rc.2 (bghub#7): a thing without a facet keeps its script, so a
      # switch restarts nothing that requires its space unit
      && !(lib.hasInfix "grep -Ev" fac.systemd.services.bnox-nats-space-shop.script)
      && !(lib.hasInfix "facet" good.systemd.services.bnox-nats-space-shop.script);
    "facets: no hosting thing: optional skipped, the rest refused (D108)" =
      anyErr facNoHost "facetuser uses facet graph, but no thing on this host hosts it"
      && !(anyErr facNoHost "uses facet backup");
    "facets: refused: under .bnox/, not hosted, a description not in the commit" =
      anyErr facBad "facetuser's facet graph: .bnox/thing.nix is under .bnox/"
      && anyErr facBad "facetuser uses facet backup, but no thing on this host hosts it"
      && anyErr facBad "facet third graphhost's artifact facet-third (facets/missing.json) is not in its pinned commit";
    "good host: no bnox errors" = bnoxErrors good == [ ];
    "grant fills actor and org (che, two orgs)" =
      has ids.che.publish "test.command.che.bg.shop.main.buy" && has ids.che.publish "test.command.che.speirs.shop.main.buy";
    "grant on the host space (che → echo, no org)" = has ids.che.publish "test.command.che.-.host.echo.>";
    "every grammar actor has its own inbox" = has ids.shop.subscribe "test.inbox.shop.>" && has ids.kiem.subscribe "test.inbox.kiem.>";
    "an owner gets single messages from its own streams (C1T9)" =
      has ids.shop.publish "$JS.API.STREAM.MSG.GET.shop-bg-event-journal" && has ids.shop.publish "$JS.API.DIRECT.GET.shop-bg-event-journal.>"
      && !(lib.any (c: lib.hasPrefix "$JS.API.STREAM.MSG.GET.shop-" c) ids.kiem.publish);
    "an owner consumes its own streams" = has ids.shop.publish "$JS.API.CONSUMER.MSG.NEXT.shop-bg-command-main.>";
    "a host actor consumes its declared host stream" = has ids.echo.publish "$JS.ACK.host-command-echo.>";
    "{thing}: one repo under two names, each its own owner and stream" =
      has streamNames "p_kiem-bg-event-main" && has streamNames "p_zed-speirs-event-main";
    "{thing}: a thing's own cells name itself" =
      has ids.p_kiem.publish "test.event.p_kiem.*.p_kiem.main.>" && !(has ids.p_kiem.publish "test.event.p_zed.*.p_zed.main.>");
    "{thing}: a part's own cells name its thing" =
      has ids."p_zed-sandbox".publish "test.event.p_zed-sandbox.*.p_zed.main.>";
    "streams: one per (kind, owner, split, org) (v0.10.0, D083)" =
      lib.all (has streamNames) [ "shop-bg-command-main" "shop-bg-event-main" "shop-bg-event-journal" "host-command-echo" "host-event-deploy" "agentbox-bg-event-tamper" ];
    "a stream's subjects are its (kind, owner, split)" =
      (lib.findFirst (s: s.name == "shop-bg-event-journal") null good.bnox.nats.computed.streams).subjects
      == [ "test.event.*.bg.shop.journal" "test.event.*.bg.shop.journal.>" ];
    # v0.10.0 (J021, D083): data per thing per org
    "streams: org - has its own stream (none), the host's stay one for every org" =
      has streamNames "shop-none-command-main" && has streamNames "shop-speirs-event-main"
      && (lib.findFirst (s: s.name == "shop-none-event-main") null good.bnox.nats.computed.streams).subjects == [ "test.event.*.-.shop.main" "test.event.*.-.shop.main.>" ]
      && (lib.findFirst (s: s.name == "host-command-echo") null good.bnox.nats.computed.streams).subjects == [ "test.command.*.*.host.echo" "test.command.*.*.host.echo.>" ]
      && !(has streamNames "shop-event-main");
    "streams: a grantee's durable is in each of its orgs' streams, filtered to that org" =
      lib.all (k: k.durable != "kiem-buyer" || (k.stream == "shop-bg-event-main" && k.filters == [ "test.event.kiem.bg.shop.main.>" ])) good.bnox.nats.computed.grantedConsumers
      && lib.any (k: k.durable == "antonie-buyer" && k.stream == "shop-speirs-event-main") good.bnox.nats.computed.grantedConsumers;
    "streams: an owner's durable is in every org stream" =
      lib.all (o: lib.any (k: k.durable == "audit" && k.stream == "shop-${o}-event-journal") good.bnox.nats.computed.ownConsumers) [ "none" "bg" "speirs" ];
    "units are told BNOX_STREAMS, BNOX_BUCKETS, BNOX_STATE, BNOX_INSTALL, BNOX_SUFFIX; BNOX_ORGS has -" =
      let e = good.systemd.services.shop-main.environment; st = builtins.fromJSON e.BNOX_STREAMS; in
      st."shop-event-main" == { "-" = "shop-none-event-main"; bg = "shop-bg-event-main"; speirs = "shop-speirs-event-main"; validate-none = "shop-validate-none-event-main"; }
      && e.BNOX_INSTALL == "shop" && e.BNOX_SUFFIX == "" && builtins.elem "-" (builtins.fromJSON e.BNOX_ORGS)
      && e ? BNOX_BUCKETS
      && (builtins.fromJSON good.systemd.services.caller-main.environment.BNOX_STREAMS) ? "shop-event-main";
    "ops: platform cells only, never > (v0.8.0, D062: and restore chunks)" =
      ids.ops.publish == [ "$JS.API.>" "$KV.test-contracts.>" "$JS.SNAPSHOT.RESTORE.>" ] && !(has ids.ops.subscribe ">");
    "deploy unit: its events in the host space" = has ids.bnox-deploy-shop.publish "test.event.bnox-deploy-shop.-.host.deploy.shop.>";
    "kiem (instance) is an agent actor" = good.bnox.nats.partActors.kiem.type == "agent";
    "kiem gets only its grant, nothing on tamper" =
      has ids.kiem.publish "test.command.kiem.bg.shop.main.buy" && !(lib.any (p: lib.hasInfix "tamper" p) ids.kiem.publish);
    "the proxy (thing) publishes tamper" = has ids.agentbox.publish "test.event.agentbox.*.agentbox.tamper.>";
    "kiem: its own user and home" = good.users.users ? "agentbox-kiem" && good.users.users."agentbox-kiem".home == "/var/lib/agentbox-kiem";
    "kiem: its own unit with its hardening" =
      svc.User == "agentbox-kiem" && svc.MemoryMax == "2048M" && svc.TasksMax == "64" && svc.IPAddressAllow == "localhost" && svc.CapabilityBoundingSet == "";
    "kiem: its seed slot" = has svc.EnvironmentFile "/var/lib/bnox/secrets/agentbox/nats_seed_kiem";
    "the proxy reads kiem's sessions through a group" =
      has good.users.users.agentbox.extraGroups "agentbox-kiem-read"
      && has good.systemd.tmpfiles.rules "d /var/lib/agentbox-kiem/sessions 2750 agentbox-kiem agentbox-kiem-read -"
      && has good.systemd.tmpfiles.rules "d /var/lib/agentbox-kiem 0710 agentbox-kiem agentbox-kiem-read -";
    "the separate part is not also a plain host-install unit" = !(good.systemd.services ? "agentbox-sandbox");
    "validate: refusal probes for every identity" = lib.all (cs: cs != [ ]) (builtins.attrValues good.bnox.nats.computed.checks);
    "validate: no accept probe on a stored subject" =
      !(lib.any (c: c.expect == "accept" && lib.hasPrefix "test.command." c.subject) (lib.concatLists (builtins.attrValues good.bnox.nats.computed.checks)));
    "validate: an accept probe on a request cell" =
      lib.any (c: c.expect == "accept" && lib.hasPrefix "test.request.che.bg.shop.price." c.subject) good.bnox.nats.computed.checks.che;
    "packet: persons and modes are actors" =
      ids ? bh && ids ? antonie && ids ? bh_admin && ids ? bh_mcp && good.bnox.nats.computed.identities.bh_admin.readers == "bnox-person-bh";
    "packet: a held mode's seed is not the person's to read" = ids.bh_mcp.readers == null;
    "packet: a person who is a host user reads their own seed, through a group of their own" =
      ids.bh.readers == "bnox-person-bh" && ids.antonie.readers == null
      && good.users.groups ? "bnox-person-bh" && builtins.elem "bnox-person-bh" good.users.users.bh.extraGroups;
    "a person's shell sends as them; bnox-as for modes (D038)" =
      lib.hasInfix "BNOX_NATS_ACTOR=bh" good.environment.extraInit
      && lib.hasInfix "NATS_NKEY=/var/lib/bnox/nats/bh.seed" good.environment.extraInit
      && lib.any (p: (p.name or "") == "bnox-as") good.environment.systemPackages
      && lib.hasInfix "NATS_CONTEXT=/etc/bnox/nats-context/bh.json" good.environment.extraInit
      && builtins.fromJSON good.environment.etc."bnox/nats-context/bh.json".text == {
        description = "bnox: bh"; url = "nats://127.0.0.1:4222"; nkey = "/var/lib/bnox/nats/bh.seed"; inbox_prefix = "test.inbox.bh"; }
      && good.environment.etc ? "bnox/nats-context/bh_admin.json" && !(good.environment.etc ? "bnox/nats-context/bh_mcp.json");
    "every seed's reader group exists (rc.2's keygen failure)" =
      lib.all (g: good.users.groups ? ${g}) (lib.unique (builtins.filter (r: r != null) (map (i: i.readers) (builtins.attrValues ids))));
    "packet: \"own\" fills the person's orgs" =
      has ids.bh.publish "test.command.bh.bg.shop.main.buy" && has ids.bh.publish "test.command.bh.speirs.shop.main.buy";
    "packet: \"*\" is the grantee's own orgs, not every org" =
      has ids.antonie.publish "test.command.antonie.speirs.shop.main.buy" && !(has ids.antonie.publish "test.command.antonie.bg.shop.main.buy");
    "packet: a mode takes its named grant, filled for its orgs" =
      has ids.bh_admin.publish "test.command.bh_admin.bg.shop.main.buy" && !(has ids.bh_admin.publish "test.command.bh_admin.speirs.shop.main.buy");
    "packet: the agent thing registers as an agent" = good.bnox.nats.computed.identities ? che && lib.any (e: e == "test.command.che.bg.shop.main.buy") ids.che.publish;
    "packet bad: an unknown key is refused (strict)" = anyErr packetBad "unknown key \"colour\"";
    "packet bad: bnoxId must be a UUID" = anyErr packetBad "bnoxId is not a UUID";
    "packet bad: a mode outside its person's orgs" = anyErr packetBad "which bh does not act in";
    "packet bad: an unknown org" = anyErr packetBad "names org \"mars\"";
    "packet bad: <person>_ is the person's prefix" = anyErr packetBad "\"bh_fake\" is named like bh's mode";
    "packet bad: a type that differs from bnox's" = anyErr packetBad "types \"che\" as thing; bnox registers it as agent";
    "packet bad: an entry bnox does not register" = anyErr packetBad "names thing \"ghostthing\"";
    "packet bad: a thing without an entry has no orgs" = anyErr packetBad "\"agentbox\" has no entry";
    "packet bad: an agent part without an entry" = anyErr packetBad "agent part \"kiem\" has no entry";
    "packet bad: a mode names a grant its person does not hold" = anyErr packetBad "names grant host.echo, which bh does not hold";
    "packet bad: heldBy names no thing or agent" = anyErr packetBad "held by \"nobody\"";
    "grants bad: host config may not grant a mode" = anyErr grantsBad "grants name the mode \"bh_admin\"";
    "grants bad: a mode beyond its person's grant is refused" = anyErr grantsBad "mode \"bh_admin\" reaches beyond bh: test.command.bh.bg.shop.main.buy";
    "grants bad: an org the grantee does not act in" = anyErr grantsBad "antonie does not act in org \"bg\"";
    "grants bad: an org not in the packet" = anyErr grantsBad "org \"zz\" is not in the identity packet";
    "grants bad: one grant per offer" = anyErr grantsBad "is granted shop.buyer twice";
    "grants bad: a packet reader that does not ask" = anyErr grantsBad "bnox.identity.readers names \"shop\"";
    "v0.6.0: bnox.nats.legacy is refused" = anyErr removed "bnox.nats.legacy";
    "v0.6.0: storedSubjects is refused" = anyErr removed "storedSubjects";
    "v0.6.0: an unpinned thing is refused" = anyErr removed "thing \"loose\" is not pinned";
    "v0.6.0: no unpinned pipeline units" =
      !(good.systemd.services ? "bnox-webhook-receiver") && !(good.systemd.services ? "bnox-deploy-dispatcher") && !(good.systemd.services ? "shop-sync");
    "v0.6.0: no pipeline actors" = !(ids ? "bnox-webhook-receiver") && !(ids ? "bnox-deploy-dispatcher");
    "v0.6.0: a deploy actor publishes only its grammar events" = ids.bnox-deploy-shop.publish == [ "test.event.bnox-deploy-shop.-.host.deploy.shop.>" ];
    "buckets: named <owner>-<bucket>, a KV stream each" =
      lib.all (n: lib.any (b: b.name == n) good.bnox.nats.computed.buckets) [ "shop-prices" "shop-carts" "shop-presence" ];
    "buckets: the owner reads, writes and watches its own" =
      has ids.shop.publish "$KV.shop-prices.>" && has ids.shop.publish "$JS.API.DIRECT.GET.KV_shop-prices.>"
      && has ids.shop.publish "$JS.API.CONSUMER.CREATE.KV_shop-prices.>";
    "buckets: a grant reads only its orgs' keys" =
      has ids.che.publish "$JS.API.DIRECT.GET.KV_shop-prices.$KV.shop-prices.bg.>"
      && has ids.che.publish "$JS.API.DIRECT.GET.KV_shop-prices.$KV.shop-prices.speirs.>"
      && !(has ids.che.publish "$KV.shop-prices.bg.>") && !(has ids.che.publish "$JS.API.DIRECT.GET.KV_shop-prices.>");
    "buckets: a memory-only bucket, a ttl" =
      (lib.findFirst (b: b.name == "shop-presence") null good.bnox.nats.computed.buckets).memoryOnly
      && (lib.findFirst (b: b.name == "shop-carts") null good.bnox.nats.computed.buckets).ttl == "2h";
    "consumers: the owner's own durable" = lib.any (k: k.durable == "audit" && k.stream == "shop-bg-event-journal") good.bnox.nats.computed.ownConsumers;
    "consumers: a bnox-made durable per grantee, filtered to the grant" =
      lib.any (k: k.durable == "kiem-buyer" && k.stream == "shop-bg-event-main" && k.filters == [ "test.event.kiem.bg.shop.main.>" ]) good.bnox.nats.computed.grantedConsumers;
    "consumers: the grantee pulls and acks its durable, never creates" =
      has ids.kiem.publish "$JS.API.CONSUMER.MSG.NEXT.shop-bg-event-main.kiem-buyer"
      && has ids.kiem.publish "$JS.ACK.shop-bg-event-main.kiem-buyer.>"
      && !(lib.any (c: lib.hasPrefix "$JS.API.CONSUMER.CREATE.shop-bg-event-main" c) ids.kiem.publish);
    "consumers: a mode's durable is its own" = lib.any (k: k.durable == "bh_admin-buyer") good.bnox.nats.computed.grantedConsumers;
    "watch: \"*\" in the actor slot, subscribe-only" =
      has ids.p_kiem.subscribe "test.event.*.bg.shop.main.>" && !(lib.any (c: lib.hasInfix ".shop.main." c && lib.hasPrefix "test." c) ids.p_kiem.publish);
    "watch: ephemeral push consumers only within the filter" =
      has ids.p_kiem.publish "$JS.API.CONSUMER.CREATE.shop-bg-event-main.*.test.event.*.bg.shop.main.>"
      && !(lib.any (c: lib.hasPrefix "$JS.API.CONSUMER.MSG.NEXT.shop-bg-event-main" c) ids.p_kiem.publish);
    "responses: a declared count of replies" = ids.shop.allowResponses == { max = 100; expires = "300s"; } && ids.che.allowResponses == true;
    "storage: storeMax is the broker's max_file_store" = good.services.nats.settings.jetstream.max_file_store == 21474836480;
    "storage: the need counts caps and soft caps plus headroom" =
      # v0.10.0 (D083): a split's caps hold for each of its org streams
      # (shop: -, bg, speirs; agentbox and allparts: -, bg)
      good.bnox.nats.computed.storage.declared == 3 * 1048576 + 3 * 2097152 + 1048576 + 64 * 1048576 + 16 * 1048576 + 16 * 1048576
      # agentbox tamper and tasks per org, its notes; allparts' work per org
      + 2 * 1048576 + 2 * 1048576 + 1048576 + 2 * 1048576
      # v0.10.0 (D096): each thing stream's probe org stream, 1 MiB
      + (lib.count (st: st.org == "validate-none") good.bnox.nats.computed.streams) * 1048576;
    "storage: uncapped streams and buckets are warned" = lib.any (w: lib.hasInfix "stream shop-bg-command-main has neither" w) good.warnings;
    "storage: a misfit is refused by default" = anyErr tight "above storeMax";
    "storage: a misfit with storeFit = warn switches" = !(anyErr tightWarn "above storeMax") && lib.any (w: lib.hasInfix "above storeMax" w) tightWarn.warnings;
    "storage: storeMax is required" = anyErr noMax "set bnox.nats.storeMax";
    "space units: one per owner, the thing's after the host's" =
      good.systemd.services ? "bnox-nats-space-shop" && good.systemd.services ? "bnox-nats-space-host"
      && has good.systemd.services."bnox-nats-space-shop".after "bnox-nats-space-host.service"
      && !(good.systemd.services ? "bnox-nats-streams");
    "space units: the contract, version and playbooks are published" =
      let sc = good.systemd.services."bnox-nats-space-shop".script; in
      lib.hasInfix "put shop.contract" sc && lib.hasInfix "put shop.version" sc
      && lib.hasInfix "put shop.playbook.buy" sc && lib.hasInfix "put shop.playbook.price" sc;
    # v0.6.1 (bnox_gs's contract on bghubtest): too big for an argument
    "space units: a value is published from stdin, not the command line (v0.6.1)" =
      let sc = good.systemd.services."bnox-nats-space-shop".script; in
      lib.hasInfix ''kv put test-contracts "$1" <"$2"'' sc && !(lib.hasInfix ''kv put test-contracts "$1" "$(cat'' sc);
    "space units: durables made, the grantee's included" =
      lib.hasInfix "consumer shop-bg-event-main kiem-buyer" good.systemd.services."bnox-nats-space-shop".script;
    # v0.7.2 (D060, bnox_graph rc.4 on bghubtest): an existing durable kept its old filter
    "space units: an existing durable is updated to its declared config, never deleted (v0.7.2)" =
      let sc = good.systemd.services."bnox-nats-space-shop".script; in
      lib.hasInfix ''\"action\":\"update\"'' sc && lib.hasInfix ''\"action\":\"create\"'' sc
      && lib.hasInfix "could not be updated to its declared config" sc
      && !(lib.hasInfix "CONSUMER.DELETE" sc) && !(lib.hasInfix "consumer rm" sc);
    "validate: every bnox-made durable is compared with its declared config (v0.7.2)" =
      let v = good.bnox.validate.text; in
      lib.hasInfix "== durables" v && lib.hasInfix "CONSUMER.INFO.shop-bg-event-main.kiem-buyer" v
      && lib.all (k: lib.hasInfix "CONSUMER.INFO.${k.stream}.${k.durable}" v)
        (good.bnox.nats.computed.ownConsumers ++ good.bnox.nats.computed.grantedConsumers);
    # v0.8.0 (D062): the read-only backup actor
    "backup: bnox-backup snapshots and reads only what the host lists" =
      let p = ids.bnox-backup.publish; in
      lib.all (st: has p "$JS.API.STREAM.SNAPSHOT.${st}" && has p "$JS.API.STREAM.INFO.${st}" && has p "$JS.SNAPSHOT.ACK.${st}.>")
        ([ "shop-bg-event-main" "shop-bg-command-main" "agentbox-bg-command-tasks" "KV_agentbox-notes" ] ++ lib.optional (lib.any (b: b.owner == "shop") good.bnox.nats.computed.buckets) (builtins.head (map (b: b.stream) (builtins.filter (b: b.owner == "shop") good.bnox.nats.computed.buckets))))
      && !(lib.any (x: lib.hasInfix "allparts" x) p);
    "backup: bnox-backup never creates, changes, deletes or restores" =
      let p = ids.bnox-backup.publish; in
      !(lib.any (x: lib.hasInfix ".CREATE." x || lib.hasInfix ".UPDATE." x || lib.hasInfix ".DELETE." x || lib.hasInfix "RESTORE" x || lib.hasInfix "PURGE" x || x == "$JS.API.>") p)
      && ids.bnox-backup.subscribe == [ "test.inbox.bnox-backup.>" ];
    "backup: its key reaches the reader's units only, as BNOX_BACKUP_SEED" =
      lib.hasInfix "slot bnox-backup /var/lib/bnox/secrets/caller/nats_seed_bnox-backup BNOX_BACKUP_SEED" good.systemd.services.bnox-nats-keygen.script
      && has good.systemd.services.caller-main.serviceConfig.EnvironmentFile "-/var/lib/bnox/secrets/caller/nats_seed_bnox-backup"
      && !(has good.systemd.services.shop-main.serviceConfig.EnvironmentFile "-/var/lib/bnox/secrets/shop/nats_seed_bnox-backup")
      && has (builtins.fromJSON good.systemd.services.caller-main.environment.BNOX_BACKUP_STREAMS) "shop-bg-event-main"
      && !(good.systemd.services.shop-main.environment ? BNOX_BACKUP_STREAMS);
    # v0.12.0 (D153): pause and resume requests
    "pause: bnox-backup may send pause requests to any thing" =
      has ids.bnox-backup.publish "test.request.bnox-backup.*.*.backup.>";
    "pause: every thing hears them in its own space, and only from bnox-backup" =
      has ids.shop.subscribe "test.request.bnox-backup.*.shop.backup.>"
      && has ids.caller.subscribe "test.request.bnox-backup.*.caller.backup.>"
      && !(lib.any (x: lib.hasInfix ".backup." x && !(lib.hasInfix "request.bnox-backup.*.shop." x)) ids.shop.subscribe);
    "pause: no backup actor, no pause route" =
      !(lib.any (x: lib.hasInfix "bnox-backup" x) (noBackupIds.shop.subscribe));
    # v0.12.0 (D152): the backup read helper
    "read helper: grants are expanded and handed to the reader" =
      let g = bkGrants.bnox.nats.backup.computed.grants; in
      g.state == [ "keeper.db" "keeper.files" ] && g.shared == [ "media" ] && g.slots == [ "keeper/api_key" ] && g.stop == [ "keeper-main.service" ]
      && bkGrants.systemd.services.caller-main.environment.BNOX_BACKUP_READ == "/run/bnox/backup-read/sock"
      && builtins.fromJSON bkGrants.systemd.services.caller-main.environment.BNOX_BACKUP_GRANTS == g
      && !(bkGrants.systemd.services.keeper-main.environment ? BNOX_BACKUP_READ);
    "read helper: its socket is the reader's alone; the helper runs as root per connection" =
      let so = bkGrants.systemd.sockets.bnox-backup-read.socketConfig; sv = bkGrants.systemd.services."bnox-backup-read@".serviceConfig; in
      so.SocketUser == "caller" && so.SocketMode == "0600" && so.Accept
      && sv.User == "root" && sv.CapabilityBoundingSet == [ "CAP_DAC_READ_SEARCH" ] && sv.StandardInput == "socket"
      && lib.hasInfix "bnox-backup-grants.json" sv.ExecStart;
    "read helper: the reader gets no mounts, groups or paths of the things it reads" =
      !(lib.any (p: lib.hasInfix "/var/lib/keeper" p) (bkGrants.systemd.services.caller-main.serviceConfig.ReadOnlyPaths or [ ]))
      && !(builtins.elem "keeper" (bkGrants.users.users.caller.extraGroups or [ ]));
    "coverage: each backup facet key gets what the build covers" =
      bkCov.bnox.nats.backup.computed.coverage == {
        "bkuser.facet.backup" = { install = "bkuser"; streams = [ "event.main" ]; buckets = [ "notes" ]; state = [ "db" ]; };
      };
    "coverage: validate flags what a published backup facet names and the build does not cover" =
      let v = bkCov.bnox.validate.text; in
      builtins.fromJSON (builtins.readFile bkCov.bnox.nats.backup.computed.coverageFile) ? "bkuser.facet.backup" && lib.hasInfix "bnox-backup-coverage.json" v
      && lib.hasInfix "which this build does not cover" v && !(lib.hasInfix "bnox-backup-coverage.json" good.bnox.validate.text);
    "restore: bnox-restore reads stream info on the live broker, and restores nothing without the switch" =
      let p = rsHost.bnox.nats.computed.identities.bnox-restore.publish; in
      has p "$JS.API.STREAM.INFO.*" && has p "$JS.API.STREAM.NAMES"
      && !(lib.any (x: lib.hasInfix "RESTORE" x || lib.hasInfix "DELETE" x || lib.hasInfix "UPDATE" x || lib.hasPrefix "test." x) p)
      && rsHost.bnox.nats.computed.identities.bnox-restore.subscribe == [ "test.inbox.bnox-restore.>" ];
    "restore: the switch adds restore, delete, update and stored publishes, never the contracts bucket's stream" =
      let w = builtins.fromJSON (builtins.readFile rsHost.bnox.nats.computed.restore.switchedFile); in
      has w.publish "$JS.API.STREAM.RESTORE.*" && has w.publish "$JS.SNAPSHOT.RESTORE.*.>" && has w.publish "test.record.>"
      && has w.publishDeny "$JS.API.STREAM.RESTORE.KV_test-contracts" && has w.publishDeny "$JS.API.STREAM.DELETE.KV_test-contracts";
    "restore: bnox-nats-auth merges the switch while it is on, and drops an expired one" =
      let sc = rsHost.systemd.services.bnox-nats-auth.script; in
      lib.hasInfix "/var/lib/bnox/nats/restore-switch" sc && lib.hasInfix "bnox-nats-restore-switched.json" sc && lib.hasInfix "the restore switch has ended" sc;
    "restore: its key reaches the reader's units only, as BNOX_RESTORE_SEED; the switch command is installed" =
      lib.hasInfix "slot bnox-restore /var/lib/bnox/secrets/keeper/nats_seed_bnox-restore BNOX_RESTORE_SEED" rsHost.systemd.services.bnox-nats-keygen.script
      && has rsHost.systemd.services.keeper-main.serviceConfig.EnvironmentFile "-/var/lib/bnox/secrets/keeper/nats_seed_bnox-restore"
      && rsHost.systemd.services.keeper-main.environment.BNOX_RESTORE_ACTOR == "bnox-restore"
      && rsHost.systemd.services.keeper-main.environment.BNOX_RESTORE_SCRATCH == "nats://127.0.0.1:4223"
      && !(rsHost.systemd.services.caller-main.environment ? BNOX_RESTORE_ACTOR)
      && lib.any (p: (p.name or "") == "bnox-restore-switch") rsHost.environment.systemPackages;
    "restore: the scratch broker runs only when on, as nats, on loopback" =
      rsHost.systemd.services ? bnox-nats-scratch && !(good.systemd.services ? bnox-nats-scratch)
      && rsHost.systemd.services.bnox-nats-scratch.serviceConfig.User == "nats"
      && lib.hasPrefix "+" rsHost.systemd.services.bnox-nats-scratch.serviceConfig.ExecStartPre
      && !(good.bnox.nats.computed.identities ? bnox-restore);
    "restore writes: the helper takes the backup grants, the switch file, and a socket only the restore reader may open" =
      let so = rsWrite.systemd.sockets.bnox-restore-write.socketConfig; sv = rsWrite.systemd.services."bnox-restore-write@".serviceConfig; in
      so.SocketUser == "bkuser" && so.SocketMode == "0600"
      && lib.hasInfix "/var/lib/bnox/nats/restore-switch" sv.ExecStart && lib.hasInfix "bnox-restore-grants.json" sv.ExecStart
      && rsWrite.bnox.nats.restore.computed.writeGrants == { state = [ "keeper.db" ]; shared = [ ]; slots = [ "keeper/api_key" ]; }
      && rsWrite.systemd.services.bkuser-main.environment.BNOX_RESTORE_WRITE == "/run/bnox/restore-write/sock"
      && !(rsHost.systemd.sockets ? bnox-restore-write);
    "restore: an unknown reader, the backup reader, or a scratch broker without a restore actor is refused" =
      anyMsg rsNope "restore.reader: \"nope\" is no enabled thing" && anyMsg rsSameReader "may not also restore"
      && anyMsg rsScratchOnly "no restore actor to use it";
    "read helper: none without grants" =
      !(good.systemd.sockets ? bnox-backup-read) && !(good.systemd.services.caller-main.environment ? BNOX_BACKUP_READ);
    "read helper: bad grants are refused" =
      bkMsg bkGrantsBad "keeper declares no state \"nope\"" && bkMsg bkGrantsBad "\"ghost\" names no enabled thing"
      && bkMsg bkGrantsBad "\"nofolder\" is no folder" && bkMsg bkGrantsBad "keeper declares no secret slot \"nokey\""
      && bkMsg bkGrantsBad "\"keeper\" is not <enabled thing>/<slot>" && bkMsg bkGrantsBad "\"sshd.service\" is not a unit of an enabled thing";
    "read helper: grants need a reader thing, not host" =
      bkMsg bkGrantsHost "are for a reader thing, not \"host\"";
    "backup: validate checks reads, snapshots and refusals" =
      let v = good.bnox.validate.text; in
      lib.hasInfix "== backup" v && lib.hasInfix "STREAM.SNAPSHOT.shop-bg-event-main" v && lib.hasInfix "STREAM.UPDATE.shop-bg-event-main" v && lib.hasInfix "bnox-backup is refused unlisted" v;
    "backup: an unknown reader, owner, stream or bucket is refused" =
      anyMsg backupBad "reader: \"nope\" is no enabled thing" && anyMsg backupBad "owners: \"ghost\" owns no stream"
      && anyMsg backupBad "streams: \"x-event-main\" is no stream" && anyMsg backupBad "buckets: \"y-z\" is no bucket";
    # v0.9.2 (D087, J023): reader = "host"
    "backup: reader host makes the actor, gives no thing its key" =
      let
        hids = hostReader.bnox.nats.computed.identities;
        svcs = builtins.attrValues hostReader.systemd.services;
        envFiles = lib.concatMap (s: lib.toList (s.serviceConfig.EnvironmentFile or [ ])) svcs;
      in
      bnoxErrors hostReader == [ ]
      && hids ? bnox-backup && hids.bnox-backup.readers == null
      && has hids.bnox-backup.publish "$JS.API.STREAM.SNAPSHOT.shop-bg-event-main"
      && hids.bnox-backup.subscribe == [ "test.inbox.bnox-backup.>" ]
      && !(lib.hasInfix "nats_seed_bnox-backup" hostReader.systemd.services.bnox-nats-keygen.script)
      && !(lib.any (f: lib.hasInfix "nats_seed_bnox-backup" f) envFiles)
      && !(lib.any (s: (s.environment or { }) ? BNOX_BACKUP_SEED || (s.environment or { }) ? BNOX_BACKUP_STREAMS) svcs)
      && lib.hasInfix "== backup" hostReader.bnox.validate.text
      && lib.hasInfix "STREAM.SNAPSHOT.shop-bg-event-main" hostReader.bnox.validate.text;
    # v0.10.0 (D082, J021): further installs
    "install: no bnox errors; it acts as <thing>~<suffix> with its own inbox" =
      let i = inst.bnox.nats.computed.identities; in
      bnoxErrors inst == [ ] && i ? "shop~v2" && has i."shop~v2".subscribe "test.inbox.shop~v2.>"
      && has i."shop~v2".publish "test.event.shop~v2.*.shop.journal.>" && has i."shop~v2".subscribe "test.command.*.*.shop.main.>"
      # v0.10.1 (b-za/bghub#3): shop's cells say "{thing}"; an install's entry name is in none
      && !(lib.any (c: lib.hasInfix "shop_v2" c) (lib.concatMap (a: a.publish ++ a.subscribe) [ i.shop i."shop~v2" ]));
    "install: it owns nothing; it consumes only its orgs' streams, and the default no longer those" =
      let i = inst.bnox.nats.computed.identities; names = map (st: st.name) inst.bnox.nats.computed.streams; in
      !(lib.any (n: lib.hasPrefix "shop_v2" n || lib.hasPrefix "shop~v2" n) names) && !(inst.bnox.nats.computed.owners ? shop_v2)
      && has i."shop~v2".publish "$JS.API.CONSUMER.MSG.NEXT.shop-speirs-command-main.>"
      && !(has i."shop~v2".publish "$JS.API.CONSUMER.MSG.NEXT.shop-bg-command-main.>")
      && !(has i.shop.publish "$JS.API.CONSUMER.MSG.NEXT.shop-speirs-command-main.>")
      && has i.shop.publish "$JS.API.CONSUMER.MSG.NEXT.shop-none-command-main.>";
    "install (v0.10.2, b-za/bghub#3): its units require spaces that exist (its thing's), and the default keeps its probe org" =
      let svc = inst.systemd.services; reqs = lib.concatMap (u: svc.${u}.wants or [ ]) [ "shop_v2-main" "caller_s-main" ];
          spaces = builtins.filter (r: lib.hasPrefix "bnox-nats-space-" r) reqs;
          i = inst.bnox.nats.computed.identities; in
      spaces != [ ] && lib.all (r: svc ? ${lib.removeSuffix ".service" r}) spaces
      && builtins.elem "bnox-nats-space-shop.service" svc.shop_v2-main.wants
      && !(lib.any (d: lib.hasInfix ".validate-none.shop." d) i.shop.subscribeDeny)
      && lib.any (d: lib.hasInfix ".validate-none.shop." d) i."shop~v2".subscribeDeny;
    "install (v0.10.2): validate's subscribe probes expect what the deny lists allow" =
      let c = inst.bnox.nats.computed; cov = p: s: let pt = lib.splitString "." p; st = lib.splitString "." s;
            go = a: b: if a == [ ] then b == [ ] else if lib.head a == ">" then b != [ ] else b != [ ] && (lib.head a == "*" || lib.head a == lib.head b) && go (lib.tail a) (lib.tail b); in go pt st; in
      lib.all (n: let i = c.identities.${n}; in lib.all (k: (k.expect == "accept") == (lib.any (a: cov a k.subject) i.subscribe && !(lib.any (d: cov d k.subject) i.subscribeDeny))) c.subChecks.${n}) [ "shop" "shop~v2" ];
    "install (v0.10.2, D104): a further install in a suffixed registry calls another through its thing's grant, in its org and in -" =
      let i = regs.bnox.nats.computed.identities; cs = i."caller~scratch".publish; c = i.caller.publish; d = i."shop~scratch".subscribeDeny; in
      bnoxErrors regs == [ ]
      && has cs "test.command.caller~scratch.scratch.shop.main.buy" && has cs "test.command.caller~scratch.-.shop.main.buy"
      && !(has cs "test.command.caller~scratch.bg.shop.main.buy")
      && has c "test.command.caller.bg.shop.main.buy" && has c "test.command.caller.-.shop.main.buy" && !(has c "test.command.caller.scratch.shop.main.buy")
      && !(has d "test.*.caller~scratch.-.shop.>") && has i.shop.subscribeDeny "test.*.caller~scratch.-.shop.>"
      && builtins.fromJSON regs.systemd.services.caller_scratch-main.environment.BNOX_GRANTS != { };
    "install (v0.10.2, gap 4): its start check reads its own seed and inbox (<thing>~<suffix>)" =
      let t = lib.concatMapStrings (u: u.text) inst.bnox.computed.startCheckText.caller_s; in
      lib.hasInfix "/var/lib/bnox/nats/caller~s.seed" t && lib.hasInfix "inbox=test.inbox.caller~s" t
      && !(lib.hasInfix "caller_s.seed" t) && !(lib.hasInfix "inbox.caller_s" t);
    "install: what its units are told" =
      let e = inst.systemd.services.shop_v2-main.environment; d = inst.systemd.services.shop-main.environment; in
      e.BNOX_THING == "shop" && e.BNOX_INSTALL == "shop_v2" && e.BNOX_SUFFIX == "v2" && e.BNOX_ORGS == builtins.toJSON [ "speirs" ]
      && e.BNOX_NATS_ACTOR == "shop~v2" && e.BNOX_NATS_INBOX == "test.inbox.shop~v2"
      && (builtins.fromJSON e.BNOX_STREAMS)."shop-event-main" == { speirs = "shop-speirs-event-main"; }
      && d.BNOX_ORGS == builtins.toJSON [ "-" "bg" ]
      && (builtins.fromJSON d.BNOX_STREAMS)."shop-event-main" == { "-" = "shop-none-event-main"; bg = "shop-bg-event-main"; validate-none = "shop-validate-none-event-main"; };
    "install: a grantee install pulls its thing's durable in its orgs, filtered to its actor" =
      let i = inst.bnox.nats.computed.identities; in
      lib.any (k: k.durable == "caller-buyer" && k.stream == "shop-bg-event-main" && k.filters == [ "test.event.caller~s.bg.shop.main.>" ]) inst.bnox.nats.computed.grantedConsumers
      && has i."caller~s".publish "$JS.API.CONSUMER.MSG.NEXT.shop-bg-event-main.caller-buyer"
      && !(has i.caller.publish "$JS.API.CONSUMER.MSG.NEXT.shop-bg-event-main.caller-buyer")
      && has i."caller~s".publish "test.command.caller~s.bg.shop.main.buy";
    "registries: a suffixed packet's actors act as <name>~<suffix>; its orgs get streams" =
      let i = regs.bnox.nats.computed.identities; names = map (st: st.name) regs.bnox.nats.computed.streams; e = regs.systemd.services.shop_scratch-main.environment; in
      bnoxErrors regs == [ ] && i ? "bh~scratch" && has i."bh~scratch".subscribe "test.inbox.bh~scratch.>"
      && has names "shop-scratch-command-main" && e.BNOX_ORGS == builtins.toJSON [ "scratch" ] && e.BNOX_NATS_ACTOR == "shop~scratch"
      && builtins.elem "scratch" regs.bnox.identity.computed.orgIds;
    "registries: orgs, the default and suffixes are not repeated" =
      anyMsg regsBad "org \"bg\" is in more than one packet" && anyMsg regsBad "more than one packet without a suffix"
      && anyMsg regsBad "packet suffix \"Two\" is not";
    "install: its contract keys go under <thing>.org.<org>. (spec 2737 §6); stale org keys are deleted" =
      let sc = inst.systemd.services.bnox-nats-space-shop.script; in
      lib.hasInfix "put shop.org.speirs.contract " sc && lib.hasInfix "put shop.org.speirs.version " sc
      && lib.hasInfix "put shop.org.speirs.playbook.buy " sc && lib.hasInfix "grep \"^shop\\.org\\.\"" sc
      && !(lib.hasInfix "put shop.org.bg." sc) && !(lib.hasInfix "shop.org." good.systemd.services.bnox-nats-space-shop.script);
    "routing: the default is denied the orgs given away; an install every org it does not serve (spec 2737 §4)" =
      let i = inst.bnox.nats.computed.identities; in
      has i.shop.subscribeDeny "test.*.*.speirs.shop.>" && !(has i.shop.subscribeDeny "test.*.*.bg.shop.>")
      && has i."shop~v2".subscribeDeny "test.*.*.bg.shop.>" && !(has i."shop~v2".subscribeDeny "test.*.*.speirs.shop.>")
      && good.bnox.nats.computed.identities.shop.subscribeDeny == [ ];
    "routing: org - goes by the caller's suffix, else to the default (D084)" =
      let i = inst.bnox.nats.computed.identities; in
      has i."shop~v2".subscribeDeny "test.*.bh.-.shop.>" && has i."shop~v2".subscribeDeny "test.*.caller~s.-.shop.>"
      && !(has i.shop.subscribeDeny "test.*.bh.-.shop.>") && has i.shop.subscribeDeny "test.*.caller~s.-.shop.>" == false
      && i.caller.subscribeDeny != [ ];
    "move: a unit before every space unit; it retires each old stream and makes durables at the org streams' ends (spec 2737 §9)" =
      let m = good.systemd.services.bnox-nats-move; sc = m.script; in
      builtins.elem "bnox-nats-move.service" good.systemd.services.bnox-nats-space-shop.after
      && lib.hasInfix "source_into shop-event-main shop-bg-event-main" sc && lib.hasInfix "test.retired.shop-event-main" sc
      && lib.hasInfix "CONSUMER.CREATE.shop-bg-event-journal.audit" sc && lib.hasInfix "by_start_sequence" sc
      && lib.hasInfix "nothing cut over" sc && !(lib.hasInfix "source_into host-" sc)
      && good.system.build ? bnoxMovePrepare;
    "move (rc.1 on bghubtest): waits for JetStream, stops on a request with no answer, refuses an org stream left on its moving subject, says what it did" =
      let sc = good.systemd.services.bnox-nats-move.script; p = good.system.build.bnoxMovePrepare; in
      lib.hasInfix "JetStream did not answer within 600s" sc && lib.hasInfix "no answer\"; fi" sc && lib.hasInfix "= 10059 ] && return 1" sc
      && lib.hasInfix "still on test.moving.shop-bg-event-main: not cut over" sc && lib.hasInfix "retired now," sc
      && lib.hasInfix "\nready\n" sc && lib.hasInfix "\nready\n" (builtins.readFile "${p}/bin/bnox-move-prepare")
      && good.systemd.services.bnox-nats-move.serviceConfig.TimeoutStartSec == 600 + 3600 + 1800;
    "a separate part is told its thing's own streams in BNOX_STREAMS (rc.2 on bghubtest: auth, gs and render's parts got none)" =
      let st = builtins.fromJSON good.systemd.services.agentbox-sandbox-kiem.environment.BNOX_STREAMS; in
      st ? "agentbox-command-tasks" && st."agentbox-command-tasks" ? bg && st ? "agentbox-event-tamper" && st ? "shop-event-main";
    "move (rc.2 on bghubtest): long request timeout, updates and durables checked by reading back; space units require the move" =
      let sc = good.systemd.services.bnox-nats-move.script; in
      lib.hasInfix "--timeout 300s" sc && lib.hasInfix "--timeout 2s req '$JS.API.INFO'" sc
      && lib.hasInfix "|| has_subjects shop-bg-event-main " sc && lib.hasInfix "|| moved_durable shop-bg-event-journal audit" sc
      && lib.hasInfix "|| retired shop-event-main ||" sc && lib.hasInfix ".config.durable_name // empty' >/dev/null || continue" sc
      && builtins.elem "bnox-nats-move.service" good.systemd.services.bnox-nats-space-shop.requires
      && builtins.elem "bnox-nats-move.service" good.systemd.services.bnox-nats-space-host.requires;
    "move (v0.10.1, bghub): a copy is caught up only when it holds a message or the old stream has none on its subjects; the prepare and the cut-over both wait, the cut-over after retiring the old stream" =
      let sc = good.systemd.services.bnox-nats-move.script; p = builtins.readFile "${good.system.build.bnoxMovePrepare}/bin/bnox-move-prepare";
          w = "wait_copied shop-event-main shop-bg-event-main 'test.event.*.bg.shop.main'"; in
      !(lib.hasInfix "caught_up" sc) && lib.hasInfix "next_by_subj: $s" sc && lib.hasInfix "= 10037 ] && return 1" sc
      && lib.hasInfix ".state.messages // 0')\" != 0 ] && return 0" sc
      && lib.hasInfix "${w}" p
      && lib.hasInfix "if ! ${w}" sc
      && (let parts = lib.splitString "if ! ${w}" sc; before = lib.head parts; after = lib.last parts; in
        builtins.length parts == 2
        && lib.hasInfix "STREAM.UPDATE.shop-event-main\" \"$o\"" before && !(lib.hasInfix "STREAM.UPDATE.shop-bg-event-main" before)
        && lib.hasInfix "STREAM.UPDATE.shop-bg-event-main" after);
    "swap: the map's generation names the org's stream; others keep theirs; the retire timer runs daily" =
      let names = map (st: st.name) swap.bnox.nats.computed.streams; e = builtins.fromJSON swap.systemd.services.shop-main.environment.BNOX_STREAMS; in
      bnoxErrors swap == [ ] && has names "shop-bg-event-main-g2" && !(has names "shop-bg-event-main") && has names "shop-speirs-event-main"
      && e."shop-event-main".bg == "shop-bg-event-main-g2"
      && lib.hasInfix "case \"$o\" in shop-bg-event-main|shop-bg-event-main-g*)" swap.systemd.services.bnox-nats-move.script
      && lib.hasInfix "7 * 86400" swap.systemd.services.bnox-nats-retire.script && swap.systemd.timers.bnox-nats-retire.timerConfig.OnCalendar == "daily";
    "swap: a map entry naming no thing stream or org is refused" =
      anyMsg swapBad "bnox.nats.map.\"shop-event-main\".nope" && anyMsg swapBad "bnox.nats.map.\"ghost-event-main\".bg";
    "validate: org streams' subjects, retired streams, thing-wide buckets; moved durables accepted (spec 2737 §10)" =
      let v = good.bnox.validate.text; in
      lib.hasInfix "== streams per org" v && lib.hasInfix "STREAM.INFO.shop-bg-event-main" v && lib.hasInfix "/var/lib/bnox/nats/retired" v
      && lib.hasInfix "bucket shop-prices is thing-wide" v && lib.hasInfix "by_start_sequence" v;
    "probe org (D096): a small validate-none stream per thing split, the default's durables in it, installs denied it; not in BNOX_ORGS" =
      let st = lib.findFirst (s: s.name == "shop-validate-none-command-main") null good.bnox.nats.computed.streams; i = inst.bnox.nats.computed.identities; in
      st != null && st.maxBytes == null && st.maxMsgs == 1000 && st.softBytes == 1048576 && st.maxAgeDays == (lib.findFirst (s: s.name == "shop-bg-command-main") null good.bnox.nats.computed.streams).maxAgeDays && st.discardOld && st.subjects == [ "test.command.*.validate-none.shop.main" "test.command.*.validate-none.shop.main.>" ]
      && lib.any (k: k.durable == "audit" && k.stream == "shop-validate-none-event-journal") good.bnox.nats.computed.ownConsumers
      && has i.shop.publish "$JS.API.CONSUMER.MSG.NEXT.shop-validate-none-command-main.>" && has i."shop~v2".subscribeDeny "test.*.*.validate-none.shop.>"
      && !(builtins.elem "validate-none" (builtins.fromJSON good.systemd.services.shop-main.environment.BNOX_ORGS));
    "disk (D095): the move checks free space first; attention watches the store's disk; validate reports failed writes" =
      lib.hasInfix "Nothing copied." good.systemd.services.bnox-nats-move.script && lib.hasInfix "df -B1 --output=avail /var/lib/nats" good.systemd.services.bnox-nats-move.script
      && lib.hasInfix "the store's disk at" good.systemd.services.bnox-store-attention.script
      && lib.hasInfix "no space left on device" good.bnox.validate.text;
    "install: the refusals of spec 2737 §1" =
      anyMsg instBad "org \"-\" is not one of shop's orgs" && anyMsg instBad "org \"nope\" is not one of shop's orgs"
      && anyMsg instBad "org \"speirs\" of shop is given to two installs" && anyMsg instBad "two installs of shop have the suffix \"a\""
      && anyMsg instBad "(installOf ghost): names no enabled thing";
    "attention: a timer and its actor" = good.systemd.timers ? "bnox-store-attention" && has ids.bnox-store.publish "test.event.bnox-store.-.host.attention.>";
    "reload: users and permissions reload the broker" =
      lib.hasInfix "systemctl reload nats.service" good.systemd.services.bnox-nats-auth.script
      && good.systemd.services.nats.serviceConfig.ExecReload != null;
    "bad host: a watch offer may not publish" = anyMsg bad "is a watch offer and lists publish cells";
    "bad host: a watch offer may not write a bucket" = anyMsg bad "grants write on bucket \"ok\"";
    "bad host: consume names a split the owner lacks" = anyMsg bad "consume \"event.gone\"";
    "bad host: a consumer on a split the owner lacks" = anyMsg bad "consumer \"lost\" is on \"event.gone\"";
    "bad host: a bucket name, history and ttl" =
      anyMsg bad "bucket \"Bad-Name\" is not" && anyMsg bad "has history 99" && anyMsg bad "has ttl \"soon\"";
    "agents: hostInstall switches" =
      good.users.users.che.shell == pkgs.bashInteractive && good.programs.nix-ld.enable
      && good.systemd.services.che-main.environment.NIX_LD != null
      && lib.hasInfix "AF_UNIX" good.systemd.services.che-main.serviceConfig.RestrictAddressFamilies;
    "agents: {home} in execStart, caps" =
      good.systemd.services.che-main.serviceConfig.ExecStart == "/var/lib/che/.local/bin/hermes gateway run"
      && good.systemd.services.che-main.serviceConfig.CPUQuota == "100%" && good.systemd.services.che-main.serviceConfig.MemoryMax == "1500M";
    "agents: kept but stopped" = good.systemd.services.che-main.wantedBy == [ ];
    "stopped: nothing wants, requires or starts a stopped unit (v0.6.4)" =
      noPull good && noPull stoppedMore
      && lib.all (u: has stoppedMore.bnox.computed.stoppedUnits u) [ "che-main" "shop-main" "shop-front" "agentbox-sandbox-kiem" ];
    "stopped: a caller is still ordered after a stopped callee, without wanting it" =
      let u = stoppedMore.systemd.services.caller-main; in
      has u.after "shop-main.service" && !(has u.wants "shop-main.service") && has u.wants "bnox-nats-space-shop.service";
    "stopped: a slot change try-restarts a stopped unit, restarts a running one" =
      lib.hasInfix "systemctl try-restart shop-main" stoppedMore.systemd.services."bnox-secret-shop-nats_seed".script
      && lib.hasInfix "systemctl restart shop-main" good.systemd.services."bnox-secret-shop-nats_seed".script
      && lib.hasInfix "systemctl try-restart che-main" good.systemd.services."bnox-secret-che-nats_seed".script;
    "build: root's build never writes in the thing's home (v0.6.4)" =
      let
        b = pinnedChe.systemd.services.che-build;
        env = b.environment;
      in
      !(lib.hasPrefix "/var/lib/che" (env.HOME or "/root"))
      && env.XDG_CACHE_HOME == "/var/cache/bnox/build/che" && b.serviceConfig.CacheDirectory == "bnox/build/che"
      && !(lib.hasInfix "/var/lib/che" b.serviceConfig.ReadWritePaths)
      && !(lib.hasInfix "/var/lib/che" b.script)
      && lib.hasInfix "echo \"bnox: che is kept stopped: not restarted\"" b.script;
    "build: a root-owned ~/.cache and ~/images from older builds are fixed up" =
      let f = pinnedChe.systemd.services.bnox-pins-home-fixup; in
      has f.wantedBy "multi-user.target" && lib.hasInfix "for name in che;" f.script
      && lib.hasInfix "rm -rf -- \"$c/nix\"" f.script && lib.hasInfix "chown -h \"$name:$name\"" f.script
      && !(good.systemd.services ? bnox-pins-home-fixup);
    "agents: another thing's artifact in a slot, read-only" =
      lib.any (r: lib.hasPrefix "L+ /var/lib/che/plugins/shop - - - - " r && lib.hasSuffix "/shop/plugin" r) good.systemd.tmpfiles.rules;
    "agents: host files under a declared folder" =
      lib.any (r: lib.hasPrefix "L+ /var/lib/che/briefs/shop.md - - - - /nix/store/" r) good.systemd.tmpfiles.rules;
    "keys: a named key with consent (D018)" =
      has good.systemd.services.che-main.serviceConfig.LoadCredential "person-bh_mcp:/var/lib/bnox/nats/bh_mcp.seed"
      && good.systemd.services.che-main.environment.BNOX_PEOPLE == "[\"bh_mcp\"]";
    "keys: a gateway gets its mode's consented keys" =
      has good.systemd.services.gw-main.serviceConfig.LoadCredential "person-bh_mcp:/var/lib/bnox/nats/bh_mcp.seed";
    "keys: a container gateway's people reach inside the container (2UVA)" =
      gwc.virtualisation.oci-containers.containers.gwc-main.environment.BNOX_PEOPLE == "[\"bh_mcp\"]"
      && gwc.virtualisation.oci-containers.containers.gwc-main.environment.BNOX_PEOPLE_KEYS == "/run/bnox/credentials"
      && has gwc.virtualisation.oci-containers.containers.gwc-main.volumes "/run/credentials/podman-gwc-main.service:/run/bnox/credentials:ro";
    "BNOX_GRANTS: each grant and the orgs it covers (D050)" =
      builtins.fromJSON good.systemd.services.che-main.environment.BNOX_GRANTS == { "host.echo" = [ "-" ]; "shop.buyer" = [ "bg" "speirs" ]; };
    "people's grants: each held mode's orgs and grants (D051)" =
      builtins.fromJSON good.systemd.services.che-main.environment.BNOX_PEOPLE_GRANTS
      == { bh_mcp = { orgs = [ "bg" ]; grants = { "shop.buyer" = [ "bg" ]; }; }; };
    "gateway: units are told the manifest's mode (D065)" =
      good.systemd.services.gw-main.environment.BNOX_GATEWAY_MODE == "mcp"
      && gwc.virtualisation.oci-containers.containers.gwc-main.environment.BNOX_GATEWAY_MODE == "mcp"
      && !(good.systemd.services.che-main.environment ? BNOX_GATEWAY_MODE);
    "per install: the host sets a second install's mode and callees (D064, D065)" =
      let e = perInstall.systemd.services.gw2-main; in
      bnoxErrors perInstall == [ ]
      && e.environment.BNOX_GATEWAY_MODE == "admin"
      && has e.serviceConfig.LoadCredential "person-bh_admin:/var/lib/bnox/nats/bh_admin.seed"
      && !(lib.any (c: lib.hasPrefix "person-bh_mcp" c) e.serviceConfig.LoadCredential)
      && builtins.fromJSON e.environment.BNOX_DEPS == { shop = ">=3 <4"; }
      && perInstall.systemd.services.gw-main.environment.BNOX_GATEWAY_MODE == "mcp"
      && builtins.fromJSON perInstall.systemd.services.gw-main.environment.BNOX_DEPS == { };
    "per install: a host-set callee must be an enabled thing (D064, D057)" =
      anyErr perInstallBad "declares dependency \"nope\", but no enabled thing named \"nope\" exists";
    "per install: a host-set mode its people don't consent to places no key (D064, D018)" =
      lib.any (w: lib.hasInfix "gateway gw2 (mode mcp) holds no keys: no person's mcp mode is heldBy gw2" w) perInstallBad.warnings
      && !(perInstallBad.systemd.services.gw2-main.serviceConfig ? LoadCredential);
    "modes keep \"-\": a person's no-org grant is its modes' too (D066)" =
      let dids = dash.bnox.nats.computed.identities; in
      has dids.bh_admin.publish "test.command.bh_admin.-.shop.main.buy"
      && has dids.bh_admin.publish "test.command.bh_admin.bg.shop.main.buy"
      && !(has dids.bh_admin.publish "test.command.bh_admin.speirs.shop.main.buy")
      && builtins.fromJSON dash.systemd.services.gw-main.environment.BNOX_PEOPLE_GRANTS
        == { bh_mcp = { orgs = [ "bg" ]; grants = { "shop.buyer" = [ "bg" "-" ]; }; }; };
    "modes keep \"-\" only when the person's grant has it (D066)" =
      !(has ids.bh_admin.publish "test.command.bh_admin.-.shop.main.buy");
    "checks as a held mode: run under its key (D051)" =
      let v = good.bnox.validate.text; in lib.hasInfix "as/*/" v && lib.hasInfix "LoadCredential=person-$actor" v;
    "checks as a held mode: key, actor and inbox are set in the unit, after its environment file (v0.6.3)" =
      let
        v = good.bnox.validate.text;
        w = good.bnox.validate.checkAsText;
        # the thing's EnvironmentFile= wins over --setenv, and --setenv does
        # not expand %d: nothing a held-key check needs may go through it
        setenvs = builtins.filter (l: lib.hasInfix "--setenv" l) (lib.splitString "\n" v);
      in
      !(lib.any (l: lib.hasInfix "%" l || lib.hasInfix "BNOX_CHECK_KEY" l || lib.hasInfix "BNOX_NATS_" l) setenvs)
      && lib.hasInfix "/bin/bnox-check-as \"$actor\" \"test.inbox.$actor\" \"$exe\")" v
      && lib.hasInfix "\"\${cmd[@]}\"" v
      && lib.hasInfix "BNOX_CHECK_KEY=\"$CREDENTIALS_DIRECTORY/person-$actor\"" w
      && lib.hasInfix "BNOX_NATS_ACTOR=$actor" w
      && lib.hasInfix "BNOX_NATS_INBOX=$inbox" w
      && lib.hasInfix "export BNOX_CHECK_KEY BNOX_NATS_ACTOR BNOX_NATS_INBOX" w;
    "checks of a key-holding thing: told each held mode's orgs and grants (D054)" =
      builtins.fromJSON good.bnox.validate.checkEnv.che.BNOX_PEOPLE_GRANTS
      == builtins.fromJSON good.systemd.services.che-main.environment.BNOX_PEOPLE_GRANTS
      && !(good.bnox.validate.checkEnv.shop ? BNOX_PEOPLE_GRANTS);
    "keys: a placement without consent is refused" = anyErr keysBad "does not let it hold";
    "packages: {package} in execStart" =
      good.systemd.services.shop-front.serviceConfig.ExecStart == "/var/lib/bnox/packages/shop/front.current/bin/front --port 18300";
    "static site: served from its artifact" = lib.hasInfix "/site/public\n  file_server" good.bnox.inbound.computed."site.test".config;
    "agents bad: switches on a container, a slot not declared, a file outside" =
      anyErr agentsBad "does not declare in uses" && anyErr agentsBad "outside the folders it declares";
    "order: a unit requires the broker and its keys; it wants its own setup, ordered after it, and checks it before starting (v0.11.2, D145)" =
      let u = good.systemd.services.caller-main; in
      has u.requires "nats.service" && has u.requires "bnox-nats-keygen.service"
      && !(has u.requires "bnox-nats-space-caller.service") && has u.wants "bnox-nats-space-caller.service" && has u.after "bnox-nats-space-caller.service"
      && lib.any (x: lib.hasInfix "bnox-space-ready-caller-main" x) u.serviceConfig.ExecStartPre
      && has u.partOf "nats.service";
    "order (v0.11.2, D145): no unit requires, binds to or is requisite of a space unit" =
      lib.all (n: let u = good.systemd.services.${n}; in
        !(lib.any (r: lib.hasPrefix "bnox-nats-space-" r) ((u.requires or [ ]) ++ (u.bindsTo or [ ]) ++ (u.requisite or [ ]))))
        (builtins.filter (n: !(lib.hasPrefix "bnox-nats-" n)) (builtins.attrNames good.systemd.services));
    "order: a unit wants its callees' setup and units" =
      let u = good.systemd.services.caller-main; in
      has u.after "bnox-nats-space-shop.service" && has u.wants "shop-main.service" && has u.after "shop-front.service"
      && !(has u.requires "shop-main.service");
    "order: a part and a container are ordered too" =
      has good.systemd.services.agentbox-sandbox-kiem.wants "bnox-nats-space-agentbox.service" && has good.systemd.services.agentbox-sandbox-kiem.after "bnox-nats-space-agentbox.service";
    "start check: before the unit, as its own key" =
      let pre = good.systemd.services.caller-main.serviceConfig.ExecStartPre; in
      builtins.isList pre && lib.any (x: lib.hasPrefix "+/nix/store/" x && lib.hasInfix "bnox-start-check-caller-main" x) pre;
    "start check: none without a ranged callee (only the space check)" = !(lib.any (x: lib.hasInfix "bnox-start-check" x) good.systemd.services.shop-main.serviceConfig.ExecStartPre);
    "order: a callee cycle is refused" = anyErr cycle "a callee cycle: loopa → loopb → loopa";
    "validate: subscriptions probed, a watch grant accepted, another org refused" =
      let sc = good.bnox.nats.computed.subChecks.p_kiem; in
      lib.any (c: c.subject == "test.event._bnox_validate_.bg.shop.main._bnox_validate_" && c.expect == "accept") sc
      && lib.any (c: c.subject == "test.event.che.speirs.shop.main._bnox_validate_" && c.expect == "reject") sc;
    "validate: a streamed-replies check for an owner that answers many times" =
      lib.any (r: r.responder == "shop" && r.replies == 3 && lib.hasPrefix "test.request." r.subject) good.bnox.nats.computed.responseChecks;
    "validate: one script, every part" =
      let v = good.bnox.validate.text; in
      lib.all (p: lib.hasInfix p v) [ "== broker" "== the echo fixture" "== outbound" "== loopback" "== inbound" "== things' checks" ];
    "validate: the echo round trip and an ungranted caller" =
      let v = good.bnox.validate.text; in
      lib.hasInfix "request test.request.bnox-validate.-.bnox_echo.ping.validate" v && lib.hasInfix "request test.request.ops.-.bnox_echo.ping.validate" v;
    "validate: a thing's checks run as it, from its pinned build" =
      let v = good.bnox.validate.text; in
      lib.hasInfix "/var/lib/bnox/packages/shop/checks.current/bin" v && lib.hasInfix "run_check \"shop/$(basename \"$exe\")\" shop" v;
    # v0.6.1 (bnox_auth on bghubtest): a thing made only of separate parts
    # has no unit, yet its checks are told the thing's identity
    "validate: an all-parts thing's checks are told what a unit is (v0.6.1)" =
      let e = good.bnox.validate.checkEnv.allparts; in
      e.BNOX_THING == "allparts" && e.BNOX_NATS_ACTOR == "allparts" && e.BNOX_NATS_ROOT == "test"
      && e.BNOX_CHECK_MODE == "validate" && !(e ? BNOX_PART);
    "validate: a thing's checks are told its unit's environment" =
      good.bnox.validate.checkEnv.shop.BNOX_THING == "shop" && good.bnox.validate.checkEnv.shop ? BNOX_NATS_ACTOR;
    "validate: the host's checks" = lib.hasInfix "host-ok/bin/*" good.bnox.validate.text;
    "validate: the static site answers through Caddy" = lib.hasInfix "code site.test /" good.bnox.validate.text;
    "fixtures: echo from bnox's own source, granted to bnox-validate" =
      good.bnox.things.bnox_echo.fixture && has ids.bnox-validate.publish "test.request.bnox-validate.-.bnox_echo.ping.>"
      && lib.hasInfix "bnox-echo" good.systemd.services.bnox_echo-main.serviceConfig.ExecStart;
    # v0.6.2 (D053; bnox_auth's streams check on bghubtest)
    "all-parts: the thing's actor reads its streams' and durables' info, nothing more (D053)" =
      let p = ids.allparts.publish; in
      has p "$JS.API.STREAM.INFO.allparts-bg-command-work" && has p "$JS.API.CONSUMER.INFO.allparts-bg-command-work.>"
      && has p "$JS.API.CONSUMER.NAMES.allparts-bg-command-work"
      && !(lib.any (c: lib.hasInfix "MSG.NEXT.allparts" c || lib.hasInfix "MSG.GET.allparts" c || lib.hasPrefix "$JS.ACK.allparts" c
        || lib.hasPrefix "$JS.API.CONSUMER.DELETE.allparts" c) p);
    "parts: a part pulls and acks the durables it names (D039)" =
      has ids.kiem.publish "$JS.API.CONSUMER.MSG.NEXT.agentbox-bg-command-tasks.tasks"
      && has ids.kiem.publish "$JS.ACK.agentbox-bg-command-tasks.tasks.>"
      && !(lib.any (c: lib.hasPrefix "$JS.API.CONSUMER.CREATE.agentbox-bg-command-tasks" c) ids.kiem.publish);
    "parts: a part reads and writes the buckets it names (D042)" =
      has ids.kiem.publish "$KV.agentbox-notes.>" && has ids.kiem.publish "$JS.API.DIRECT.GET.KV_agentbox-notes.>";
    "parts: a part gets its own slots, not the thing's (D041)" =
      has svc.EnvironmentFile "-/var/lib/bnox/secrets/agentbox/sandbox_key"
      && !(has svc.EnvironmentFile "-/var/lib/bnox/secrets/agentbox/proxy_key");
    "parts: a thing with a non-separate component keeps its consumer rights" =
      has ids.agentbox.publish "$JS.API.CONSUMER.MSG.NEXT.agentbox-bg-event-tamper.>";
    "parts: an all-parts thing's actor has no consumer rights (D040, D053: info only)" =
      !(lib.any (c: lib.hasPrefix "$JS.API.CONSUMER" c && lib.hasInfix "allparts-" c
        && !(lib.hasPrefix "$JS.API.CONSUMER.INFO." c || lib.hasPrefix "$JS.API.CONSUMER.NAMES." c || lib.hasPrefix "$JS.API.CONSUMER.LIST." c)) ids.allparts.publish)
      && has ids.allparts.publish "$JS.API.DIRECT.GET.KV_test-contracts.>";
    # v0.7.0 (D056): the offers a caller needs
    "deps offers: a granted needed offer passes, and BNOX_DEPS keeps the range" =
      !(anyErr good "bnox D056") && !(lib.any (w: lib.hasInfix "D056" w) good.warnings)
      && good.systemd.services.caller-main.environment.BNOX_DEPS == builtins.toJSON { shop = ">=3 <4"; };
    "deps offers: a needed offer not granted is refused" = anyErr noGrant "caller needs shop.buyer granted to caller";
    "deps offers: an offer the callee does not declare is refused" = anyErr undeclared "needs shop's offer \"nope\", which shop does not declare";
    "deps offers: a grant covering fewer orgs is warned" = lib.any (w: lib.hasInfix "grant to che leaves out the org(s) speirs (bnox D056)" w) narrow.warnings && !(anyErr narrow "bnox D056");
    "deps offers: a grant of no org (\"-\") is not warned (v0.7.1)" = !(lib.any (w: lib.hasInfix "D056" w) noOrg.warnings) && !(anyErr noOrg "bnox D056");
    "deps offers: a part's needs are checked against its own actor, within its thing's" =
      anyErr partNeeds "allparts needs shop.buyer granted to allparts-worker"
      && anyErr partNeeds "part allparts.worker uses shop's offer \"watch\", which allparts's deps do not name"
      && !(anyErr partNeeds "granted to allparts:");
    # v0.7.0 (D057)
    "fixed name: another host name is refused" = anyErr renamed "\"caller2\" may only be installed as \"caller\"" && !(anyErr good "bnox D057");
    "parts bad: a durable or bucket the thing does not declare" = anyErr partsBad "uses durable \"nope\"" && anyErr partsBad "uses bucket \"nope\"";
    "bad host: a cell outside the space is refused" = anyMsg bad "is outside rogue's space";
    "bad host: an offer without {actor} and {org} is refused" = anyMsg bad "without {actor} and {org}";
    "bad host: an undeclared split is refused" = anyMsg bad "does not declare under command";
    "bad host: a duplicate actor name across types is refused" = anyMsg bad "registered by the host and by bnox";
  };

  failed = builtins.attrNames (lib.filterAttrs (_: ok: !ok) expectations);
  pkgs = nixpkgs.legacyPackages.${system};
in
{
  inherit expectations failed;
  goodHost = host { };
  inherit bkCov;
  check = pkgs.runCommand "bnox-broker-eval" { } (
    if failed == [ ] then
      "echo ${toString (builtins.length (builtins.attrNames expectations))} expectations hold > $out"
    else
      "echo 'bnox broker eval: failed:' ${lib.escapeShellArgs failed} >&2; exit 1"
  );
}
