# v0.6.0 — one setup unit per owner (bnox D035; D013, D014, D038).
#
# bnox-nats-space-<owner>.service, a oneshot after the broker, as ops:
#   - ensures the owner's streams and buckets (complete, explicit configs:
#     natscli applies no defaults for absent fields, G8);
#   - ensures its own durables, and the durables bnox makes for grantees of
#     its offers (filtered to the grant; the grantee only pulls and acks);
#     an existing durable is updated to its declared config, and a change
#     JetStream refuses in place fails the unit, never a delete (v0.7.2, D060);
#   - for a thing: publishes <thing>.contract, <thing>.version and
#     <thing>.playbook.<name> into the contracts bucket from the pinned
#     commit, and deletes the playbooks it no longer ships.
# The host's unit also ensures the contracts bucket; every thing's unit
# runs after it.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.bnox.nats;
  c = cfg.computed;
  root = cfg.root;
  natscli = pkgs.natscli;
  hardening = import ../things/hardening.nix { inherit lib; };
  seed = "/var/lib/bnox/nats/ops.seed";
  ns = sec: sec * 1000 * 1000 * 1000;
  natsOn = config.services.nats.enable && config.services.nats.jetstream;

  streamConfig =
    s:
    pkgs.writeText "${s.name}.json" (
      builtins.toJSON {
        inherit (s) name subjects;
        retention = "limits";
        max_consumers = -1;
        max_msgs_per_subject = -1;
        max_msgs = -1;
        max_bytes = if s.maxBytes == null then -1 else s.maxBytes;
        max_age = ns (c.maxAgeDays s * 24 * 60 * 60);
        max_msg_size = -1;
        storage = "file";
        discard = if s.maxBytes == null then "old" else "new";
        num_replicas = 1;
        duplicate_window = ns 120;
      }
    );

  durationSec =
    v:
    let
      m = builtins.match "([0-9]+)(s|m|h|d)" v;
      mult = { s = 1; m = 60; h = 3600; d = 86400; };
    in
    lib.toInt (builtins.elemAt m 0) * mult.${builtins.elemAt m 1};

  # a KV bucket is a stream KV_<bucket> over $KV.<bucket>.>
  bucketConfig =
    b:
    let
      ttl = if b.ttl == null then 0 else durationSec b.ttl;
    in
    pkgs.writeText "${b.stream}.json" (
      builtins.toJSON {
        name = b.stream;
        subjects = [ "$KV.${b.name}.>" ];
        retention = "limits";
        max_consumers = -1;
        max_msgs_per_subject = b.history;
        max_msgs = -1;
        max_bytes = if b.maxBytes == null then -1 else b.maxBytes;
        max_age = ns ttl;
        max_msg_size = -1;
        storage = if b.memoryOnly then "memory" else "file";
        discard = "new";
        num_replicas = 1;
        duplicate_window = ns (if ttl > 0 && ttl < 120 then ttl else 120);
        allow_rollup_hdrs = true;
        deny_delete = true;
        deny_purge = false;
        allow_direct = true;
        mirror_direct = false;
      }
    );

  # v0.7.2 (D060): shared with bnox-validate
  consumerConfig = import ./consumer-config.nix { inherit lib pkgs; };

  things = lib.filterAttrs (n: _: n != "host") c.owners;
  thingOf = n: config.bnox.things.${n};

  # a thing's contract keys (D038), from its pinned commit (its source)
  contractFiles =
    n:
    let
      t = thingOf n;
      a = t.artifacts;
      at = rel: "${t.source}/${rel}";
      playbookDir = if a ? playbooks && a.playbooks.path != null then at a.playbooks.path else null;
      playbooks =
        if playbookDir == null || !(builtins.pathExists playbookDir) then
          { }
        else
          lib.mapAttrs' (f: _: lib.nameValuePair (lib.removeSuffix ".${lib.last (lib.splitString "." f)}" f) "${playbookDir}/${f}") (
            lib.filterAttrs (_: ty: ty == "regular") (builtins.readDir playbookDir)
          );
    in
    {
      contract = if a ? contract && a.contract.path != null then at a.contract.path else null;
      version = pkgs.writeText "${n}-version.json" (
        builtins.toJSON {
          contract = t.contract;
          tag = if t.pin == null then null else t.pin.tag;
          rev = if t.pin == null then null else t.pin.rev;
        }
      );
      inherit playbooks;
    };

  unitFor =
    owner:
    let
      sts = builtins.filter (s: s.owner == owner) c.streams;
      bks = builtins.filter (b: b.owner == owner) c.buckets ++ lib.optional (owner == "host") c.contractsBucket;
      cons = builtins.filter (k: k.owner == owner) (c.ownConsumers ++ c.grantedConsumers);
      isThing = owner != "host";
      cf = contractFiles owner;
      B = cfg.contractsBucket;
      # v0.10.0 (D079, spec 2737 §6): for each org a further install serves,
      # every key of that install's pinned commit under <thing>.org.<org>.
      insts = if isThing then c.installsOf owner else [ ];
      orgKeys = lib.concatMap (i: let f = contractFiles i.name; in map (o: { inherit o f; }) i.orgs) insts;
      orgKeyNames = lib.concatMap (k: lib.optional (k.f.contract != null) "${owner}.org.${k.o}.contract" ++ [ "${owner}.org.${k.o}.version" ] ++ map (p: "${owner}.org.${k.o}.playbook.${p}") (builtins.attrNames k.f.playbooks)) orgKeys;
      files = map streamConfig sts ++ map bucketConfig bks ++ map consumerConfig cons;
    in
    {
      description = "bnox: ${owner}'s streams, buckets, consumers${lib.optionalString isThing " and contract"}";
      wantedBy = [ "multi-user.target" ];
      after = [ "nats.service" ] ++ lib.optional isThing "bnox-nats-space-host.service";
      requires = [ "nats.service" ] ++ lib.optional isThing "bnox-nats-space-host.service";
      # a broker restart re-runs the setup (D035)
      partOf = [ "nats.service" ];
      restartTriggers = files ++ lib.optionals isThing ([ cf.version ] ++ lib.optional (cf.contract != null) cf.contract ++ builtins.attrValues cf.playbooks)
        ++ lib.concatMap (k: [ k.f.version ] ++ lib.optional (k.f.contract != null) k.f.contract ++ builtins.attrValues k.f.playbooks) orgKeys;
      environment.NATS_NKEY = seed;
      path = [ natscli pkgs.coreutils pkgs.jq ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      }
      // (hardening.bundle {
        writablePaths = [ ];
        ipAddressAllow = [ "127.0.0.1" ];
      });
      script = ''
        set -uo pipefail
        n() { nats --inbox-prefix ${c.opsInbox} "$@"; }
        # the JetStream API directly (rc.4 on bghubtest): natscli refuses to
        # update a KV bucket's stream without a terminal to confirm on
        api() { # subject body → 0, or the error on stderr
          r=$(n req "$1" "$2" --raw 2>/dev/null) || { echo "$1: no answer" >&2; return 2; }
          e=$(printf '%s' "$r" | jq -r '.error.description // empty' 2>/dev/null)
          [ -z "$e" ] || { echo "$1: $e" >&2; return 1; }
        }
        ensure() { # name config
          for _ in $(seq 1 15); do
            if api "\$JS.API.STREAM.INFO.$1" '{}' 2>/dev/null; then
              api "\$JS.API.STREAM.UPDATE.$1" "$(cat "$2")" && return 0
              echo "$1 could not be updated" >&2
              return 1
            elif api "\$JS.API.STREAM.CREATE.$1" "$(cat "$2")"; then
              echo "created $1"
              return 0
            fi
            sleep 1
          done
          echo "$1 could not be created" >&2
          return 1
        }
        consumer() { # stream durable config
          # v0.7.2 (D060, bnox_graph rc.4 on bghubtest): an existing durable
          # is updated to its declared config; JetStream applies a filter,
          # ack wait, max deliver and max ack pending in place and refuses a
          # deliver policy change, which fails the unit (ops deletes the
          # durable by hand if the thing agrees; never bnox)
          if api "\$JS.API.CONSUMER.INFO.$1.$2" '{}' 2>/dev/null; then
            api "\$JS.API.CONSUMER.CREATE.$1.$2" "{\"stream_name\":\"$1\",\"action\":\"update\",\"config\":$(cat "$3")}" && return 0
            echo "consumer $1/$2 could not be updated to its declared config; it keeps its old one" >&2
            return 1
          fi
          api "\$JS.API.CONSUMER.CREATE.$1.$2" "{\"stream_name\":\"$1\",\"action\":\"create\",\"config\":$(cat "$3")}" && echo "created consumer $1/$2" && return 0
          echo "consumer $1/$2 could not be created" >&2
          return 1
        }
        put() { # key file
          # v0.6.1 (bnox_gs on bghubtest): the value from stdin, not the
          # command line, where Linux caps one argument at 128 KiB
          n kv put ${B} "$1" <"$2" >/dev/null || { echo "could not publish $1" >&2; return 1; }
        }
        rc=0
        ${lib.concatMapStringsSep "\n" (s: "ensure ${s.name} ${streamConfig s} || rc=1") sts}
        ${lib.concatMapStringsSep "\n" (b: "ensure ${b.stream} ${bucketConfig b} || rc=1") bks}
        ${lib.concatMapStringsSep "\n" (k: "consumer ${k.stream} ${k.durable} ${consumerConfig k} || rc=1") cons}
        ${lib.optionalString isThing ''
          # the contract, its version and the playbooks from the pinned commit (D038)
          ${lib.optionalString (cf.contract != null) "put ${owner}.contract ${cf.contract} || rc=1"}
          put ${owner}.version ${cf.version} || rc=1
          ${lib.concatStringsSep "\n" (lib.mapAttrsToList (k: f: "put ${owner}.playbook.${k} ${f} || rc=1") cf.playbooks)}
          keep=" ${lib.concatMapStringsSep " " (k: "${owner}.playbook.${k}") (builtins.attrNames cf.playbooks)} "
          for k in $(n kv ls ${B} 2>/dev/null | grep "^${owner}\.playbook\." || true); do
            case "$keep" in *" $k "*) ;; *) n kv del ${B} "$k" --force >/dev/null && echo "deleted $k";; esac
          done
          ${lib.optionalString (cf.contract == null) "n kv del ${B} ${owner}.contract --force >/dev/null 2>&1 || true"}
          # v0.10.0 (spec 2737 §6): the org keys of further installs; an
          # org no longer given to one loses its keys
          ${lib.concatMapStringsSep "\n" (k: lib.concatStringsSep "\n" (
            lib.optional (k.f.contract != null) "put ${owner}.org.${k.o}.contract ${k.f.contract} || rc=1"
            ++ [ "put ${owner}.org.${k.o}.version ${k.f.version} || rc=1" ]
            ++ lib.mapAttrsToList (p: f: "put ${owner}.org.${k.o}.playbook.${p} ${f} || rc=1") k.f.playbooks
          )) orgKeys}
          keepOrg=" ${lib.concatStringsSep " " orgKeyNames} "
          for k in $(n kv ls ${B} 2>/dev/null | grep "^${owner}\.org\." || true); do
            case "$keepOrg" in *" $k "*) ;; *) n kv del ${B} "$k" --force >/dev/null && echo "deleted $k";; esac
          done
        ''}
        exit $rc
      '';
    };
  # D015: attention for ops, at rising levels, never a limit
  levels = [ "notice" "warning" "urgent" ];
  attentionScript = ''
    set -uo pipefail
    q() { NATS_NKEY=${seed} nats --inbox-prefix ${c.opsInbox} "$@"; }
    say() { # level what json
      echo "bnox-store: $1: $2"
      NATS_NKEY=/var/lib/bnox/nats/bnox-store.seed nats pub "${root}.event.bnox-store.-.host.attention.$1" "$3" >/dev/null 2>&1 || true
    }
    level() { # ratio thresholds…  → the highest level crossed, or nothing
      r=$1; shift; i=0; out=""
      for t in "$@"; do
        if awk -v r="$r" -v t="$t" 'BEGIN { exit !(r >= t) }'; then out=$(echo "${lib.concatStringsSep " " levels}" | cut -d' ' -f$((i + 1))); fi
        i=$((i + 1))
      done
      printf '%s' "$out"
    }
    bytesOf() { q stream info "$1" --json 2>/dev/null | jq -r '.state.bytes // 0'; }
    total=0
    for st in $(q stream ls --names 2>/dev/null); do
      b=$(bytesOf "$st"); total=$((total + b))
    done
    ${lib.concatMapStringsSep "
" (x: ''
      b=$(bytesOf ${x.stream}); r=$(awk -v b="$b" -v s=${toString x.softBytes} 'BEGIN { printf "%.3f", b / s }')
      l=$(level "$r" ${lib.concatMapStringsSep " " toString cfg.attention.soft})
      [ -n "$l" ] && say "$l" "${x.what} at $r of its soft cap" "{\"what\":\"${x.what}\",\"bytes\":$b,\"softBytes\":${toString x.softBytes},\"ratio\":$r}"
    '') c.storage.soft}
    ${lib.optionalString (c.storage.max != null) ''
      r=$(awk -v b="$total" -v s=${toString c.storage.max} 'BEGIN { printf "%.3f", b / s }')
      l=$(level "$r" ${lib.concatMapStringsSep " " toString cfg.attention.host})
      [ -n "$l" ] && say "$l" "the host at $r of storeMax" "{\"what\":\"host\",\"bytes\":$total,\"storeMax\":${toString c.storage.max},\"ratio\":$r}"
    ''}
    exit 0
  '';
in
{
  config = lib.mkIf natsOn {
    systemd.services =
      lib.mapAttrs' (owner: _: lib.nameValuePair "bnox-nats-space-${owner}" (unitFor owner)) c.owners
      // {
        bnox-store-attention = {
          description = "bnox: storage attention for ops (bnox D015)";
          after = [ "nats.service" ];
          path = [ natscli pkgs.coreutils pkgs.jq pkgs.gawk ];
          serviceConfig = {
            Type = "oneshot";
          }
          // (hardening.bundle {
            writablePaths = [ ];
            ipAddressAllow = [ "127.0.0.1" ];
          });
          script = attentionScript;
        };
      };
    systemd.timers.bnox-store-attention = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnUnitActiveSec = "${toString cfg.attention.intervalMin}min";
      };
    };
  };
}
