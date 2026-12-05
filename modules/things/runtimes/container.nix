{ lib, config, pkgs, ... }:
let
  hardening = import ../hardening.nix { inherit lib; };

  enabledThingsList = lib.mapAttrsToList (
    thingName: thing: thing // { name = thingName; }
  ) (lib.filterAttrs (_: thing: thing.enable) config.bnox.things);

  containerBackend = config.virtualisation.oci-containers.backend;

  containerComponents = lib.concatMap (
    thing:
    lib.mapAttrsToList (
      compName: comp: {
        thing = thing.name;
        component = compName;
        containerName = "${thing.name}-${compName}";
        serviceName = "${containerBackend}-${thing.name}-${compName}";
        user = thing.name;
        inherit (comp) ingressPort;
        allSlots = thing.secrets ++ comp.secrets ++ lib.optional thing.hardening.network.nats "nats_seed";
        outboundHTTPS = thing.hardening.network.outboundHTTPS;
        nats = thing.hardening.network.nats;
        rootless = thing.rootless && containerBackend == "podman";
      }
    ) (lib.filterAttrs (_: comp: comp.enable && comp.runtime == "container" && comp.shape != "static-site") thing.components)
  ) enabledThingsList;

  slotPath = comp: slot: "/var/lib/bnox/secrets/${comp.thing}/${slot}";

  # v0.5.0 (D009 point 2), rootless: podman runs as the thing's user and
  # reads the env files itself, so the root-only slot files (D-017 §3) reach
  # it as systemd credentials: PID 1 reads them, the unit's user reads its
  # own copy under /run/credentials/<unit>.
  credPath = comp: slot: "/run/credentials/${comp.serviceName}.service/${slot}";

  # rootless: the image lives in the thing's own storage. The build service
  # (root) leaves a gc-rooted link to the built image, images/<comp>.current;
  # the container unit, as the thing's user, loads it when that build is not
  # loaded yet, tags it :current and drops its older loads.
  loadImage =
    comp:
    pkgs.writeShellScript "bnox-load-${comp.containerName}" ''
      set -euo pipefail
      PATH=${lib.makeBinPath [ config.virtualisation.podman.package pkgs.coreutils pkgs.gawk ]}:$PATH
      link=/var/lib/${comp.thing}/images/${comp.component}.current
      ref=localhost/${comp.containerName}
      img=$(readlink -f "$link" 2>/dev/null || true)
      if [ -z "$img" ] || [ ! -e "$img" ]; then
        echo "bnox: ${comp.containerName}: no image built yet ($link): deploy the thing" >&2
        exit 1
      fi
      id=$(basename "$img" | cut -c1-32)
      if ! podman image exists "$ref:$id"; then
        if [ -x "$img" ]; then
          loaded=$("$img" | podman load | awk '/Loaded image/ {print $3}')
        else
          loaded=$(podman load < "$img" | awk '/Loaded image/ {print $3}')
        fi
        [ -n "$loaded" ] || { echo "bnox: ${comp.containerName}: podman load of $img failed" >&2; exit 1; }
        podman tag "$loaded" "$ref:$id"
        [ "$loaded" = "$ref:$id" ] || podman untag "$loaded" "$loaded" 2>/dev/null || true
      fi
      podman tag "$ref:$id" "$ref:current"
      for t in $(podman images --noheading --format '{{.Tag}}' "$ref"); do
        case "$t" in current|"$id") ;; *) podman rmi "$ref:$t" >/dev/null 2>&1 || true ;; esac
      done
    '';

  # rootless: podman's runtime dir is per thing and outlives the unit (the
  # user namespace's pause process is found there again on the next start;
  # /run/user/<uid>'s uid is not known at evaluation). cgroupfs keeps conmon, slirp4netns and the container in the
  # unit's delegated cgroup, under its IP rules, as rootful podman is.
  runtimeDir = thing: "/run/bnox/rootless/${thing}";
  rootlessConf = pkgs.writeText "bnox-rootless-containers.conf" ''
    [engine]
    cgroup_manager = "cgroupfs"
    events_logger = "file"
  '';

  containers = builtins.listToAttrs (
    map (
      comp:
      lib.nameValuePair comp.containerName (
        {
          image = "${comp.containerName}:current";
          environmentFiles = map (slot: (if comp.rootless then credPath else slotPath) comp slot) comp.allSlots;
          environment = lib.optionalAttrs comp.nats { NATS_URL = "nats://10.0.2.2:4222"; };
          extraOptions = lib.optional comp.nats "--network=slirp4netns:allow_host_loopback=true";
          ports = lib.optional (comp.ingressPort != null) "127.0.0.1:${toString comp.ingressPort}:${toString comp.ingressPort}";
        }
        // lib.optionalAttrs comp.rootless {
          podman.user = comp.user;
        }
      )
    ) containerComponents
  );

  serviceHardening = builtins.listToAttrs (
    map (
      comp:
      let
        ipAddressAllow =
          lib.optional comp.outboundHTTPS "any"
          ++ lib.optionals comp.nats [
            "10.0.2.2"
            "127.0.0.1"
          ];
      in
      lib.nameValuePair comp.serviceName (
        if comp.rootless then
          {
            environment = {
              XDG_RUNTIME_DIR = runtimeDir comp.thing;
              CONTAINERS_CONF_OVERRIDE = "${rootlessConf}";
            };
            preStart = "${loadImage comp}";
            serviceConfig = hardening.rootlessRunnerBundle {
              inherit ipAddressAllow;
            } // {
              LoadCredential = map (slot: "${slot}:${slotPath comp slot}") comp.allSlots;
            };
          }
        else
          {
            serviceConfig = hardening.runnerBundle { inherit ipAddressAllow; };
          }
      )
    ) containerComponents
  );

  slotServicePairs = lib.concatMap (
    comp:
    map (
      slot: {
        slot = "${comp.thing}/${slot}";
        inherit (comp) thing serviceName;
      }
    ) comp.allSlots
  ) containerComponents;

  slotGroups = lib.groupBy (p: p.slot) slotServicePairs;

  fileSlots = lib.mapAttrs (
    _key: pairs: {
      owner = (builtins.head pairs).thing;
      group = (builtins.head pairs).thing;
      restartUnits = lib.unique (map (p: p.serviceName) pairs);
    }
  ) slotGroups;

  natsContainerThings = lib.any (
    comp: comp.nats
  ) containerComponents;
in
{
  config.virtualisation.oci-containers.containers = containers;

  config.systemd.services = serviceHardening;

  config.bnox.secrets.fileSlots = fileSlots;

  # rootless: the runtime dir, and the thing's cache owned by the thing
  # (podman keeps its blob cache there; a root build must not own it)
  config.systemd.tmpfiles.rules = lib.unique (
    lib.concatMap (comp: [
      "d /run/bnox/rootless 0755 root root -"
      "d ${runtimeDir comp.thing} 0700 ${comp.user} ${comp.user} -"
      "d /var/lib/${comp.thing}/.cache 0700 ${comp.user} ${comp.user} -"
    ]) (builtins.filter (comp: comp.rootless) containerComponents)
  );

  config.virtualisation.podman.extraPackages = lib.mkIf (
    containerBackend == "podman" && natsContainerThings
  ) [ pkgs.slirp4netns ];
}
