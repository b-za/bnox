# v0.12.0 — the restore side's bnox pieces (bnox D148 item 4; D140, D073,
# D074).
#
#   bnox.nats.restore = { reader = "bnox_restore"; switchMaxMinutes = 120; };
#   bnox.nats.scratch = { enable = true; port = 4223; storeMax = "10GiB"; };
#
# The restore actor, bnox-restore (modules/nats/default.nix), reads stream
# info on the live broker. While the restore switch is on it may also
# restore streams from snapshots, delete or change the stream a restore
# replaces, and publish into stored subjects (D073 point 3, D074 point 4);
# never the contracts bucket's stream. A person turns the switch on, as
# root:
#
#   bnox-restore-switch on [minutes]   at most switchMaxMinutes; ends by itself
#   bnox-restore-switch off
#   bnox-restore-switch status
#
# The switch is a file holding its end time; bnox-nats-auth merges the
# rights while it is in the future and reloads the broker (a reload applies
# changed permissions to live connections, T841); the switch reloads
# bnox-nats-auth, never restarts it (that would restart nats). A timer reruns it at the
# end time, and it removes the expired file.
#
# The scratch broker (D074) is a second nats-server on 127.0.0.1:<port>
# with its own folder. Only bnox-restore can log in, with full rights.
# The reader's units are told BNOX_RESTORE_SCRATCH (its URL; a container
# reaches the host's loopback as 10.0.2.2).
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.bnox.nats;
  c = cfg.computed;
  rs = cfg.restore;
  stateDir = "/var/lib/bnox/nats";
  scratchDir = "/var/lib/bnox-scratch";
  nkeyPy = ./nkey.py;
  keygenPy = pkgs.python3.withPackages (ps: [ ps.cryptography ]);
  natsOn = config.services.nats.enable;
  restoreOn = rs.reader != null;
  # nats-server takes a byte count (it refuses "10GiB")
  units = { B = 1; KiB = 1024; MiB = 1048576; GiB = 1073741824; TiB = 1099511627776; };
  sizeBytes =
    v:
    let m = builtins.match "([0-9]+)(B|KiB|MiB|GiB|TiB)" v; in
    if m == null then throw "bnox.nats.scratch.storeMax: \"${v}\" is not <n>B|KiB|MiB|GiB|TiB"
    else lib.toInt (builtins.elemAt m 0) * units.${builtins.elemAt m 1};

  switchCmd = pkgs.writeShellApplication {
    name = "bnox-restore-switch";
    runtimeInputs = [ pkgs.coreutils pkgs.systemd ];
    text = ''
      f=${c.restore.switchFile}
      max=${toString rs.switchMaxMinutes}
      [ "$(id -u)" = 0 ] || { echo "bnox-restore-switch: run as root" >&2; exit 2; }
      case "''${1:-status}" in
        on)
          m=''${2:-$max}
          [[ $m =~ ^[0-9]+$ ]] && [ "$m" -ge 1 ] && [ "$m" -le "$max" ] || { echo "bnox-restore-switch: minutes must be 1 to $max" >&2; exit 2; }
          until=$(( $(date +%s) + m * 60 ))
          echo "$until" >"$f.tmp" && mv "$f.tmp" "$f"
          systemctl stop bnox-restore-switch-end.timer 2>/dev/null || true
          systemctl reset-failed bnox-restore-switch-end.timer bnox-restore-switch-end.service 2>/dev/null || true
          systemd-run --quiet --unit=bnox-restore-switch-end --on-active="$((m * 60 + 1))s" --timer-property=AccuracySec=1s \
            systemctl reload bnox-nats-auth.service
          systemctl reload bnox-nats-auth.service
          echo "bnox: the restore switch is on until $(date -u -d "@$until" +%FT%TZ)"
          ;;
        off)
          rm -f "$f"
          systemctl stop bnox-restore-switch-end.timer 2>/dev/null || true
          systemctl reload bnox-nats-auth.service
          echo "bnox: the restore switch is off"
          ;;
        status)
          if [ -f "$f" ] && [ "$(cat "$f")" -gt "$(date +%s)" ]; then
            echo "on until $(date -u -d "@$(cat "$f")" +%FT%TZ)"
          else
            echo "off"
          fi
          ;;
        *) echo "usage: bnox-restore-switch on [minutes] | off | status" >&2; exit 2 ;;
      esac
    '';
  };
  # restore writes (D073 point 3, D081 point 3): what the host granted
  # for backups, through a root helper, only while the switch is on
  bg = config.bnox.nats.backup.computed.grants or { state = [ ]; shared = [ ]; slots = [ ]; };
  writeGrants = { inherit (bg) state shared slots; };
  writeOn = natsOn && restoreOn && rs.reader != "host" && (writeGrants.state != [ ] || writeGrants.shared != [ ] || writeGrants.slots != [ ]);
  writeGrantsFile = pkgs.writeText "bnox-restore-grants.json" (builtins.toJSON writeGrants);
  writeSock = "/run/bnox/restore-write/sock";
  writer = pkgs.writeShellApplication {
    name = "bnox-restore-write";
    runtimeInputs = [ pkgs.jq pkgs.gnutar pkgs.coreutils pkgs.findutils pkgs.gawk pkgs.systemd ];
    text = builtins.readFile ../../pkgs/bnox-restore-write.sh;
  };
        # the config (a public key only) is written as root, from the restore
        # actor's root-only seed; the broker runs as nats
  scratchConfigCmd = "+${pkgs.writeShellScript "bnox-nats-scratch-config" ''
          set -euo pipefail
          export PATH=${lib.makeBinPath [ keygenPy pkgs.jq pkgs.coreutils ]}
          pub=$(python3 ${nkeyPy} ${stateDir}/bnox-restore.seed)
          jq -n --arg pub "$pub" --argjson port ${toString cfg.scratch.port} --arg store "${scratchDir}/store" --argjson max ${toString (sizeBytes cfg.scratch.storeMax)} '
            { host: "127.0.0.1", port: $port, server_name: "bnox-scratch",
              jetstream: { store_dir: $store, max_file_store: $max, max_memory_store: 67108864 },
              authorization: { users: [ { nkey: $pub, permissions: { publish: ">", subscribe: ">" } } ] } }' \
            >${scratchDir}/nats.conf.new
          ${pkgs.nats-server}/bin/nats-server -c ${scratchDir}/nats.conf.new -t
          chown nats:nats ${scratchDir}/nats.conf.new
          chmod 0640 ${scratchDir}/nats.conf.new
          mv ${scratchDir}/nats.conf.new ${scratchDir}/nats.conf
        ''}";
