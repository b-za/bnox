# Evaluation tests for v0.5.0's traffic (bnox D009): rootless containers,
# outbound per actor and the lockdown. `nix flake check` builds
# checks.<linux>.traffic. Evaluated only: nothing runs.
{ nixpkgs, bnoxModule, system }:
let
  lib = nixpkgs.lib;
  fx = ../fixtures;

  host =
    extra:
    nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        bnoxModule
        {
          networking.hostName = "traffic-test";
          system.stateVersion = "26.05";
          fileSystems."/" = { device = "/dev/null"; fsType = "ext4"; };
          boot.loader.grub.enable = false;
          bnox.nats.root = "test";
          bnox.nats.storeMax = "40GiB";
          bnox.identity.packet = "${fx}/traffic/packet.json";
          bnox.things.box = { enable = true; fixture = true; source = "${fx}/traffic/box"; components.main = { }; };
          bnox.things.oldbox = { enable = true; fixture = true; source = "${fx}/traffic/box"; components.main.ingressPort = 18201; rootless = false; };
          bnox.fixtures.egress-probe.enable = true;
          bnox.things.agentbox = {
            enable = true;
            fixture = true; source = "${fx}/broker/agentbox";
            components.proxy = { };
            components.sandbox = { instances = [ "kiem" ]; outbound = [ "api.anthropic.com" ]; };
          };
          bnox.things.pod = {
            enable = true;
            fixture = true; source = "${fx}/traffic/pod";
            components.main = { };
            components.worker = { instances = [ "alice" "bob" ]; tighten.network = "none"; };
          };
          bnox.things.cell = {
            enable = true;
            fixture = true; source = "${fx}/traffic/cell";
            components.front = { };
            components.sbx = { instances = [ "zed" ]; };
          };
          # v0.6.0 (D034, D038): a thing's declarations
          bnox.things.decl = {
            enable = true;
            fixture = true; source = "${fx}/traffic/decl";
            components.web = { };
            components.job = { };
            env.LOG_LEVEL = "debug";
          };
          bnox.shared.folders = { bg-media = { org = "bg"; }; speirs-media = { org = "speirs"; }; old = { org = "bg"; }; };
          bnox.shared.grants = [
            { thing = "decl"; name = "media"; folder = "bg-media"; }
            { thing = "decl"; name = "media"; folder = "speirs-media"; }
            { thing = "decl"; name = "archive"; folder = "old"; }
          ];
          # v0.7.0 (D055): lib shares its libraries with decl (a container and
          # a host-install unit, two orgs) and zed (a container part, one org)
          bnox.things.lib = { enable = true; fixture = true; source = "${fx}/traffic/lib"; components.main = { }; };
          bnox.shares.grants = [
            { owner = "lib"; share = "libraries"; reader = "decl"; }
            { owner = "lib"; share = "libraries"; reader = "zed"; mount = "/lib"; }
          ];
          # v0.8.0 (D063): one repo under two names; twinb pins its admin port
          bnox.things.twina = { enable = true; fixture = true; source = "${fx}/traffic/twin"; components.front = { }; components.sandbox = { }; };
          bnox.things.twinb = { enable = true; fixture = true; source = "${fx}/traffic/twin"; components.front = { }; components.sandbox = { }; portPins.admin = 19500; };
          bnox.identity.readers = [ "decl" ];
          bnox.outbound.grants = {
            zed = [ "anthropic.com" ];
            alice = [ "anthropic.com" ];
            box = [ "example.com" ]; # covers api., not smtp.:465
            egress_probe = [ "github.com" ];
            kiem = [ "any" ];
          };
          # v0.13.0 (D160): parts per instance get their ports from the host;
          # box asks in its own file, egress_probe is in bnox's register
          bnox.outbound.ports = { alice = 18121; kiem = 18122; zed = 18123; };
          bnox.inbound.grants = [
            { thing = "egress_probe"; component = "main"; routes = [ "/" ]; host = "local.test"; level = "local"; }
            { thing = "egress_probe"; component = "main"; routes = [ "/probe" ]; host = "pub.test"; level = "public"; sources = [ "192.0.2.0/24" ]; }
            { thing = "box"; component = "main"; host = "box.test"; level = "local"; }
            { thing = "decl"; component = "web"; host = "decl.test"; level = "public"; }
          ];
          # v0.6.0 (D036): Caddy and the builders are bnox's defaults; the host adds
          bnox.egress.allow = [ { user = "backup"; ports = [ 22 ]; } ];
        }
        extra
      ];
    };

  good = (host { }).config;
  # v0.8.3 (b-za/bnox#1): the host tightens a container part's CPU quota
  cpuTight = (host { bnox.things.pod.components.worker.tighten.cpuQuotaPercent = 50; }).config;
  # v0.9.0 (D068): the stricter value wins; part-only keys on a non-separate
  # component are refused; the OOM score is never lowered below 0
  limitTight = (host {
    bnox.things.pod.components.worker.tighten = { oomScoreAdjust = 1000; cpuWeight = 20; memoryHighMiB = 512; };
  }).config;
  limitLoose = (host {
    bnox.things.pod.components.worker.tighten = { oomScoreAdjust = 100; memorySwapMaxMiB = 64; };
  }).config;
  partOnlyBad = (host {
    bnox.things.box.components.main.partHardening = lib.mkForce { loopback = [ "nats" ]; imageUid = 1000; };
  }).config;
  oomNegative = builtins.tryEval (builtins.deepSeq
    (host { bnox.things.pod.components.worker.tighten.oomScoreAdjust = -500; }).config.systemd.services."podman-pod-worker-alice".serviceConfig.OOMScoreAdjust
    true);
  fx2 = (host { bnox.fixtures.sandbox-probe.enable = true; }).config;
  web = good.virtualisation.oci-containers.containers.decl-web // { serviceConfig = good.systemd.services.podman-decl-web.serviceConfig; };
  job = good.systemd.services.decl-job;
  st = { user = "decl"; group = "decl"; mode = "0700"; type = "d"; age = "-"; argument = ""; };
  envBad = (host { bnox.things.decl.env.NOPE = "x"; }).config;
  sharedBad = (host {
    bnox.shared.folders.mars = { org = "mars"; };
    bnox.shared.grants = [ { thing = "decl"; name = "nothing"; folder = "mars"; } ];
  }).config;
  # v0.7.0 (D055): shares refused
  sharesBad = (host {
    bnox.things.lib.shares = lib.mkForce {
      libraries = { state = "data"; path = "libraries/{org}/{reader}"; };
      noreader = { state = "data"; path = "libraries/{org}"; };
      escape = { state = "data"; path = "../{reader}"; };
      nostate = { state = "nope"; path = "x/{reader}"; };
    };
    bnox.shares.grants = lib.mkForce [
      { owner = "lib"; share = "libraries"; reader = "decl"; }
      { owner = "lib"; share = "libraries"; reader = "decl"; }
      { owner = "lib"; share = "libraries"; reader = "nobody"; }
      { owner = "lib"; share = "nothing"; reader = "decl"; }
      { owner = "lib"; share = "libraries"; reader = "lib"; }
      { owner = "lib"; share = "libraries"; reader = "zed"; orgs = [ "speirs" ]; }
      { owner = "ghost"; share = "libraries"; reader = "decl"; }
    ];
  }).config;
  shareDir = p: let e = good.systemd.tmpfiles.settings.bnox-state.${p}.d; in "${e.user}:${e.group}:${e.mode}";
  sharedTwice = (host {
    bnox.shared.folders.bg-more = { org = "bg"; };
    bnox.shared.grants = [ { thing = "decl"; name = "media"; folder = "bg-more"; } ];
  }).config;
  # v0.8.0 (D063): named ports refused
  portsBad = (host {
    bnox.things.twina.components.front.execStart = lib.mkForce "/bin/x {port:nope}";
    bnox.things.twina.portPins = { nope = 19600; admin = 19500; };
  }).config;
  # v0.13.0 (D160): proxy ports refused or warned
  proxyClash = (host { bnox.outbound.ports.zed = lib.mkForce 18120; }).config;
  proxyOnIngress = (host { bnox.outbound.ports.zed = lib.mkForce 18201; }).config;
  proxyNone = (host {
    bnox.things.agentbox.components.sandbox.instances = lib.mkForce [ "kiem" "lua" ];
    bnox.outbound.grants.lua = [ "any" ];
  }).config;
  proxyMismatch = (host { bnox.things.egress_probe.outboundPort = 18130; bnox.outbound.ports.nobody = 18140; }).config;
  proxyBase = (host { bnox.egress.proxyPortBase = 18100; }).config;
  portsProxy = (host { bnox.things.twina.portPins.admin = good.bnox.egress.computed.ports.box; }).config;
  allErrors = c: map (a: a.message) (builtins.filter (a: !a.assertion) c.assertions);
  anyErr = c: frag: lib.any (m: lib.hasInfix frag m) (allErrors c);
  bad = (host {
    bnox.outbound.grants.nobody = [ "x.com" ];
    bnox.things.cell.components.sbx.partHardening.loopback = [ 18300 ];
    bnox.things.pod.components.worker.partHardening = { network = "none"; loopback = [ 1 ]; };
    bnox.inbound.grants = [
      { thing = "box"; component = "main"; host = "wide.test"; level = "tailnet"; }
      { thing = "egress_probe"; component = "main"; routes = [ "/nope" ]; host = "nope.test"; level = "local"; }
      { thing = "pod"; component = "main"; host = "pod.test"; level = "local"; }
      { thing = "egress_probe"; component = "main"; routes = [ "/" ]; host = "local.test"; level = "local"; }
    ];
  }).config;
  site = h: good.bnox.inbound.computed.${h};
  vhost = h: good.services.caddy.virtualHosts.${h}.extraConfig;

  bnoxErrors = c: map (a: a.message) (builtins.filter (a: !a.assertion && lib.hasPrefix "bnox" a.message) c.assertions);
  anyMsg = c: frag: lib.any (m: lib.hasInfix frag m) (bnoxErrors c);
  warns = frag: lib.any (w: lib.hasInfix frag w) good.warnings;
  badWarns = frag: lib.any (w: lib.hasInfix frag w) bad.warnings;
  has = l: x: builtins.elem x l;
  out = good.bnox.egress.computed;
  actor = n: lib.findFirst (a: a.actor == n) null out.actors;
  rules = out.rulesText;

  box = good.systemd.services."podman-box-main";
  boxCtr = good.virtualisation.oci-containers.containers."box-main";
  oldCtr = good.virtualisation.oci-containers.containers."oldbox-main";
  probe = good.systemd.services."egress_probe-main";
  kiem = good.systemd.services."agentbox-sandbox-kiem";

  alice = good.virtualisation.oci-containers.containers."pod-worker-alice";
  aliceSvc = good.systemd.services."podman-pod-worker-alice";
  units = good.bnox.containers.computed;

  zed = good.virtualisation.oci-containers.containers."cell-sbx-zed";
  zedPort = toString out.ports.zed;

  expectations = {
    "fixtures: the sandbox probe from bnox, its image linked for its unit" =
      fx2.bnox.things.sandbox_probe.fixture
      && lib.any (r: lib.hasPrefix "L+ /var/lib/bnox/images/sandbox_probe/sbx.current - - - - /nix/store/" r) fx2.systemd.tmpfiles.rules
      && fx2.systemd.services ? "podman-sandbox_probe-sbx-probe";
    "fixtures: the egress probe from bnox's source" = good.bnox.things.egress_probe.fixture && lib.hasSuffix "-egress-probe" good.bnox.things.egress_probe.source;
    "small fixes: podman's folders from the first boot (G164)" =
      lib.all (r: has good.systemd.tmpfiles.rules r) [ "d /run/containers 0700 root root -" "d /run/libpod 0711 root root -" "d /var/cache/containers 0700 root root -" ];
    "small fixes: a rootless stop is not a failure" = good.systemd.services.podman-box-main.serviceConfig.SuccessExitStatus == "143 137";
    "small fixes: default outbound for Caddy and the builders, the host's added" =
      lib.any (a: a.user == "caddy" && a.ports == [ 80 443 ]) good.bnox.egress.allow
      && lib.any (a: a.group == "nixbld" && a.ports == [ ]) good.bnox.egress.allow
      && lib.any (a: a.user == "backup") good.bnox.egress.allow;
    "small fixes: a NATS container with a route is probed through Caddy (G114 on the host)" =
      lib.hasInfix "code decl.test /app" good.bnox.validate.text;
    # v0.6.1 (D036 point 5; bnox_auth on bghubtest): podman's forwarder
    # reaches the container at 10.0.2.100; only a container with a route
    "G114: a slirp container with a route allows its own address (v0.6.1)" =
      lib.hasInfix "10.0.2.100" web.serviceConfig.IPAddressAllow
      && !(lib.hasInfix "10.0.2.100" good.systemd.services."podman-pod-worker-alice".serviceConfig.IPAddressAllow);
    "declared: env defaults with {thing}, the host overrides a declared key" =
      web.environment.LOG_LEVEL == "debug" && web.environment.SITE == "decl.example" && web.environment.PORT == "18400";
    "declared: the host may not set an undeclared env key" = anyErr envBad "does not declare";
    "declared: what every unit is told" =
      web.environment.BNOX_THING == "decl" && web.environment.BNOX_PART == "web" && web.environment.BNOX_HOME == "/var/lib/decl"
      && web.environment.NATS_URL == "nats://10.0.2.2:4222" && web.environment.BNOX_NATS_ACTOR == "decl"
      && web.environment.BNOX_NATS_CONTRACTS == "test-contracts" && web.environment.BNOX_ORGS == "[\"-\",\"bg\",\"speirs\"]"
      && web.environment.BNOX_DEPS == "{}";
    "declared: BNOX_GRANTS, an empty table without grants (D050)" = web.environment.BNOX_GRANTS == "{}";
    "declared: the granted address (D024)" =
      web.environment.BNOX_BASE_URL == "https://decl.test" && lib.hasInfix "https://decl.test/app" web.environment.BNOX_INBOUND;
    "declared: state under the user's home, mounted" =
      has web.volumes "/var/lib/decl/state/db:/state" && web.environment.BNOX_STATE_DB == "/state"
      && web.environment.BNOX_STATE == builtins.toJSON { db."*" = "/state"; }
      && good.systemd.tmpfiles.settings.bnox-state."/var/lib/decl/state/db".d == st;
    # v0.6.1 (bnox_auth on bghubtest): the parent is made, owned by the
    # thing, or tmpfiles makes it as root and refuses to go on; one entry for
    # the home the container and the host-install unit share
    "declared: the state folder's parent is the thing's (v0.6.1)" =
      good.systemd.tmpfiles.settings.bnox-state."/var/lib/decl/state".d == st
      && good.systemd.tmpfiles.settings.bnox-state."/var/lib/decl/state/cache".d == st;
    "validate: checks each state folder's user and mode (v0.6.1)" =
      lib.hasInfix "stat -c '%U:%a' /var/lib/decl/state)\" != decl:700" good.bnox.validate.text;
    # v0.7.0 (D055): shares
    "shares: each reader's leaf is the owner's, in the reader's group, 2750" =
      shareDir "/var/lib/lib/state/data/libraries/bg/decl" == "lib:decl:2750"
      && shareDir "/var/lib/lib/state/data/libraries/speirs/decl" == "lib:decl:2750"
      && shareDir "/var/lib/lib/state/data/libraries/bg/zed" == "lib:cell-zed:2750"
      && !(good.systemd.tmpfiles.settings.bnox-state ? "/var/lib/lib/state/data/libraries/speirs/zed");
    "shares: every folder above a leaf is traverse-only for the owner's readers" =
      lib.all (p: shareDir p == "lib:lib-shares:0710") [
        "/var/lib/lib" "/var/lib/lib/state" "/var/lib/lib/state/data" "/var/lib/lib/state/data/libraries" "/var/lib/lib/state/data/libraries/bg"
      ]
      && good.users.groups ? lib-shares && has good.users.users.decl.extraGroups "lib-shares" && has good.users.users.cell-zed.extraGroups "lib-shares";
    # v0.7.0-rc.3 (bghubtest): NixOS re-applies a createHome home's mode and
    # group at every switch, so homes that tmpfiles opens are not createHome
    "shares: the owner's home is tmpfiles' alone, not NixOS's createHome" =
      !good.users.users.lib.createHome && shareDir "/var/lib/lib" == "lib:lib-shares:0710" && good.users.users.decl.createHome;
    "reads: a read target's home is tmpfiles' alone" =
      !good.users.users.cell-zed.createHome && has good.systemd.tmpfiles.rules "d /var/lib/cell-zed 0710 cell-zed cell-zed-read -";
    "shares: a container reader gets each leaf read-only, per org" =
      has web.volumes "/var/lib/lib/state/data/libraries/bg/decl:/shares/lib/libraries/bg:ro"
      && has web.volumes "/var/lib/lib/state/data/libraries/speirs/decl:/shares/lib/libraries/speirs:ro"
      && has good.virtualisation.oci-containers.containers.cell-sbx-zed.volumes "/var/lib/lib/state/data/libraries/bg/zed:/lib/bg:ro";
    "shares: a host-install reader gets ReadOnlyPaths" =
      has job.serviceConfig.ReadOnlyPaths "/var/lib/lib/state/data/libraries/bg/decl";
    "shares: the owner and its readers are told" =
      builtins.fromJSON good.systemd.services.lib-main.environment.BNOX_SHARES == { libraries = { bg = [ "decl" "zed" ]; speirs = [ "decl" ]; }; }
      && builtins.fromJSON web.environment.BNOX_SHARED_IN == { "lib.libraries" = { bg = "/shares/lib/libraries/bg"; speirs = "/shares/lib/libraries/speirs"; }; }
      && (builtins.fromJSON job.environment.BNOX_SHARED_IN)."lib.libraries".bg == "/var/lib/lib/state/data/libraries/bg/decl";
    "shares: refused at evaluation" =
      anyErr sharesBad "its path must contain {reader}" && anyErr sharesBad "must be relative, without"
      && anyErr sharesBad "in state \"nope\", which it does not declare" && anyErr sharesBad "granted twice"
      && anyErr sharesBad "\"nobody\" is no thing, agent or separate part" && anyErr sharesBad "declares no share \"nothing\""
      && anyErr sharesBad "an owner does not share with itself" && anyErr sharesBad "org \"speirs\" is not in both"
      && anyErr sharesBad "\"ghost\" is no enabled thing";
    "shares: validate checks each leaf and its neighbours" =
      lib.hasInfix "== shares" good.bnox.validate.text
      && lib.hasInfix "stat -c '%U:%G:%a' /var/lib/lib/state/data/libraries/bg/zed" good.bnox.validate.text
      && lib.hasInfix "--init-groups -- ls /var/lib/lib/state/data/libraries/bg/zed" good.bnox.validate.text;
    "declared: a host-install unit gets its state path and {home}" =
      job.environment.BNOX_STATE_CACHE == "/var/lib/decl/state/cache" && job.serviceConfig.ExecStart == "/var/lib/decl/bin/job"
      && job.environment.NATS_URL == "nats://127.0.0.1:4222";
    "declared: tmp" = has web.extraOptions "--tmpfs=/tmp:rw,size=512m,mode=1777";
    "declared: shared folders, one per org, at <mount>/<org>" =
      has web.volumes "/var/lib/bnox/shared/bg-media:/media/bg" && has web.volumes "/var/lib/bnox/shared/speirs-media:/media/speirs"
      && has web.extraOptions "--group-add=keep-groups"
      && has good.systemd.tmpfiles.rules "d /var/lib/bnox/shared/bg-media 2770 root bnox-shared-bg-media -"
      && has good.users.users.decl.extraGroups "bnox-shared-bg-media";
    "declared: a read-only shared folder" = has job.serviceConfig.ReadOnlyPaths "/var/lib/bnox/shared/old";
    "declared: the packet, mounted read-only for a granted reader" =
      lib.any (v: lib.hasSuffix ":/run/bnox/identity/packet.json:ro" v) web.volumes
      && web.environment.BNOX_IDENTITY_PACKET == "/run/bnox/identity/packet.json";
    # v0.7.1 (D059)
    "shared: BNOX_SHARED names each folder's org and path" =
      builtins.fromJSON web.environment.BNOX_SHARED == { media = { bg = "/media/bg"; speirs = "/media/speirs"; }; }
      && builtins.fromJSON job.environment.BNOX_SHARED == { archive = { bg = "/var/lib/bnox/shared/old"; }; media = { bg = "/var/lib/bnox/shared/bg-media"; speirs = "/var/lib/bnox/shared/speirs-media"; }; };
    "shared: two folders of one org under one name are refused" = anyErr sharedTwice "two folders of org \"bg\" (bnox D059)";
    "declared: a shared folder of an unknown org is refused" = anyErr sharedBad "which is not in the identity packet";
    "declared: a grant the thing did not ask for is refused" = anyErr sharedBad "which it does not ask for";
    "good host: no bnox errors" = bnoxErrors good == [ ];
    # rootless containers (D009 point 2)
    "rootless: podman runs as the thing's user" = boxCtr.podman.user == "box" && box.serviceConfig.User == "box";
    "rootless: the thing's user lingers, with subordinate ids" = good.users.users.box.linger && good.users.users.box.autoSubUidGidRange;
    "rootless: slots as credentials, files stay root-only" =
      has box.serviceConfig.LoadCredential "token:/var/lib/bnox/secrets/box/token"
      && has boxCtr.environmentFiles "/run/credentials/podman-box-main.service/token";
    "rootless: bnox's runtime dir, cgroupfs" = box.environment.XDG_RUNTIME_DIR == "/run/bnox/rootless/box" && box.environment ? CONTAINERS_CONF_OVERRIDE;
    "rootless: no private mount namespace (G167)" = !(box.serviceConfig ? ProtectSystem) && !(box.serviceConfig ? ReadWritePaths);
    "rootless: still the cgroup's IP rules" = box.serviceConfig.IPAddressDeny == "any";
    "rootless: the image is loaded as the user before start" = lib.hasInfix "bnox-load-box-main" box.preStart;
    "rootful when the host says so" = !(oldCtr ? podman && oldCtr.podman != null && oldCtr.podman.user != "root") && has oldCtr.environmentFiles "/var/lib/bnox/secrets/oldbox/token";
    "rootful thing: no lingering" = good.users.users.oldbox.linger != true;
    "linger-users stays active after its run (D163)" =
      good.systemd.services.linger-users.serviceConfig.RemainAfterExit == true
      && has good.systemd.services.podman-box-main.wants "linger-users.service";
    # outbound per actor (D009 point 1)
    "overlap: a parent domain covers a subdomain" = has (actor "box").granted "api.example.com:443";
    "overlap: a named port the host did not grant is dropped" = has (actor "box").dropped "smtp.example.com:465";
    "overlap: dropped asks are warned" = warns "box asks for outbound the host does not grant: smtp.example.com:465";
    "overlap: a thing's \"any\" is not needed for the host's narrower list" = (actor "egress_probe").granted == [ "github.com:443" "api.github.com:443" ];
    "a part is its own actor (kiem), host any + part's list" = has (actor "kiem").granted "api.anthropic.com:443";
    "each proxied actor has its own proxy user and unit" =
      good.users.users ? "bnox-out-box" && good.systemd.services ? "bnox-out-box" && good.systemd.services ? "bnox-out-kiem";
    "ports (D160): the host's, the thing's own, the register's" =
      out.ports == { alice = 18121; box = 18120; egress_probe = 18111; kiem = 18122; zed = 18123; }
      && out.portSources.box == "its own file" && out.portSources.egress_probe == "bnox's register" && out.portSources.zed == "bnox.outbound.ports.zed";
    "ports (D160): a port the register does not list is warned, not refused" =
      warns "box asks for proxy port 18120, which bnox's register does not list for it" && allErrors good == [ ];
    "ports (D160): a port other than the register's is warned and kept" =
      lib.any (w: lib.hasInfix "egress_probe asks for proxy port 18130, but bnox's register gives it 18111" w) proxyMismatch.warnings
      && proxyMismatch.bnox.egress.computed.ports.egress_probe == 18130;
    "ports (D160): a host override for no proxy is warned" =
      lib.any (w: lib.hasInfix "bnox.outbound.ports.nobody: nobody has no outbound proxy" w) proxyMismatch.warnings;
    "ports (D160): a clash is refused, naming both" = anyErr proxyClash "proxy port 18120 is wanted by box (its own file), zed (bnox.outbound.ports.zed)";
    "ports (D160): a proxy on an ingressPort is refused" = anyErr proxyOnIngress "proxy port 18201 of zed is also oldbox.main's ingressPort";
    "ports (D160): a proxy with no port is refused, naming it" = anyErr proxyNone "lua has an outbound grant but no proxy port";
    "ports (D160): proxyPortBase is gone" = anyErr proxyBase "bnox v0.13.0 (D160)";
    "ports (D160): validate checks each proxy holds its port" =
      let v = good.bnox.validate.text; in
      lib.hasInfix "box's proxy holds port 18120 (its own file)" v && lib.hasInfix "( sport = :18111 )" v;
    "a host-install unit learns its proxy" = probe.environment.HTTPS_PROXY == "http://127.0.0.1:18111";
    "a part's unit learns its proxy" = kiem.environment.HTTPS_PROXY == "http://127.0.0.1:18122";
    "a rootless container reaches its proxy through slirp" = boxCtr.environment.HTTPS_PROXY == "http://10.0.2.2:18120";
    "rootful thing gets no proxy" = !(oldCtr.environment ? HTTPS_PROXY);
    "nft: a proxy port serves only its actor's user" = lib.hasInfix "tcp dport 18120 meta skuid != \"box\" drop" rules;
    "nft: a proxy user reaches its granted ports" = lib.hasInfix "meta skuid \"bnox-out-box\" tcp dport { 443 } accept" rules;
    "nft: actors' users send nothing off the host" =
      lib.all (u: lib.hasInfix "meta skuid \"${u}\" drop" rules) [ "box" "egress_probe" "agentbox-kiem" "agentbox" ];
    "nft: a rootful thing's user is not confined (its traffic is root's)" = !(lib.hasInfix "meta skuid \"oldbox\" drop" rules);
    "nft: the host's list, then the lockdown" =
      # D052: the builders on every port
      lib.hasInfix "meta skgid \"nixbld\" accept" rules && lib.hasInfix "\ndrop\n" rules;
    "nft: root is never confined" = lib.hasInfix "meta skuid 0 accept" rules;
    # separate container parts (D009, bnox-bg D636/D639)
    "container part: one container per instance" =
      good.virtualisation.oci-containers.containers ? "pod-worker-alice" && good.virtualisation.oci-containers.containers ? "pod-worker-bob";
    "container part: not also the thing's own container" = !(good.virtualisation.oci-containers.containers ? "pod-worker");
    "container part: rootless as the instance's own user" = alice.podman.user == "pod-alice" && aliceSvc.serviceConfig.User == "pod-alice";
    "container part: its user lingers, with subordinate ids and a home" =
      good.users.users."pod-alice".linger && good.users.users."pod-alice".autoSubUidGidRange && good.users.users."pod-alice".home == "/var/lib/pod-alice";
    "container part: its home mounted at the same path" = has alice.volumes "/var/lib/pod-alice:/var/lib/pod-alice";
    "container part: told who it is" = alice.environment.BNOX_INSTANCE == "alice" && alice.environment.BNOX_PART == "worker";
    # v0.6.0 (D041): a part gets its own slots, not the thing's
    "container part: not the thing's slots" = !(has aliceSvc.serviceConfig.LoadCredential "token:/var/lib/bnox/secrets/pod/token");
    "container part: its declared memory and task caps" = aliceSvc.serviceConfig.MemoryMax == "1024M" && aliceSvc.serviceConfig.TasksMax == "128";
    "container part: its declared CPU quota (v0.8.3)" = aliceSvc.serviceConfig.CPUQuota == "150%";
    "container part: the host may tighten its CPU quota (v0.8.3)" =
      cpuTight.systemd.services."podman-pod-worker-alice".serviceConfig.CPUQuota == "50%";
    "limits: a non-separate container's unit gets its limits (D068)" =
      box.serviceConfig.MemoryMax == "512M" && box.serviceConfig.MemoryHigh == "384M" && box.serviceConfig.CPUWeight == "50";
    "limits: a container part's swap and OOM score (D068)" =
      aliceSvc.serviceConfig.MemorySwapMax == "0M" && aliceSvc.serviceConfig.OOMScoreAdjust == "500";
    "limits: a host-install part's CPU quota (D068)" =
      good.systemd.services.twina-sandbox.serviceConfig.CPUQuota == "80%";
    "limits: the host tightens; the stricter value wins (D068)" =
      let a = limitTight.systemd.services."podman-pod-worker-alice".serviceConfig; in
      a.OOMScoreAdjust == "1000" && a.CPUWeight == "20" && a.MemoryHigh == "512M" && a.MemorySwapMax == "0M";
    "limits: a looser host value changes nothing (D068)" =
      let a = limitLoose.systemd.services."podman-pod-worker-alice".serviceConfig; in
      a.OOMScoreAdjust == "500" && a.MemorySwapMax == "0M";
    "limits: part-only keys on a non-separate component are refused (D068)" =
      anyErr partOnlyBad "\"box.main\" is not separate, so hardening.loopback means nothing"
      && anyErr partOnlyBad "\"box.main\" is not separate, so hardening.imageUid means nothing";
    "limits: an OOM score below 0 is refused (D068)" = !oomNegative.success;
    "container part: the host may tighten network to none" = has alice.extraOptions "--network=none";
    "container part: its own runtime dir" = aliceSvc.environment.XDG_RUNTIME_DIR == "/run/bnox/rootless/pod-alice";
    "container part: an actor of its own for outbound" = has (actor "alice").granted "api.anthropic.com:443" && alice.environment.HTTPS_PROXY == "http://10.0.2.2:${toString out.ports.alice}";
    "container part: confined to loopback" = lib.hasInfix "meta skuid \"pod-alice\" drop" rules;
    "container part: unasked actors get no proxy" = !(good.systemd.services ? "bnox-out-bob");
    "build: every unit of a component is restarted, instances included" =
      map (u: u.serviceName) (builtins.filter (u: u.thing == "pod" && u.component == "worker") units) == [ "podman-pod-worker-alice" "podman-pod-worker-bob" ];
    "build: a part's component counts as rootless" = lib.all (u: u.rootless) (builtins.filter (u: u.part) units);
    # a container part's sandbox (D010)
    "loopback: a listed part reaches only its ports, NATS and its own proxy" =
      lib.hasInfix "oifname \"lo\" meta skuid \"cell-zed\" tcp dport { 4222, ${zedPort}, 18300 } accept\n" rules
      && lib.hasInfix "oifname \"lo\" meta skuid \"cell-zed\" drop\n" rules;
    "loopback: the list comes before the loopback accept, replies pass" =
      let
        before = builtins.head (lib.splitString "    oifname \"lo\" accept" rules);
      in
      lib.hasInfix "skuid \"cell-zed\" drop" before && lib.hasInfix "oifname \"lo\" ct state established,related accept" before;
    "loopback: an unlisted part keeps every loopback port" = !(lib.hasInfix "oifname \"lo\" meta skuid \"pod-alice\"" rules);
    # v0.8.0 (D063): named ports
    "named ports: numbered per host name, sorted, a pin kept" =
      good.bnox.ports.computed == { twina = { admin = 19000; front = 19001; }; twinb = { admin = 19500; front = 19002; }; };
    "named ports: filled in execStart, env and BNOX_PORT_*" =
      let e = good.systemd.services.twina-front; in
      lib.hasInfix "--port 19001" e.serviceConfig.ExecStart
      && e.environment.FRONT == "127.0.0.1:19001" && e.environment.BNOX_PORT_FRONT == "19001" && e.environment.BNOX_PORT_ADMIN == "19000"
      && good.systemd.services.twinb-front.environment.BNOX_PORT_FRONT == "19002"
      && good.systemd.services.twina-sandbox.environment.BNOX_PORT_FRONT == "19001";
    "named ports: an ingressPort by name" =
      good.bnox.things.twina.components.front.ingressPort == 19000 && good.bnox.things.twinb.components.front.ingressPort == 19500;
    "named ports: each sandbox reaches only its own front" =
      let l = a: (lib.findFirst (x: x.actor == a) { ports = [ ]; } out.loopbackLimited).ports; in
      builtins.elem 19001 (l "twina-sandbox") && !(builtins.elem 19002 (l "twina-sandbox"))
      && builtins.elem 19002 (l "twinb-sandbox") && !(builtins.elem 19001 (l "twinb-sandbox"));
    "named ports: an unnamed port, a pin for no name and a duplicate are refused" =
      anyErr portsBad "twina uses {port:nope}, which its manifest does not name"
      && anyErr portsBad "portPins.nope: twina names no port \"nope\""
      && anyErr portsBad "named port 19500 is given to twina.admin, twinb.admin";
    "named ports: an outbound proxy's port is refused" = anyErr portsProxy "is an outbound proxy's port";
    "loopback: computed for validate" = (lib.findFirst (l: l.actor == "zed") null out.loopbackLimited).ports != [ ];
    "loopback: NATS left out is warned" = badWarns "zed has a NATS identity but its loopback list does not name \"nats\"";
    "loopback: refused with network none" = anyMsg bad "alice lists loopback ports but has network \"none\"";
    "imageUid: the image's user is the part's user (keep-id)" = has zed.extraOptions "--userns=keep-id:uid=1000,gid=1000";
    "imageUid: none, no keep-id" = !(lib.any (o: lib.hasPrefix "--userns" o) alice.extraOptions);
    "rootless: skipped, not failed, before its first build" =
      box.unitConfig.ConditionPathExists == "/var/lib/bnox/images/box/main.current";
    "rootless: image storage outside the home (G168)" =
      aliceSvc.environment ? CONTAINERS_STORAGE_CONF && has good.systemd.tmpfiles.rules "d /var/lib/bnox/rootless/pod-alice 0700 pod-alice pod-alice -";
    "reads: the path is setgid in the reading group" = has good.systemd.tmpfiles.rules "d /var/lib/cell-zed/sessions 2750 cell-zed cell-zed-read -";
    # inbound routes (D009 point 5)
    "inbound: one Caddy site per granted hostname" = lib.all (h: good.services.caddy.virtualHosts ? ${h}) [ "local.test" "pub.test" "box.test" ];
    "inbound: a route proxies to the component's loopback port" = lib.hasInfix "reverse_proxy 127.0.0.1:18190" (vhost "local.test");
    "inbound: local admits loopback only" = lib.hasInfix "not remote_ip 127.0.0.1/8 ::1\n" (vhost "local.test");
    "inbound: public has no level guard" = !(lib.hasInfix "_level" (vhost "pub.test"));
    "inbound: sources narrow a route" = lib.hasInfix "not remote_ip 192.0.2.0/24" (vhost "pub.test");
    "inbound: a prefix route matches itself and below" = lib.hasInfix "path /probe /probe/*" (vhost "pub.test");
    "inbound: a path no route serves answers 404" = lib.hasInfix "respond 404" (vhost "pub.test") && !(lib.hasInfix "respond 404" (vhost "local.test"));
    "inbound: ACME for a public hostname, Caddy's own otherwise" = (site "pub.test").tls == "acme" && (site "local.test").tls == "internal" && lib.hasPrefix "tls internal" (vhost "local.test");
    "inbound: null routes means every declared route" = lib.hasInfix "reverse_proxy 127.0.0.1:18200" (vhost "box.test");
    "inbound: a public route opens 80 and 443" = has good.networking.firewall.allowedTCPPorts 443;
    "bad host: more exposure than the component accepts is refused" = anyMsg bad "box.main accepts at most local, the host grants tailnet";
    "bad host: an undeclared route is refused" = anyMsg bad "egress_probe.main does not declare the route /nope";
    "bad host: a component with no routes is refused" = anyMsg bad "pod.main declares no routes";
    "bad host: a (host, route) granted twice is refused" = anyMsg bad "local.test/ is granted twice";
    "bad host: a grant for no actor is refused" = anyMsg bad "bnox.outbound.grants.nobody: no thing or separate part is that actor";
  };

  failed = builtins.attrNames (lib.filterAttrs (_: ok: !ok) expectations);
  pkgs = nixpkgs.legacyPackages.${system};
in
{
  inherit expectations failed;
  goodHost = host { };
  check = pkgs.runCommand "bnox-traffic-eval" { } (
    if failed == [ ] then
      "echo ${toString (builtins.length (builtins.attrNames expectations))} expectations hold > $out"
    else
      "echo 'bnox traffic eval: failed:' ${lib.escapeShellArgs failed} >&2; exit 1"
  );
}
