{ lib }:
{
  bundle =
    { writablePaths, ipAddressAllow ? [ ] }:
    {
      ProtectSystem = "strict";
      ProtectHome = "true";
      ReadWritePaths = lib.concatStringsSep " " writablePaths;
      PrivateTmp = "true";
      PrivateDevices = "true";
      NoNewPrivileges = "true";
      CapabilityBoundingSet = "";
      SystemCallFilter = "@system-service";
      RestrictAddressFamilies = "AF_INET AF_INET6";
      ProtectKernelTunables = "true";
      ProtectKernelModules = "true";
      ProtectKernelLogs = "true";
      ProtectControlGroups = "true";
      ProtectClock = "true";
      ProtectHostname = "true";
      ProtectProc = "invisible";
      ProcSubset = "pid";
      IPAddressDeny = "any";
      IPAddressAllow = lib.concatStringsSep " " ipAddressAllow;
    };

  runnerBundle =
    { ipAddressAllow ? [ ] }:
    {
      ProtectSystem = "strict";
      ProtectHome = "read-only";
      ReadWritePaths = "/var/lib/containers /var/cache/containers";
      PrivateTmp = "true";
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
      ProtectKernelModules = "true";
      ProtectKernelLogs = "true";
      ProtectClock = "true";
      ProtectProc = "invisible";
      IPAddressDeny = "any";
      IPAddressAllow = lib.concatStringsSep " " ipAddressAllow;
    };

  # v0.5.0 (D009 point 2): a rootless container's unit runs podman as the
  # thing's user. No private mount namespace (ProtectSystem, ProtectHome,
  # PrivateTmp, ReadWritePaths, ProtectKernelModules): the user namespace's
  # pause process outlives the unit and later podman calls join its mounts,
  # so a per-unit view goes stale on the next start (bnox-bg G167). The bounds here
  # are the unprivileged user, its user namespace, and the cgroup's IP rules.
  rootlessRunnerBundle =
    { ipAddressAllow ? [ ] }:
    {
      RestrictAddressFamilies = "AF_UNIX AF_INET AF_INET6 AF_NETLINK";
      ProtectClock = "true";
      IPAddressDeny = "any";
      IPAddressAllow = lib.concatStringsSep " " ipAddressAllow;
    };

  overrideModule =
    { name, ... }:
    {
      options.hardening = lib.mkOption {
        type = lib.types.submodule {
          options.network = lib.mkOption {
            type = lib.types.submodule {
              options = {
                outboundHTTPS = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                };
                nats = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                };
              };
            };
            default = { };
          };
        };
        default = { };
      };
    };
}
