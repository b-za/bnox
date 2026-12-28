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
        max_msgs = if (s.maxMsgs or null) == null then -1 else s.maxMsgs;
        max_bytes = if s.maxBytes == null then -1 else s.maxBytes;
        max_age = ns (c.maxAgeDays s * 24 * 60 * 60);
        max_msg_size = -1;
        storage = "file";
        # D097, D098: a probe stream drops its oldest probes when full
        discard = if s.maxBytes == null || (s.discardOld or false) then "old" else "new";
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
  # v0.11.0-rc.2 (bghub#7): only a thing that uses a facet has facet keys
  # under <thing>.org.; every other space unit's script stays as it was, so
  # a switch to v0.11.0 restarts no unit that requires it
  facetOwner = o: lib.any (i: i.thing == o) (builtins.attrValues config.bnox.facets.computed.plan.installs);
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

  # v0.10.0 (spec 2737 §6): the org keys of a thing's further installs
  orgKeysOf = owner: lib.concatMap (i: let f = contractFiles i.name; in map (o: { inherit o f; }) i.orgs) (c.installsOf owner);
  orgKeyNamesOf = owner: lib.concatMap (k: lib.optional (k.f.contract != null) "${owner}.org.${k.o}.contract" ++ [ "${owner}.org.${k.o}.version" ] ++ map (p: "${owner}.org.${k.o}.playbook.${p}") (builtins.attrNames k.f.playbooks));
  # v0.11.1 (D136): every contract key a space unit writes, for validate
  contractKeys = lib.concatMap (
    owner:
    let cf = contractFiles owner; in
    lib.optional (cf.contract != null) "${owner}.contract"
    ++ [ "${owner}.version" ]
    ++ map (p: "${owner}.playbook.${p}") (builtins.attrNames cf.playbooks)
    ++ orgKeyNamesOf owner (orgKeysOf owner)
  ) (builtins.attrNames things);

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
      orgKeyNames = orgKeyNamesOf owner orgKeys;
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
            # v0.10.0 (D083, D091): a durable the move made at its stream's
            # end keeps that start (by_start_sequence); the rest is declared
            cfg=$(cat "$3")
            live=$(n req "\$JS.API.CONSUMER.INFO.$1.$2" '{}' --raw 2>/dev/null)
            if [ "$(printf '%s' "$live" | jq -r '.config.deliver_policy // empty')" = by_start_sequence ]; then
              cfg=$(jq -c --argjson s "$(printf '%s' "$live" | jq '.config.opt_start_seq')" '. + {deliver_policy: "by_start_sequence", opt_start_seq: $s}' <<<"$cfg")
            fi
            api "\$JS.API.CONSUMER.CREATE.$1.$2" "{\"stream_name\":\"$1\",\"action\":\"update\",\"config\":$cfg}" && return 0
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
          ${if facetOwner owner then ''
          # v0.11.0: facet keys are bnox-nats-facets' and a deploy's (D109)
          for k in $(n kv ls ${B} 2>/dev/null | grep "^${owner}\.org\." | grep -Ev '${config.bnox.facets.computed.keyRe}' || true); do''
          else ''
          for k in $(n kv ls ${B} 2>/dev/null | grep "^${owner}\.org\." || true); do''}
            case "$keepOrg" in *" $k "*) ;; *) n kv del ${B} "$k" --force >/dev/null && echo "deleted $k";; esac
          done
        ''}
        exit $rc
      '';
    };
  # ---- v0.10.0 (D083, D086, D091; spec 2737 §9): the move -----------------
  # A host that ran an earlier bnox holds each thing stream under its common
  # name (<owner>-<kind>-<split>), capturing every org. The move gives each
  # org its own stream:
  #   prepare (while things run): create each org stream with a JetStream
  #     source from the old one, filtered to its org; wait until caught up.
  #     `bnox-move-prepare` (system.build.bnoxMovePrepare) runs this on the
  #     old system before the switch, so the switch only cuts over.
  #   cut-over (bnox-nats-move, at the switch, before the space units and
  #     so before every NATS thing): prepare if not done; check that every
  #     durable on an old stream has nothing pending (D091) — else stop
  #     before cutting over and say which; then the old stream's subjects
  #     move to <root>.retired.<old>, each org stream drops its source and
  #     takes its subjects, and the declared durables are made at each org
  #     stream's end. The old stream is kept (keepDays, stage 5).
  moveGroups = builtins.attrValues (
    lib.groupBy (g: g.common) (builtins.filter (st: st.org != null) c.streams)
  );
  movePlan = map (sts: let h = builtins.head sts; in {
    old = h.common;
    news = map (st: {
      name = st.name;
      inherit (st) base;
      config = streamConfig st;
      subjects = st.subjects;
      durables = map (k: { name = k.durable; config = consumerConfig k; }) (builtins.filter (k: k.stream == st.name) (c.ownConsumers ++ c.grantedConsumers));
    }) sts;
  }) moveGroups;
  moveLib = ''
    set -uo pipefail
    export NATS_NKEY=${seed}
    # rc.2 on bghubtest (b-za/bghub#3, 7819077533): one slow STREAM.UPDATE
    # (53 s) held the JetStream API, and the requests behind it timed out
    # after natscli's default 5 s. The move's requests wait requestSec.
    n() { ${natscli}/bin/nats --inbox-prefix ${c.opsInbox} --timeout ${toString cfg.move.requestSec}s "$@"; }
    req() { n req "$1" "$2" --raw 2>/dev/null; }
    ok() { [ -n "$1" ] && [ -z "$(printf '%s' "$1" | ${pkgs.jq}/bin/jq -r '.error.description // empty' 2>/dev/null)" ]; }
    jq() { ${pkgs.jq}/bin/jq "$@"; }
    # rc.1 on bghubtest (b-za/bghub#3, 7816658755): right after the switch
    # every request got no answer; `live` read that as "no old stream" and
    # the move did nothing, silently. Now: wait for JetStream first, and
    # stop on any request that gets no answer.
    ready() {
      for _ in $(seq 1 ${toString cfg.move.readySec}); do
        ok "$(${natscli}/bin/nats --inbox-prefix ${c.opsInbox} --timeout 2s req '$JS.API.INFO' '{}' --raw 2>/dev/null)" && return 0; sleep 1
      done
      echo "bnox-move: JetStream did not answer within ${toString cfg.move.readySec}s; nothing done" >&2; exit 3
    }
    live() { # 0 live, 1 not found; no answer or another error stops the script
      r=$(req "\$JS.API.STREAM.INFO.$1" '{}')
      ok "$r" && return 0
      [ "$(printf '%s' "$r" | ${pkgs.jq}/bin/jq -r '.error.err_code // empty' 2>/dev/null)" = 10059 ] && return 1
      if [ -n "$r" ]; then e=$(printf '%s' "$r" | ${pkgs.jq}/bin/jq -r '.error.description // "unreadable answer"' 2>/dev/null); else e="no answer"; fi
      echo "bnox-move: $1: $e; stopping" >&2
      exit 3
    }
    retired() { req "\$JS.API.STREAM.INFO.$1" '{}' | jq -e '.config.subjects == ["${root}.retired.'"$1"'"]' >/dev/null; }
    source_into() { # old new config subject… : the org stream, filled from the old one
      old=$1 new=$2 conf=$3; shift 3
      live "$new" && return 0
      body=$(jq -c --arg old "$old" --arg mv "${root}.moving.$new" --args '. + {subjects: [$mv], sources: [{name: $old, subject_transforms: ($ARGS.positional | map({src: ., dest: ""}))}]}' "$@" <"$conf")
      r=$(req "\$JS.API.STREAM.CREATE.$new" "$body"); ok "$r" || { echo "bnox-move: $new: $(printf '%s' "$r" | jq -r '.error.description // "no answer"')" >&2; return 1; }
      echo "bnox-move: $new created, filling from $old"
    }
    has_subjects() { # stream config-file : true once the stream holds its subjects and has no sources
      req "\$JS.API.STREAM.INFO.$1" '{}' | jq -e --slurpfile c "$2" '(.config.subjects == $c[0].subjects) and ((.config.sources // []) == [])' >/dev/null
    }
    moved_durable() { # stream durable : true when it exists and starts at a sequence (the move's)
      req "\$JS.API.CONSUMER.INFO.$1.$2" '{}' | jq -e '.config.deliver_policy == "by_start_sequence"' >/dev/null
    }
    # v0.10.1 (b-za/bghub#3, 7850863933): on bghub the prepare returned while
    # a copy still lagged by 147 964. nats-server sets a source's lag only
    # when a copied message arrives, so a new copy reads lag 0 before its
    # first one. A copy is caught up when its lag is 0 and it holds a
    # message, or when the old stream has none on its subjects.
    has_any() { # old subject : 0 a message, 1 none; no answer or another error stops the script
      r=$(req "\$JS.API.STREAM.MSG.GET.$1" "$(jq -nc --arg s "$2" '{seq: 1, next_by_subj: $s}')")
      ok "$r" && return 0
      [ "$(printf '%s' "$r" | jq -r '.error.err_code // empty' 2>/dev/null)" = 10037 ] && return 1
      echo "bnox-move: $1 on $2: $(printf '%s' "$r" | jq -r '.error.description // "no answer"' 2>/dev/null || echo "no answer"); stopping" >&2
      exit 3
    }
    copied() { # old new subject… : true once new holds every message of old on its subjects
      old=$1 new=$2; shift 2
      i=$(req "\$JS.API.STREAM.INFO.$new" '{}')
      ok "$i" || return 1
      [ "$(printf '%s' "$i" | jq -r '[.sources[]?.lag] | add // 0')" = 0 ] || return 1
      [ "$(printf '%s' "$i" | jq -r '.state.messages // 0')" != 0 ] && return 0
      for s in "$@"; do has_any "$old" "$s" && return 1; done
      return 0
    }
    wait_copied() { # old new subject… : wait until copied, at most waitSec
      for _ in $(seq 1 ${toString cfg.move.waitSec}); do
        copied "$@" && return 0; sleep 1
      done
      echo "bnox-move: $2 has not caught up with $1 after ${toString cfg.move.waitSec}s" >&2; return 1
    }
    pending() { # old: each durable with something pending or unacked
      for d in $(req "\$JS.API.CONSUMER.NAMES.$1" '{}' | jq -r '.consumers[]?'); do
        i=$(req "\$JS.API.CONSUMER.INFO.$1.$d" '{}')
        # D091 is about durables: an ephemeral reader (rc.3 on bghubtest:
        # graph's, 226 197 pending) goes with its connection, not the move
        printf '%s' "$i" | jq -e '.config.durable_name // empty' >/dev/null || continue
        p=$(printf '%s' "$i" | jq -r '(.num_pending // 0) + (.num_ack_pending // 0)')
        [ "$p" = 0 ] || echo "$1/$d: $p pending"
      done
    }
  '';
  storeDir = config.services.nats.settings.jetstream.store_dir or config.services.nats.dataDir;
  # v0.10.0 (D095): copying needs about the old streams' size again, plus
  # a margin; refuse before creating anything when the store lacks it
  diskCheck = ''
    need=0
    ${lib.concatMapStringsSep "\n" (g: ''if live ${g.old} && ! retired ${g.old}; then
      b=$(req "\$JS.API.STREAM.INFO.${g.old}" '{}' | jq -r '.state.bytes // 0'); need=$((need + b))
      for x in ${lib.concatMapStringsSep " " (x: x.name) g.news}; do live "$x" && need=$((need - $(req "\$JS.API.STREAM.INFO.$x" '{}' | jq -r '.state.bytes // 0'))); done
    fi'') movePlan}
    [ "$need" -lt 0 ] && need=0
    need=$((need + need / 10 + 268435456))
    free=$(df -B1 --output=avail ${storeDir} | tail -1 | tr -d ' ')
    if [ "$free" -lt "$need" ]; then
      echo "bnox-move: ${storeDir} has $free bytes free; the move needs about $need (the old streams again, plus 10% and 256 MiB). Nothing copied." >&2
      exit 1
    fi
  '';
  prepareScript = lib.concatMapStringsSep "\n" (g: ''
    if live ${g.old} && ! retired ${g.old}; then
      ${lib.concatMapStringsSep "\n  " (x: "source_into ${g.old} ${x.name} ${x.config} ${lib.escapeShellArgs x.subjects} || rc=1") g.news}
      ${lib.concatMapStringsSep "\n  " (x: "wait_copied ${g.old} ${x.name} ${lib.escapeShellArgs x.subjects} || rc=1") g.news}
    fi
  '') movePlan;
  moveScript = ''
    ${moveLib}
    rc=0 moved=0 before=0 absent=0
    ready
    ${diskCheck}
    ${prepareScript}
    [ $rc = 0 ] || { echo "bnox-move: not prepared; nothing cut over" >&2; exit 1; }
    # D091: nothing pending on an old stream, else stop before the cut-over
    busy=""
    ${lib.concatMapStringsSep "\n" (g: ''if live ${g.old} && ! retired ${g.old}; then busy="$busy$(pending ${g.old})"; fi'') movePlan}
    if [ -n "$busy" ]; then
      printf 'bnox-move: durables with pending messages; nothing cut over:\n%s\n' "$busy" >&2
      exit 1
    fi
    ${lib.concatMapStringsSep "\n" (g: ''
      if live ${g.old} && ! retired ${g.old}; then
        o=$(req "\$JS.API.STREAM.INFO.${g.old}" '{}' | jq -c '.config + {subjects: ["${root}.retired.${g.old}"]}')
        ok "$(req "\$JS.API.STREAM.UPDATE.${g.old}" "$o")" || retired ${g.old} || { echo "bnox-move: ${g.old} could not be retired" >&2; exit 1; }
        echo "bnox-move: ${g.old} retired"
        ${lib.concatMapStringsSep "\n  " (x: ''
          # v0.10.1: the old stream takes no more writes now; the copy takes
          # its subjects (and drops its source) only once it holds them all.
          # If not, it stays on its moving subject and the move fails below.
          if ! wait_copied ${g.old} ${x.name} ${lib.escapeShellArgs x.subjects}; then rc=1
          else
          ok "$(req "\$JS.API.STREAM.UPDATE.${x.name}" "$(jq -c '. ' ${x.config})")" || has_subjects ${x.name} ${x.config} || { echo "bnox-move: ${x.name} could not take its subjects" >&2; rc=1; }
          last=$(req "\$JS.API.STREAM.INFO.${x.name}" '{}' | jq -r '.state.last_seq')
          ${lib.concatMapStringsSep "\n  " (d: ''
            body=$(jq -c --argjson s "$((last + 1))" '. + {deliver_policy: "by_start_sequence", opt_start_seq: $s}' ${d.config})
            ok "$(req "\$JS.API.CONSUMER.CREATE.${x.name}.${d.name}" "{\"stream_name\":\"${x.name}\",\"action\":\"create\",\"config\":$body}")" || moved_durable ${x.name} ${d.name} || { echo "bnox-move: durable ${x.name}/${d.name} not made" >&2; rc=1; }'') x.durables}
          fi'') g.news}
        mkdir -p /var/lib/bnox/nats && echo "${g.old} $(date +%s)" >>/var/lib/bnox/nats/retired
        moved=$((moved + 1))
      elif live ${g.old}; then before=$((before + 1))
      else absent=$((absent + 1))
      fi
    '') movePlan}
    # v0.10.0 (D078, spec 2737 §7): a swap. Another generation that still
    # captures an org stream's subjects is retired, so the space unit can
    # make (or keep) the one the map names; filling it is the thing's or a
    # restore's
    ${lib.concatMapStringsSep "\n" (g: lib.concatMapStringsSep "\n" (x: ''
      for o in $(req '$JS.API.STREAM.NAMES' '{"subject":"${builtins.head x.subjects}"}' | jq -r '.streams[]?'); do
        [ "$o" = ${x.name} ] && continue
        case "$o" in ${x.base}|${x.base}-g*) ;; *) continue;; esac
        retired "$o" && continue
        u=$(req "\$JS.API.STREAM.INFO.$o" '{}' | jq -c --arg r "${root}.retired.$o" '.config + {subjects: [$r]}')
        ok "$(req "\$JS.API.STREAM.UPDATE.$o" "$u")" || { echo "bnox-move: $o could not be retired for ${x.name}" >&2; rc=1; continue; }
        echo "bnox-move: $o replaced by ${x.name}"; echo "$o $(date +%s)" >>/var/lib/bnox/nats/retired
      done'') g.news) movePlan}
    # an org stream left on its moving subject was never cut over
    ${lib.concatMapStringsSep "\n" (g: lib.concatMapStringsSep "\n" (x: ''
      if live ${x.name} && req "\$JS.API.STREAM.INFO.${x.name}" '{}' | jq -e '.config.subjects == ["${root}.moving.${x.name}"]' >/dev/null; then
        echo "bnox-move: ${x.name} still on ${root}.moving.${x.name}: not cut over" >&2; rc=1
      fi'') g.news) movePlan}
    echo "bnox-move: ${toString (builtins.length movePlan)} old streams: $moved retired now, $before retired before, $absent absent; rc $rc"
    exit $rc
  '';
  # keepDays (spec 2737 §7): a retired stream is deleted once its time is up
  retireScript = ''
    ${moveLib}
    f=/var/lib/bnox/nats/retired; [ -f "$f" ] || exit 0
    now=$(date +%s); keep=""
    while read -r st at; do
      [ -n "$st" ] || continue
      if [ $((now - at)) -lt $((${toString c.keepDays} * 86400)) ] || ! live "$st"; then
        live "$st" && keep="$keep$st $at\n"; continue
      fi
      if retired "$st"; then
        ok "$(req "\$JS.API.STREAM.DELETE.$st" '{}')" && echo "bnox-retire: deleted $st (retired $(date -d @"$at" -I 2>/dev/null || echo "$at"))" || keep="$keep$st $at\n"
      fi
    done <"$f"
    printf "$keep" >"$f.new" && mv "$f.new" "$f"
  '';
  movePrepare = pkgs.writeShellScriptBin "bnox-move-prepare" ''
    [ "$(id -u)" = 0 ] || { echo "bnox-move-prepare: run as root (it uses the ops key)" >&2; exit 1; }
    ${moveLib}
    rc=0
    ready
    ${diskCheck}
    ${prepareScript}
    ${lib.concatMapStringsSep "\n" (g: ''if live ${g.old} && ! retired ${g.old}; then pending ${g.old}; fi'') movePlan}
    exit $rc
  '';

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
    # v0.10.0 (D095): the file system the store is on
    read -r size used <<<"$(df -B1 --output=size,used ${storeDir} | tail -1)"
    if [ -n "''${size:-}" ] && [ "$size" -gt 0 ]; then
      r=$(awk -v b="$used" -v s="$size" 'BEGIN { printf "%.3f", b / s }')
      l=$(level "$r" ${lib.concatMapStringsSep " " toString cfg.attention.disk})
      [ -n "$l" ] && say "$l" "the store's disk at $r used" "{\"what\":\"disk\",\"bytes\":$used,\"size\":$size,\"ratio\":$r}"
    fi
    ${lib.optionalString (c.storage.max != null) ''
      r=$(awk -v b="$total" -v s=${toString c.storage.max} 'BEGIN { printf "%.3f", b / s }')
      l=$(level "$r" ${lib.concatMapStringsSep " " toString cfg.attention.host})
      [ -n "$l" ] && say "$l" "the host at $r of storeMax" "{\"what\":\"host\",\"bytes\":$total,\"storeMax\":${toString c.storage.max},\"ratio\":$r}"
    ''}
    exit 0
  '';
