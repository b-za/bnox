{ lib, config, pkgs, ... }:
let
  enabledThingsList = lib.mapAttrsToList (
    thingName: thing: thing // { name = thingName; }
  ) (lib.filterAttrs (_: thing: thing.enable) config.bnox.things);

  imagesDirs = lib.concatStringsSep " " (
    # v0.5.0: rootless components' image links; v0.6.4: the rootful tar
    # sets too (no longer /var/lib/<thing>/images, in the thing's home)
    map (thing: "/var/lib/bnox/images/${thing.name}") enabledThingsList
  );

  hasThings = enabledThingsList != [ ];
in
{
  config = lib.mkMerge [
    (lib.mkIf hasThings {
      systemd.services.bnox-deploy-prune = {
        path = [
          pkgs.findutils
          pkgs.coreutils
        ];
        serviceConfig = {
          Type = "oneshot";
          User = "root";
          Group = "root";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = map (d: "-" + d) (lib.splitString " " imagesDirs);
        };
        script = ''
          for imgdir in ${imagesDirs}; do
            [ -d "$imgdir" ] || continue
            ${pkgs.findutils}/bin/find "$imgdir" -maxdepth 1 -type f -name '*.tar' -printf '%T@ %p\n' \
              | sort -rn \
              | tail -n +4 \
              | cut -d' ' -f2- \
              | while IFS= read -r p; do
                  rm -f -- "$p" || true
                done
            # v0.5.0 rootless: the gc-rooted image links, <comp>-<rev>; keep
            # each component's three newest and the one <comp>.current names
            ${pkgs.findutils}/bin/find "$imgdir" -maxdepth 1 -type l ! -name '*.current' -printf '%T@ %f\n' \
              | sort -rn \
              | ${pkgs.gawk}/bin/awk '{ n = $2; sub(/-[0-9a-f]+$/, "", n); if (++seen[n] > 3) print $2 }' \
              | while IFS= read -r f; do
                  for cur in "$imgdir"/*.current; do
                    [ "$(readlink "$cur" 2>/dev/null)" = "$f" ] && continue 2
                  done
                  rm -f -- "$imgdir/$f" || true
                done
          done
        '';
      };

      systemd.timers.bnox-deploy-prune = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "04:00";
          Persistent = true;
        };
      };
    })
  ];
}
