# v0.6.0 — bnox's own fixtures, built from bnox's pinned tag (bnox D026, D023).
#
#   bnox.fixtures.echo.enable = true;
#
# runs the thing bnox_echo (fixtures/echo) from bnox's own store path: it
# answers <root>.request.<actor>.<org>.bnox_echo.ping.> with the body. bnox
# registers the host actor bnox-validate, granted its call offer, for
# bnox-validate's round trip. Like any thing, bnox_echo needs an entry in
# the identity packet (bnox D025).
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
in
{
  options.bnox.fixtures.echo.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "bnox's echo fixture, the canary bnox-validate calls (bnox D026).";
  };

  config = lib.mkIf cfg.echo.enable {
    bnox.things.bnox_echo = {
      enable = true;
      fixture = true;
      source = "${../fixtures/echo}";
      components.main.execStart = "${echo}";
    };
    bnox.nats.actors.bnox-validate = { };
    bnox.nats.grants.bnox-validate = [ { owner = "bnox_echo"; offer = "call"; } ];
  };
}
