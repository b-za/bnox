# v0.6.0 — bnox's own fixtures, built from bnox's pinned tag, never from a
# copy in /srv (bnox D026, D023).
#
#   bnox.fixtures.echo.enable = true;            bnox_echo: answers requests (the canary)
#   bnox.fixtures.egress-probe.enable = true;    egress_probe: outbound and inbound proof
#   bnox.fixtures.sandbox-probe = { enable = true; instances = [ "a" ]; };
#                                                 sandbox_probe: a container part on a loopback
#                                                 list as a non-root image user (D010)
#
# Each runs from bnox's own store path (fixture = true). A container
# fixture's image is built here and linked where its unit loads images
# from, so it needs no build unit. Like any thing, a NATS fixture needs an
# entry in the identity packet (bnox D025).
{ lib, config, pkgs, ... }:
let
  cfg = config.bnox.fixtures;
  echo = pkgs.writeShellScript "bnox-echo" ''
    set -euo pipefail
    seed=$(mktemp)
    printf '%s\n' "$NATS_SEED" > "$seed"
    exec ${pkgs.natscli}/bin/nats --nkey "$seed" --inbox-prefix "$BNOX_NATS_INBOX" \
      reply "$BNOX_NATS_ROOT.request.*.*.bnox_echo.ping.>" --echo --queue bnox_echo
  '';
  sbxImage = import ../fixtures/sandbox-probe/image.nix { inherit pkgs; };
in
{
  options.bnox.fixtures = {
    echo.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "bnox's echo fixture, the canary bnox-validate calls (bnox D026).";
    };
    egress-probe.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "bnox's egress probe: a loopback responder for inbound routes, a user for outbound grants.";
    };
    sandbox-probe = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "bnox's sandbox probe: a container part on a loopback list as a non-root image user (bnox D010).";
      };
      instances = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "probe" ];
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.echo.enable {
      bnox.things.bnox_echo = {
        enable = true;
        fixture = true;
        source = "${../fixtures/echo}";
        components.main.execStart = "${echo}";
      };
      bnox.nats.actors.bnox-validate = { };
      bnox.nats.grants.bnox-validate = [ { owner = "bnox_echo"; offer = "call"; } ];
    })
    (lib.mkIf cfg.egress-probe.enable {
      bnox.things.egress_probe = {
        enable = true;
        fixture = true;
        source = "${../fixtures/egress-probe}";
        components.main = { };
      };
    })
    (lib.mkIf cfg.sandbox-probe.enable {
      bnox.things.sandbox_probe = {
        enable = true;
        fixture = true;
        source = "${../fixtures/sandbox-probe}";
        components.front = { };
        components.sbx.instances = cfg.sandbox-probe.instances;
      };
      # the image, built from bnox's source, where the unit loads it from
      systemd.tmpfiles.rules = [
        "d /var/lib/bnox/images/sandbox_probe 0755 root root -"
        "L+ /var/lib/bnox/images/sandbox_probe/sbx.current - - - - ${sbxImage}"
      ];
    })
  ];
}