in
{
  options.bnox.nats.contractKeys = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    internal = true;
    readOnly = true;
    default = contractKeys;
    description = "Every key the space units write in the contracts bucket (v0.11.1, D136), facet keys aside.";
  };

  config = lib.mkIf natsOn {
    system.build.bnoxMovePrepare = movePrepare;
    systemd.services =
      lib.mapAttrs' (owner: _: lib.nameValuePair "bnox-nats-space-${owner}" (unitFor owner // {
        after = (unitFor owner).after ++ [ "bnox-nats-move.service" ];
        # rc.2 on bghubtest: after a failed move the space units made the
        # durables the move had not, from each org stream's first message,
        # so the copied history would be delivered again. They require it.
        requires = (unitFor owner).requires ++ [ "bnox-nats-move.service" ];
      })) c.owners
      // {
        bnox-nats-retire = {
          description = "bnox: delete retired streams after keepDays (bnox D078)";
          after = [ "nats.service" ];
          serviceConfig.Type = "oneshot";
          path = [ pkgs.coreutils ];
          script = retireScript;
        };
        # v0.10.0 (spec 2737 §9): the move, before every space unit
        bnox-nats-move = {
          description = "bnox: move thing streams to one per org (bnox D083)";
          wantedBy = [ "multi-user.target" ];
          after = [ "nats.service" "bnox-nats-auth.service" ];
          requires = [ "nats.service" ];
          serviceConfig = { Type = "oneshot"; RemainAfterExit = true; StateDirectory = "bnox/nats"; TimeoutStartSec = cfg.move.readySec + cfg.move.waitSec + 1800; };
          path = [ pkgs.coreutils ];
          script = moveScript;
        };
      }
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
    systemd.timers.bnox-nats-retire = {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnCalendar = "daily"; Persistent = true; };
    };
  };
}
