# v0.6.4 — every unit of a thing, and what `stopped` means for them (bnox
# D033; bghubtest, bnox-bg S081: brix, kept stopped, was started anyway).
#
# A thing kept stopped is installed and keyed but nothing starts it:
#   - none of its units (containers, host-install components, separate
#     parts) is wanted by a target (wantedBy forced empty);
#   - no other unit Wants or Requires it (order.nix leaves a stopped callee
#     out of its callers' Wants; ordering, After/Before, stays: it starts
#     nothing);
#   - a slot change try-restarts it (restarts it only if someone started it
#     by hand), never starts it (secrets/backends/file.nix);
#   - a deploy does not restart it (deployment/pinned.nix).
# PartOf=nats.service stays: a broker restart propagates to it as a
# try-restart, which does not start a unit that is not running.
{ lib, config, ... }:
let
  things = lib.filterAttrs (_: t: t.enable) config.bnox.things;
  containers = config.bnox.containers.computed;

  # every unit of a thing, with its actor
  unitsOf =
    n: t:
    let
      # v0.10.2 (b-za/bghub#3, gap 4): a further install acts as
      # <installOf>~<suffix>: its start check reads that seed and inbox
      self = if t.installOf != null then "${t.installOf}~${t.suffix}" else n;
    in
    map (c: {
      service = c.serviceName;
      actor = if c.part then c.actor else self;
    }) (builtins.filter (c: c.thing == n) containers)
    ++ lib.concatLists (
      lib.mapAttrsToList (
        cn: c:
        if c.separate then
          map (i: {
            service = if i == null then "${n}-${cn}" else "${n}-${cn}-${i}";
            actor = if i == null then "${n}-${cn}" else i;
          }) (if c.perInstance then c.instances else [ null ])
        else
          [ { service = "${n}-${cn}"; actor = self; } ]
      ) (lib.filterAttrs (_: c: c.enable && c.runtime == "host-install") t.components)
    );

  thingUnits = lib.mapAttrs unitsOf things;
  stoppedUnits = lib.concatMap (n: map (u: u.service) thingUnits.${n}) (
    builtins.attrNames (lib.filterAttrs (_: t: t.stopped) things)
  );
in
{
  options.bnox.computed.thingUnits = lib.mkOption {
    type = lib.types.anything;
    internal = true;
    readOnly = true;
    default = thingUnits;
    description = "Every enabled thing's units ({ service; actor; }), parts and containers included.";
  };

  options.bnox.computed.stoppedUnits = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    internal = true;
    readOnly = true;
    default = stoppedUnits;
    description = "The units of the things kept stopped (D033): nothing may want, require or start them.";
  };

  config.systemd.services = lib.genAttrs stoppedUnits (_: { wantedBy = lib.mkForce [ ]; });
}
