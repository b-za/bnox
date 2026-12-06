# v0.6.0 — start order and the start check (bnox D035, D016; bnox-bg
# D655, D648).
#
# Every unit of a NATS thing (its containers, host-install components and
# separate parts):
#   - After and Requires the keys, the broker and its owner's space unit;
#   - After and Wants each declared callee's space unit and units (a failed
#     callee shows in the start check, not as a dependency failure);
#   - PartOf the broker: it restarts with a real broker restart (D022);
#   - ExecStartPre: the start check. As the unit's own NATS identity it reads
#     each callee's <callee>.version from the contracts bucket and refuses
#     to start when the contract is outside the declared range.
# A callee cycle fails evaluation.
{ lib, config, pkgs, ... }:
let
  things = lib.filterAttrs (_: t: t.enable) config.bnox.things;
  natsCfg = config.bnox.nats;
  natsOn = config.services.nats.enable;
  isNats = n: (things.${n} or { hardening.network.nats = false; }).hardening.network.nats;

  # every unit of a thing, with its actor
  containers = config.bnox.containers.computed;
  unitsOf =
    n: t:
    map (c: {
      service = c.serviceName;
      actor = if c.part then c.actor else n;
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
          [ { service = "${n}-${cn}"; actor = n; } ]
      ) (lib.filterAttrs (_: c: c.enable && c.runtime == "host-install") t.components)
    );

  calleesOf = n: builtins.filter (d: things ? ${d}) (builtins.attrNames things.${n}.deps);

  # callee cycles: a DFS from each thing
  cycleFrom =
    start:
    let
      go =
        path: n:
        if builtins.elem n path then
          (if n == start then [ (path ++ [ n ]) ] else [ ])
        else
          lib.concatMap (go (path ++ [ n ])) (calleesOf n);
    in
    lib.concatMap (go [ start ]) (calleesOf start);
  cycles = lib.unique (map (c: lib.concatStringsSep " → " c) (lib.concatMap cycleFrom (builtins.attrNames things)));

  # the start check (D016)
  check = n: u: pkgs.writeShellScript "bnox-start-check-${u.service}" (checkText n u);
  checkText =
    n: u:
    let
      deps = things.${n}.deps;
    in
    ''
      set -uo pipefail
      export PATH=${lib.makeBinPath [ pkgs.natscli pkgs.jq pkgs.coreutils pkgs.gnused ]}
      export NATS_URL=nats://127.0.0.1:4222
      export NATS_NKEY=/var/lib/bnox/nats/${u.actor}.seed
      inbox=${natsCfg.root}.inbox.${u.actor}
      # range terms: >=N >N <=N <N =N N; all must hold; "" is any version
      holds() { # contract range
        v=$1; shift
        for term in $1; do
          op=$(printf '%s' "$term" | sed -E 's/^(>=|<=|>|<|=)?[0-9]+$/\1/'); num=$(printf '%s' "$term" | sed -E 's/^(>=|<=|>|<|=)?([0-9]+)$/\2/')
          case "$op" in
            ">=") [ "$v" -ge "$num" ] || return 1 ;;
            "<=") [ "$v" -le "$num" ] || return 1 ;;
            ">") [ "$v" -gt "$num" ] || return 1 ;;
            "<") [ "$v" -lt "$num" ] || return 1 ;;
            *) [ "$v" -eq "$num" ] || return 1 ;;
          esac
        done
        return 0
      }
      ok=1
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (dep: range: ''
          ${lib.optionalString (range != "") ''
            got=$(nats --inbox-prefix "$inbox" kv get ${natsCfg.contractsBucket} ${dep}.version --raw 2>/dev/null || true)
            c=$(printf '%s' "$got" | jq -r '.contract // empty' 2>/dev/null || true)
            tag=$(printf '%s' "$got" | jq -r '.tag // "?"' 2>/dev/null || true)
            if [ -z "$c" ]; then
              echo "bnox: ${n} needs ${dep} contract \"${range}\": ${dep} has published no version" >&2; ok=0
            elif ! holds "$c" "${range}"; then
              echo "bnox: ${n} needs ${dep} contract \"${range}\": ${dep} $tag serves contract $c — not starting" >&2; ok=0
            fi
          ''}
        '') deps
      )}
      [ "$ok" = 1 ]
    '';

  unitConfig =
    n: t: u:
    let
      callees = calleesOf n;
      calleeUnits = lib.concatMap (d: map (v: "${v.service}.service") (unitsOf d things.${d})) callees;
      calleeSpaces = map (d: "bnox-nats-space-${d}.service") (builtins.filter isNats callees);
      own = [ "bnox-nats-keygen.service" "nats.service" "bnox-nats-space-${n}.service" ];
      ranged = lib.filterAttrs (_: r: r != "") t.deps;
    in
    lib.nameValuePair u.service {
      after = own ++ calleeSpaces ++ calleeUnits;
      requires = own;
      wants = calleeSpaces ++ calleeUnits;
      partOf = [ "nats.service" ];
      serviceConfig = lib.optionalAttrs (ranged != { }) {
        # "+": root only to read the unit's own seed; the check talks to the
        # broker as that actor
        ExecStartPre = lib.mkBefore [ "+${check n u}" ];
      };
    };
in
{
  options.bnox.computed.startCheckText = lib.mkOption {
    type = lib.types.anything;
    internal = true;
    readOnly = true;
    default = lib.mapAttrs (n: t: map (u: { inherit (u) service; text = checkText n u; }) (unitsOf n t)) things;
    description = "The start checks' scripts (for tests).";
  };

  config = lib.mkIf natsOn {
    assertions = map (c: {
      assertion = false;
      message = "bnox: a callee cycle: ${c} (bnox D035)";
    }) cycles;
    systemd.services = builtins.listToAttrs (
      lib.concatLists (lib.mapAttrsToList (n: t: map (unitConfig n t) (unitsOf n t)) (lib.filterAttrs (n: _: isNats n) things))
    );
  };
}
