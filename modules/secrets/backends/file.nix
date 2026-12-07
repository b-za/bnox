{ config, lib, ... }:
let
  cfg = config.bnox.secrets;
  secretsRoot = "/var/lib/bnox/secrets";
  stopped = config.bnox.computed.stoppedUnits or [ ];
  slotUnitName = key: "bnox-secret-" + builtins.replaceStrings [ "/" ] [ "-" ] key;
in
{
  config = lib.mkIf (cfg.thingsBackend == "file") (
    lib.mkMerge [
      {
        systemd.paths = lib.mapAttrs' (
          key: _slot:
          lib.nameValuePair (slotUnitName key) {
            wantedBy = [ "multi-user.target" ];
            pathConfig.PathChanged = "${secretsRoot}/${key}";
          }
        ) cfg.fileSlots;

        systemd.services = lib.mapAttrs' (
          key: slot:
          lib.nameValuePair (slotUnitName key) {
            serviceConfig.Type = "oneshot";
            serviceConfig.User = "root";
            # v0.6.4: a unit of a thing kept stopped (D033) is only
            # try-restarted: restarted if someone started it, never started
            script = lib.concatMapStringsSep "\n" (
              unit: "systemctl ${if builtins.elem unit stopped then "try-restart" else "restart"} ${unit}"
            ) slot.restartUnits;
          }
        ) cfg.fileSlots;
      }
      (lib.mkIf (cfg.fileSlots != { }) {
        systemd.tmpfiles.rules =
          [ "d ${secretsRoot} 0755 root root -" ]
          ++ lib.unique (
            lib.flatten (
              lib.mapAttrsToList (
                key: slot:
                let
                  parentDir = builtins.dirOf "${secretsRoot}/${key}";
                in
                lib.optional (parentDir != secretsRoot)
                  "d ${parentDir} 0750 ${slot.owner} ${slot.group} -"
              ) cfg.fileSlots
            )
          )
          # D-017 §4: every declared slot exists as an empty root-only file
          # (podman refuses to start on a missing env file). tmpfiles "f"
          # writes only at creation — an existing value is never touched.
          ++ lib.mapAttrsToList (key: _slot: "f ${secretsRoot}/${key} 0600 root root -") cfg.fileSlots;
      })
    ]
  );
}
