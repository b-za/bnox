# The image steps both build services share (pinned.nix, pipeline.nix).
#
# v0.5.0 (D009 point 2): a component whose units run rootless (the thing's
# own containers when the thing is rootless; separate container parts
# always) is not loaded here: the build keeps a gc-rooted link,
# /var/lib/bnox/images/<thing>/<comp>.current, and each unit loads it into
# its own user's storage (modules/things/runtimes/container.nix). A rootful
# component is loaded into root's storage and tagged :current, as before.
{ lib, pkgs, config }:
let
  units = config.bnox.containers.computed;
  unitsOf = name: comp: builtins.filter (c: c.thing == name && c.component == comp) units;
in
rec {
  compRootless = name: comp: lib.any (c: c.rootless) (unitsOf name comp);
  anyRootless = name: comps: lib.any (compRootless name) comps;
  linkDir = name: "/var/lib/bnox/images/${name}";

  # the build's cache (XDG_CACHE_HOME, nix's): root's own, never in the
  # thing's home (v0.6.4: on bghubtest a host-install agent's ~/.cache was
  # made root's and the agent could not write it); the build unit's
  # CacheDirectory=
  cacheSub = name: "bnox/build/${name}";
  cacheDir = name: "/var/cache/${cacheSub name}";

  # ref: comp → the flake reference to build; rev: the shell variable naming the build
  buildLoop =
    { name, comps, ref, rev }:
    lib.concatMapStringsSep "\n" (
      comp:
      if compRootless name comp then
        ''
          mkdir -p ${linkDir name} && chmod 0755 ${linkDir name} || fail "mkdir ${linkDir name} failed"
          ${pkgs.nix}/bin/nix build --out-link "${linkDir name}/${comp}-${rev}" "${ref comp}" \
            || fail "nix build ${comp} failed"
          ln -sfn "${comp}-${rev}" "${linkDir name}/${comp}.current" || fail "link ${comp} failed"
        ''
      else
        ''
          imgpath=$(${pkgs.nix}/bin/nix build --no-link --print-out-paths "${ref comp}") \
            || fail "nix build ${comp} failed"
          if [ -x "$imgpath" ]; then
            loaded=$("$imgpath" | ${pkgs.podman}/bin/podman load 2>/dev/null | awk '/Loaded image/ {print $3}') || fail "podman load ${comp} failed"
          else
            loaded=$(${pkgs.podman}/bin/podman load < "$imgpath" 2>/dev/null | awk '/Loaded image/ {print $3}') || fail "podman load ${comp} failed"
          fi
          ${pkgs.podman}/bin/podman tag "$loaded" "${name}-${comp}:current" || fail "podman tag ${comp} failed"
        ''
    ) comps;

  # every unit of each component, a part's instances included; a unit that
  # failed while it had no image yet (a new rootless one) may have hit its
  # start limit: cleared first
  restartLoop =
    name: comps:
    lib.concatMapStringsSep "\n" (u: ''
      systemctl reset-failed "${u}" 2>/dev/null || true
      systemctl restart "${u}" || fail "restart ${u} failed"
    '') (lib.concatMap (comp: map (c: c.serviceName) (unitsOf name comp)) comps);

  # the rootful components' images, saved as before (the tar set)
  rootfulRefs = name: comps: map (comp: "${name}-${comp}:current") (builtins.filter (comp: !compRootless name comp) comps);
}
