{ lib, config, ... }:
{
  virtualisation.podman.enable = lib.mkDefault true;

  # v0.6.0 (D036, bnox-bg G164): podman's folders exist from a fresh host's
  # first boot, before podman has ever run; units naming them in
  # ReadWritePaths otherwise fail with 226/NAMESPACE
  systemd.tmpfiles.rules = lib.mkIf config.virtualisation.podman.enable [
    "d /run/containers 0700 root root -"
    "d /run/libpod 0711 root root -"
    "d /var/cache/containers 0700 root root -"
    # the pinned build units name it too
    "d /var/lib/containers 0700 root root -"
  ];
}
