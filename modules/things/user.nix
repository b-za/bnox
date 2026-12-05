{ lib, config, ... }:
let
  enabledThings = lib.filterAttrs (_: thing: thing.enable) config.bnox.things;

  # v0.5.0 (D009 point 2): a thing with rootless containers needs its own
  # user manager (lingering, for /run/user/<uid> and its cgroup) and
  # subordinate ids for its user namespace
  rootlessContainers =
    thing:
    thing.rootless
    && lib.any (
      c: c.enable && c.runtime == "container" && c.shape != "static-site"
    ) (lib.attrValues thing.components);
in
{
  config.users.users = lib.mapAttrs' (
    name: thing:
    lib.nameValuePair name (
      {
        isSystemUser = true;
        home = "/var/lib/${name}";
        createHome = true;
        group = name;
      }
      // lib.optionalAttrs (rootlessContainers thing) {
        linger = true;
        autoSubUidGidRange = true;
      }
    )
  ) enabledThings;

  config.users.groups = lib.mapAttrs' (
    name: _:
    lib.nameValuePair name { }
  ) enabledThings;
}
