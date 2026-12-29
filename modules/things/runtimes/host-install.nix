{ lib, config, bnoxDeclared, ... }:
let
  hardening = import ../hardening.nix { inherit lib; };

  enabledThingsList = lib.mapAttrsToList (
    thingName: thing: thing // { name = thingName; }
  ) (lib.filterAttrs (_: thing: thing.enable) config.bnox.things);

  hostInstallComponents = lib.concatMap (
    thing:
    lib.mapAttrsToList (
      compName: comp: {
        thing = thing.name;
        component = compName;
        serviceName = "${thing.name}-${compName}";
        user = thing.name;
        inherit (comp) execStart;
        nats = thing.hardening.network.nats;
        allSlots = thing.secrets ++ comp.secrets ++ lib.optional thing.hardening.network.nats "nats_seed"
          # v0.8.0 (D062): the backup actor's key, for its reader's components
          ++ lib.optional (config.bnox.nats.backup.reader == thing.name) "nats_seed_bnox-backup"
          # v0.12.0 (D140): the restore actor's key, for its reader's components
          ++ lib.optional (config.bnox.nats.restore.reader == thing.name) "nats_seed_bnox-restore";
        decl = bnoxDeclared.unit {
          thing = thing.name;
          inherit compName comp;
          part = false;
          instance = null;
          user = thing.name;
          home = "/var/lib/${thing.name}";
          actor = null;
          container = false;
        };
      }
    ) (lib.filterAttrs (_: comp: comp.enable && comp.runtime == "host-install" && !comp.separate) thing.components)
  ) enabledThingsList;

  services = builtins.listToAttrs (
    map (
      comp:
      lib.nameValuePair comp.serviceName {
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        # v0.6.0 (D038): what every unit is told, and its declared env
        environment = comp.decl.env // { HOME = "/var/lib/${comp.thing}"; };
        restartTriggers = comp.decl.restartTriggers;
        serviceConfig = {
          ExecStart = comp.decl.execStart;
          User = comp.user;
          Group = comp.user;
          WorkingDirectory = "/var/lib/${comp.thing}";
          Restart = "on-failure";
          RestartSec = 5;
          # D-017 §3 (G28): slots load as env files, as in the container
          # runtime. PID 1 reads them, so root-only 0600 slot files work.
          # nats_seed is required; other slots may land after first boot
          # ("-": start without, the slot's path unit restarts on arrival).
          EnvironmentFile = map (
            slot: (if slot == "nats_seed" then "" else "-") + "/var/lib/bnox/secrets/${comp.thing}/${slot}"
          ) comp.allSlots;
        } // (hardening.bundle {
          # D-017 §3: the secrets dir is no longer writable — a thing must not
          # be able to overwrite its own credentials
          writablePaths = [
            "/var/lib/${comp.thing}"
          ] ++ comp.decl.writable;
          ipAddressAllow = [ "any" ];
        }) // lib.optionalAttrs (comp.decl.readOnly != [ ]) { ReadOnlyPaths = comp.decl.readOnly; };
      }
    ) hostInstallComponents
  );

  slotServicePairs = lib.concatMap (
    comp:
    map (
      slot: {
        slot = "${comp.thing}/${slot}";
        inherit (comp) thing serviceName;
      }
    ) comp.allSlots
  ) hostInstallComponents;

  slotGroups = lib.groupBy (p: p.slot) slotServicePairs;

  fileSlots = lib.mapAttrs (
    _key: pairs: {
      owner = (builtins.head pairs).thing;
      group = (builtins.head pairs).thing;
      restartUnits = lib.unique (map (p: p.serviceName) pairs);
    }
  ) slotGroups;
in
{
  config.systemd.services = services;
  config.systemd.tmpfiles.settings.bnox-state = lib.mkMerge (map (c: c.decl.stateDirs) hostInstallComponents);
  config.users.users = lib.mkMerge (map (c: { ${c.user}.extraGroups = c.decl.groups; }) (builtins.filter (c: c.decl.groups != [ ]) hostInstallComponents));

  config.bnox.secrets.fileSlots = fileSlots;

  config.assertions = map (
    comp: {
      assertion = comp.execStart != null;
      message = "bnox: host-install component \"${comp.thing}.${comp.component}\" requires execStart";
    }
  ) hostInstallComponents;
}
