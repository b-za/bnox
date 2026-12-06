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
          bnox.things.shop = { enable = true; fixture = true; source = "${fx}/shop"; components.main = { }; };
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
          bnox.things.che = { enable = true; fixture = true; source = "${fx}/agent"; components.main = { }; };
          bnox.nats.grants = {
            bh = [ { owner = "shop"; offer = "buyer"; orgs = "own"; } ];
            antonie = [ { owner = "shop"; offer = "buyer"; orgs = [ "*" ]; } ];
            che = [
              { owner = "host"; offer = "echo"; }
              { owner = "shop"; offer = "buyer"; orgs = [ "bg" "speirs" ]; }
            ];
            kiem = [ { owner = "shop"; offer = "buyer"; orgs = [ "bg" ]; } ];
          };
        }
        extra
      ];
    };

  good = (host { }).config;
  bad = (host {
    bnox.things.rogue = { enable = true; fixture = true; source = "${fx}/rogue"; components.main = { }; };
    bnox.nats.actors.shop = { }; # a host service with a thing's name
  }).config;

  # v0.6.0: the removed options and an unpinned thing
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
  allErrors = c: map (a: a.message) (builtins.filter (a: !a.assertion) c.assertions);
  anyErr = c: frag: lib.any (m: lib.hasInfix frag m) (allErrors c);

  bnoxErrors = c: map (a: a.message) (builtins.filter (a: !a.assertion && lib.hasPrefix "bnox" a.message) c.assertions);
  ids = good.bnox.nats.computed.identities;
  streamNames = map (s: s.name) good.bnox.nats.computed.streams;
  has = l: x: builtins.elem x l;
  anyMsg = c: frag: lib.any (m: lib.hasInfix frag m) (bnoxErrors c);
  svc = good.systemd.services."agentbox-sandbox-kiem".serviceConfig;

  expectations = {
    "good host: no bnox errors" = bnoxErrors good == [ ];
    "grant fills actor and org (che, two orgs)" =
      has ids.che.publish "test.command.che.bg.shop.main.buy" && has ids.che.publish "test.command.che.speirs.shop.main.buy";
    "grant on the host space (che → echo, no org)" = has ids.che.publish "test.command.che.-.host.echo.>";
    "every grammar actor has its own inbox" = has ids.shop.subscribe "test.inbox.shop.>" && has ids.kiem.subscribe "test.inbox.kiem.>";
    "an owner consumes its own streams" = has ids.shop.publish "$JS.API.CONSUMER.MSG.NEXT.shop-command-main.>";
    "a host actor consumes its declared host stream" = has ids.echo.publish "$JS.ACK.host-command-echo.>";
    "{thing}: one repo under two names, each its own owner and stream" =
      has streamNames "p_kiem-event-main" && has streamNames "p_zed-event-main";
    "{thing}: a thing's own cells name itself" =
      has ids.p_kiem.publish "test.event.p_kiem.*.p_kiem.main.>" && !(has ids.p_kiem.publish "test.event.p_zed.*.p_zed.main.>");
    "{thing}: a part's own cells name its thing" =
      has ids."p_zed-sandbox".publish "test.event.p_zed-sandbox.*.p_zed.main.>";
    "streams: one per (kind, owner, split)" =
      lib.all (has streamNames) [ "shop-command-main" "shop-event-main" "shop-event-journal" "host-command-echo" "host-event-deploy" "agentbox-event-tamper" ];
    "a stream's subjects are its (kind, owner, split)" =
      (lib.findFirst (s: s.name == "shop-event-journal") null good.bnox.nats.computed.streams).subjects
      == [ "test.event.*.*.shop.journal" "test.event.*.*.shop.journal.>" ];
    "ops: platform cells only, never >" = ids.ops.publish == [ "$JS.API.>" ] && !(has ids.ops.subscribe ">");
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
      ids ? bh && ids ? antonie && ids ? bh_admin && ids ? bh_mcp && good.bnox.nats.computed.identities.bh_admin.readers == "bh";
    "packet: a held mode's seed is not the person's to read" = ids.bh_mcp.readers == null;
    "packet: a person who is a host user reads their own seed" = ids.bh.readers == "bh" && ids.antonie.readers == null;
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
  check = pkgs.runCommand "bnox-broker-eval" { } (
    if failed == [ ] then
      "echo ${toString (builtins.length (builtins.attrNames expectations))} expectations hold > $out"
    else
      "echo 'bnox broker eval: failed:' ${lib.escapeShellArgs failed} >&2; exit 1"
  );
}