in
{
  options.bnox.nats.restore.computed = lib.mkOption {
    type = lib.types.attrs;
    internal = true;
    default = { };
  };

  config = lib.mkMerge [
    {
      bnox.nats.restore.computed = {
        inherit writeOn writeGrants writeSock;
      };
    }
    (lib.mkIf writeOn {
      systemd.sockets.bnox-restore-write = {
        description = "bnox: the restore write helper's socket (D073, D152)";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ writeSock ];
        socketConfig = {
          Accept = true;
          SocketUser = rs.reader;
          SocketGroup = rs.reader;
          SocketMode = "0600";
          DirectoryMode = "0755";
          MaxConnections = 4;
        };
      };
      systemd.services."bnox-restore-write@" = {
        description = "bnox: the restore write helper, one connection (D073, D152)";
        serviceConfig = {
          ExecStart = "${writer}/bin/bnox-restore-write ${writeGrantsFile} ${c.restore.switchFile}";
          StandardInput = "socket";
          StandardOutput = "socket";
          StandardError = "journal";
          User = "root";
          # writes only the granted folders and slots
          CapabilityBoundingSet = [ "CAP_DAC_OVERRIDE" "CAP_CHOWN" "CAP_FOWNER" "CAP_FSETID" ];
          ProtectSystem = "strict";
          ReadWritePaths = [ "/var/lib" ];
          ProtectHome = true;
          PrivateTmp = true;
          PrivateNetwork = true;
          NoNewPrivileges = true;
          RestrictAddressFamilies = [ "AF_UNIX" ];
        };
      };
    })
    (lib.mkIf (natsOn && restoreOn) {
      environment.systemPackages = [ switchCmd ];
    })
    (lib.mkIf (natsOn && cfg.scratch.enable && restoreOn) {
      systemd.services.bnox-nats-scratch = {
        description = "bnox: the scratch broker, for restores only (D074)";
        wantedBy = [ "multi-user.target" ];
        requires = [ "bnox-nats-keygen.service" ];
        after = [ "bnox-nats-keygen.service" ];
        serviceConfig = {
          ExecStartPre = scratchConfigCmd;
          ExecStart = "${pkgs.nats-server}/bin/nats-server -c ${scratchDir}/nats.conf";
          User = "nats";
          Group = "nats";
          StateDirectory = "bnox-scratch";
          StateDirectoryMode = "0750";
          Restart = "on-failure";
          RestartSec = "10s";
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
        };
      };
    })
  ];
}
