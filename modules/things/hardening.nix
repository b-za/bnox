{ lib }:
let
  minOpt = a: b: if a == null then b else if b == null then a else lib.min a b;
  maxOpt = a: b: if a == null then b else if b == null then a else lib.max a b;
in
{
  # v0.9.0 (bnox D068): a component's resource limits, the same on every kind
  # of unit. h: its declared hardening; t: the host's tighten. The stricter
  # value wins (the lower one, the higher OOM score).
  limits =
    h: t:
    let
      v = {
        mem = minOpt h.memoryMaxMiB t.memoryMaxMiB;
        tasks = minOpt h.tasksMax t.tasksMax;
        cpu = minOpt h.cpuQuotaPercent t.cpuQuotaPercent;
        high = minOpt h.memoryHighMiB t.memoryHighMiB;
        swap = minOpt h.memorySwapMaxMiB t.memorySwapMaxMiB;
        oom = maxOpt h.oomScoreAdjust t.oomScoreAdjust;
        weight = minOpt h.cpuWeight t.cpuWeight;
      };
    in
    lib.optionalAttrs (v.mem != null) { MemoryMax = "${toString v.mem}M"; }
    // lib.optionalAttrs (v.tasks != null) { TasksMax = toString v.tasks; }
    // lib.optionalAttrs (v.cpu != null) { CPUQuota = "${toString v.cpu}%"; }
    // lib.optionalAttrs (v.high != null) { MemoryHigh = "${toString v.high}M"; }
    // lib.optionalAttrs (v.swap != null) { MemorySwapMax = "${toString v.swap}M"; }
    // lib.optionalAttrs (v.oom != null) { OOMScoreAdjust = toString v.oom; }
    // lib.optionalAttrs (v.weight != null) { CPUWeight = toString v.weight; };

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
