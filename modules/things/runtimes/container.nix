{ lib, config, pkgs, bnoxDeclared, ... }:
let
  hardening = import ../hardening.nix { inherit lib; };
  root = config.bnox.nats.root;

  enabledThingsList = lib.mapAttrsToList (
    thingName: thing: thing // { name = thingName; }
  ) (lib.filterAttrs (_: thing: thing.enable) config.bnox.things);

  containerBackend = config.virtualisation.oci-containers.backend;
  isPodman = containerBackend == "podman";

  isContainer = comp: comp.enable && comp.runtime == "container" && comp.shape != "static-site";


  # the thing's own containers: run as the thing's user (rootless) or root
  thingContainers = lib.concatMap (
    thing:
    lib.mapAttrsToList (
      compName: comp: {
        thing = thing.name;
        component = compName;
        containerName = "${thing.name}-${compName}";
        serviceName = "${containerBackend}-${thing.name}-${compName}";
        user = thing.name;
        actor = thing.name;
        home = "/var/lib/${thing.name}";
        part = false;
        inherit (comp) ingressPort;
        allSlots = thing.secrets ++ comp.secrets ++ lib.optional thing.hardening.network.nats "nats_seed"
          # v0.8.0 (D062): the backup actor's key, for its reader's components
          ++ lib.optional (config.bnox.nats.backup.reader == thing.name) "nats_seed_bnox-backup"
          # v0.12.0 (D140): the restore actor's key, for its reader's components
          ++ lib.optional (config.bnox.nats.restore.reader == thing.name) "nats_seed_bnox-restore";
        outboundHTTPS = thing.hardening.network.outboundHTTPS;
        nats = thing.hardening.network.nats;
        rootless = thing.rootless && isPodman;
        network = "localhost";
        # v0.9.0 (D068): a non-separate container's limits are set with the
        # thing's other units (modules/things/agents.nix)
        limits = { };
        imageUid = null;
        decl = bnoxDeclared.unit {
          thing = thing.name;
          inherit compName comp;
          part = false;
          instance = null;
          user = thing.name;
          home = "/var/lib/${thing.name}";
          actor = null;
          container = true;
        };
      }
    ) (lib.filterAttrs (_: comp: isContainer comp && !comp.separate) thing.components)
  ) enabledThingsList;

  # v0.5.0 (D009, bnox-bg D636/D639): separate container parts — each
  # instance its own user (as host-install parts, modules/things/parts.nix),
  # always rootless, its own actor and seed slot, its home mounted at the
  # same path, the part's declared hardening (network, memory, tasks)
  partContainers = lib.concatMap (
    thing:
    lib.concatLists (
      lib.mapAttrsToList (
        compName: comp:
        map (
          i:
          let
            user = if i == null then "${thing.name}-${compName}" else "${thing.name}-${i}";
            actor = if i == null then "${thing.name}-${compName}" else i;
            containerName = if i == null then "${thing.name}-${compName}" else "${thing.name}-${compName}-${i}";
            h = comp.partHardening;
            t = comp.tighten;
            nats = thing.hardening.network.nats;
          in
          {
            thing = thing.name;
            component = compName;
            inherit containerName user actor;
            serviceName = "${containerBackend}-${containerName}";
            home = "/var/lib/${user}";
            part = true;
            inherit (comp) ingressPort;
            # v0.6.0 (D041): a part gets its own slots, not the thing's
            allSlots = comp.secrets ++ lib.optional nats "nats_seed_${actor}";
            outboundHTTPS = false;
            inherit nats;
            rootless = true;
            network = if t.network == "none" then "none" else h.network;
            # v0.8.3 (b-za/bnox#1): CPU quota; v0.9.0 (D068): every resource limit
            limits = hardening.limits h t;
            # v0.5.1 (D010 point 2): the image's user becomes the part's user
            inherit (h) imageUid;
            decl = bnoxDeclared.unit {
              thing = thing.name;
              inherit compName comp user;
              part = true;
              instance = i;
              home = "/var/lib/${user}";
              actor = if nats then actor else null;
              container = true;
            };
          }
        ) (if comp.perInstance then comp.instances else [ null ])
      ) (lib.filterAttrs (_: comp: isContainer comp && comp.separate) thing.components)
    )
  ) enabledThingsList;

  containerComponents = thingContainers ++ partContainers;

  slotPath = comp: slot: "/var/lib/bnox/secrets/${comp.thing}/${slot}";

  # v0.5.0 (D009 point 2), rootless: podman runs as the thing's user and
  # reads the env files itself, so the root-only slot files (D-017 §3) reach
  # it as systemd credentials: PID 1 reads them, the unit's user reads its
  # own copy under /run/credentials/<unit>.
  credPath = comp: slot: "/run/credentials/${comp.serviceName}.service/${slot}";

  # rootless: the image lives in the user's own storage. The build service
  # (root) leaves a gc-rooted link to the built image,
  # /var/lib/bnox/images/<thing>/<comp>.current (readable by the thing's
  # parts too); the container unit, as its user, loads it when that build is
  # not loaded yet, tags it :current and drops its older loads.
  linkDir = thing: "/var/lib/bnox/images/${thing}";

  loadImage =
    comp:
    pkgs.writeShellScript "bnox-load-${comp.containerName}" ''
      set -euo pipefail
      PATH=${lib.makeBinPath [ config.virtualisation.podman.package pkgs.coreutils pkgs.gawk ]}:$PATH
      link=${linkDir comp.thing}/${comp.component}.current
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

  # rootless: podman's runtime dir is per user and outlives the unit (the
  # user namespace's pause process is found there again on the next start;
  # /run/user/<uid>'s uid is not known at evaluation). cgroupfs keeps conmon,
  # slirp4netns and the container in the unit's delegated cgroup, under its
  # IP rules, as rootful podman is.
  runtimeDir = user: "/run/bnox/rootless/${user}";
  rootlessConf = pkgs.writeText "bnox-rootless-containers.conf" ''
    [engine]
    cgroup_manager = "cgroupfs"
    events_logger = "file"
  '';

  # v0.5.1 (D010): the user's image storage lives outside its home. With
  # keep-id the container's root is not the home's owner, and a home a part
  # reads is 0710 in a group the user namespace does not map, so the runtime
  # could not reach a root filesystem under it (bnox-bg G168).
  storageDir = user: "/var/lib/bnox/rootless/${user}";
  storageConf =
    user:
    pkgs.writeText "bnox-rootless-storage-${user}.conf" ''
      [storage]
      driver = "overlay"
      graphroot = "${storageDir user}/storage"
      runroot = "${runtimeDir user}/containers"
    '';

  # a NATS container reaches the host through slirp's loopback; a part with
  # network "none" has no network at all
  networkOptions =
    comp:
    if comp.network == "none" then
      [ "--network=none" ]
    else
      lib.optional (comp.nats || comp.part) "--network=slirp4netns:allow_host_loopback=true";

  containers = builtins.listToAttrs (
    map (
      comp:
      lib.nameValuePair comp.containerName (
        {
          image = "${comp.containerName}:current";
          environmentFiles = map (slot: (if comp.rootless then credPath else slotPath) comp slot) comp.allSlots;
          # v0.6.0 (D038): what every unit is told, and its declared env
          environment = if comp.network == "none" then removeAttrs comp.decl.env [ "NATS_URL" ] else comp.decl.env;
          extraOptions =
            networkOptions comp
            # v0.5.1 (D010 point 2): the image's uid inside is the part's
            # user outside; the process stays non-root in the container
            ++ lib.optional (comp.imageUid != null)
              "--userns=keep-id:uid=${toString comp.imageUid},gid=${toString comp.imageUid}"
            ++ comp.decl.extraOptions;
          volumes = lib.optional comp.part "${comp.home}:${comp.home}" ++ comp.decl.volumes;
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
          ++ lib.optionals ((comp.nats || comp.part) && comp.network != "none") [
            "10.0.2.2"
            "127.0.0.1"
          ]
          # v0.6.1 (D036 point 5, G114; bnox_auth on bghubtest): podman's
          # port forwarder reaches a slirp4netns container at the container's
          # own address, 10.0.2.100, which the unit's filter dropped, so an
          # inbound request hung
          ++ lib.optional ((comp.nats || comp.part) && comp.network != "none" && comp.ingressPort != null) "10.0.2.100";
      in
      lib.nameValuePair comp.serviceName (
        if comp.rootless then
          {
            environment = {
              XDG_RUNTIME_DIR = runtimeDir comp.user;
              CONTAINERS_CONF_OVERRIDE = "${rootlessConf}";
              CONTAINERS_STORAGE_CONF = "${storageConf comp.user}";
            };
            after = lib.optional comp.part "bnox-nats-keygen.service";
            restartTriggers = comp.decl.restartTriggers;
            # v0.5.1: before its first build the unit is skipped, not failed
            # (a failing start loop also dragged linger-users into its start
            # limit); the build restarts it once the link exists
            unitConfig.ConditionPathExists = "${linkDir comp.thing}/${comp.component}.current";
            preStart = "${loadImage comp}";
            serviceConfig =
              hardening.rootlessRunnerBundle { inherit ipAddressAllow; }
              // {
                # v0.6.0 (D036): podman's stop ends the container with
                # SIGTERM (143) or, after the timeout, SIGKILL (137): a stop,
                # not a failure
                SuccessExitStatus = "143 137";
                LoadCredential = map (slot: "${slot}:${slotPath comp slot}") comp.allSlots;
              }
              // comp.limits;
          }
        else
          {
            restartTriggers = comp.decl.restartTriggers;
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

  natsContainerThings = lib.any (comp: comp.nats || comp.part) containerComponents;

  rootlessUsers = lib.unique (map (c: c.user) (builtins.filter (c: c.rootless) containerComponents));
  homeOf = user: (lib.findFirst (c: c.user == user) null containerComponents).home;
in
{
  options.bnox.containers.computed = lib.mkOption {
    type = lib.types.anything;
    internal = true;
    readOnly = true;
    default = map (c: { inherit (c) thing component containerName serviceName user rootless part actor; }) containerComponents;
    description = "Every container unit bnox runs (for the build services, outbound and tests).";
  };

  config.virtualisation.oci-containers.containers = containers;

  # v0.13.0 (D163): linger-users (nixpkgs) is a oneshot that every lingering
  # user's podman unit wants, so each container restart reran it and a deploy
  # restarting several hit its start limit (finding 2Y6V). It stays active
  # after its run; it still runs at boot and when the lingering users change
  # (the list is in its script, so the switch restarts it).
  config.systemd.services =
    serviceHardening
    // lib.optionalAttrs (rootlessUsers != [ ] && config.users.manageLingering) {
      linger-users.serviceConfig.RemainAfterExit = true;
    };

  config.bnox.secrets.fileSlots = fileSlots;

  # rootless: each user lingers (its user manager, the pause process's scope)
  # and has subordinate ids for its user namespace
  config.users.users = lib.mkMerge (
    [ (builtins.listToAttrs (map (u: lib.nameValuePair u { linger = true; autoSubUidGidRange = true; }) rootlessUsers)) ]
    # D034: shared folders' groups
    ++ map (c: { ${c.user}.extraGroups = c.decl.groups; }) (builtins.filter (c: !c.part && c.decl.groups != [ ]) containerComponents)
  );

  # rootless: the runtime dir, and the user's cache owned by the user
  # (podman keeps its blob cache there; a root build must not own it); the
  # image links' folder
  config.systemd.tmpfiles.settings.bnox-state = lib.mkMerge (map (c: c.decl.stateDirs) containerComponents);
  config.systemd.tmpfiles.rules = lib.optionals (rootlessUsers != [ ]) (
    [
      "d /run/bnox/rootless 0755 root root -"
      "d /var/lib/bnox/images 0755 root root -"
      "d /var/lib/bnox/rootless 0755 root root -"
    ]
    ++ lib.concatMap (u: [
      "d ${runtimeDir u} 0700 ${u} ${u} -"
      "d ${storageDir u} 0700 ${u} ${u} -"
      "d ${homeOf u}/.cache 0700 ${u} ${u} -"
    ]) rootlessUsers
  );

  config.assertions = map (c: {
    assertion = isPodman;
    message = "bnox: the separate container part \"${c.containerName}\" needs the podman backend (it runs rootless)";
  }) partContainers;

  config.virtualisation.podman.extraPackages = lib.mkIf (
    isPodman && natsContainerThings
  ) [ pkgs.slirp4netns ];
}
