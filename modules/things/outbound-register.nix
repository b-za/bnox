# bnox's register of outbound proxy ports (D160), by actor name: a thing's
# host name, or a separate part's actor (<thing>-<component>, or the
# instance's name for a part per instance).
#
# To claim a port for a new thing: pick a number not listed here (from
# 18100 up), add it by pull request to bnox, and ask for the same number in
# the thing's own file (`outboundPort` in .bnox/thing.nix, or in a separate
# part's component file). A host's settings may override it for that host
# (`bnox.outbound.ports.<actor>`), for example for a further install of a
# thing. The register only coordinates: the host's build refuses a clash.
#
# Started from bghub's ports at v0.12.0 (2026-12-31), so nothing there moves.
{
  bnox_auth-google = 18100;
  bnox_auth-xero = 18101;
  bnox_backup = 18102;
  bnox_gd = 18103;
  bnox_gm = 18104;
  bnox_gs = 18105;
  bnox_restore = 18106;
  bnox_wa = 18107;
  bnox_xero = 18108;
  brix = 18109;
  che = 18110;
  egress_probe = 18111; # bnox's own fixture (bnox.fixtures.egress-probe)
  speirsnix = 18112;
}
