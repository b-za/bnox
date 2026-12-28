# v0.6.0 — start order and the start check (bnox D035, D016; bnox-bg
# D655, D648).
#
# Every unit of a NATS thing (its containers, host-install components and
# separate parts):
#   - After and Requires the keys, the broker and its owner's space unit;
#   - After and Wants each declared callee's space unit and units (a failed
#     callee shows in the start check, not as a dependency failure); a
#     callee kept stopped (D033) is only After, never Wanted: its caller
#     does not start it (v0.6.4);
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

  # every unit of a thing, with its actor (units.nix)
  unitsOf = n: _t: config.bnox.computed.thingUnits.${n} or [ ];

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
      deps = things.${n}.depsRanges;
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
      # v0.6.4: a stopped callee's units are ordered, not pulled in
      wanted = builtins.filter (s: !(builtins.elem s (map (u: "${u}.service") config.bnox.computed.stoppedUnits))) calleeUnits;
      # v0.10.2 (b-za/bghub#3): a further install owns no space; its
      # thing's space unit is its default install's
      own = [ "bnox-nats-keygen.service" "nats.service" ];
      # v0.11.2 (D145; bghub DYOK, MC5O): the thing's space unit is wanted
      # and ordered, not required, so a re-run of it (contract, playbooks,
      # stream settings) restarts no container or gateway; a space unit
      # that is not active still stops the thing from starting
      space = "bnox-nats-space-${if t.installOf != null then t.installOf else n}.service";
      spaceReady = pkgs.writeShellScript "bnox-space-ready-${u.service}" ''
        ${pkgs.systemd}/bin/systemctl is-active --quiet ${space} && exit 0
        echo "bnox: ${u.service} needs ${space}, which is not active ($(${pkgs.systemd}/bin/systemctl is-active ${space})) — not starting" >&2
        exit 1
      '';
      ranged = lib.filterAttrs (_: r: r != "") t.depsRanges;
    in
    lib.nameValuePair u.service {
      after = own ++ [ space ] ++ calleeSpaces ++ calleeUnits;
      requires = own;
      wants = [ space ] ++ calleeSpaces ++ wanted;
      partOf = [ "nats.service" ];
      serviceConfig = {
        # "+": root, to ask systemd about the space unit and (the start
        # check) to read the unit's own seed; the check talks to the broker
        # as that actor
        ExecStartPre = lib.mkBefore ([ "+${spaceReady}" ] ++ lib.optional (ranged != { }) "+${check n u}");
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
