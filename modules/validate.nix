# v0.6.0 — bnox-validate (bnox D019, D037; bnox-bg D651).
#
#   sudo bnox-validate
#
# runs, and counts pass, fail and skip:
#   1. the broker: every identity refused where it is not granted, accepted
#      on its unstored granted cells (modules/nats, the Go prober);
#   2. the echo fixture, when on: a granted caller gets its body back, an
#      ungranted one (ops) is refused (D026);
#   3. outbound, as each actor's user: a granted destination through its own
#      proxy, an ungranted one refused by the proxy, a direct connection
#      off the host dropped;
#   4. loopback, as each part's user with a list: each listed port reached
#      (answered or refused, not dropped), an unlisted port dropped;
#   5. inbound, per granted route through Caddy: it answers; a path outside
#      the routes answers 404; a route below public refuses a request from
#      the host's own outside address (skipped when it has none);
#   6. state folders: each declared one, and its parent, exists with its
#      user and mode (v0.6.1);
#   7. shares (D055): each leaf's owner, group and mode; its reader lists
#      it, another reader of the same owner cannot;
#   8. durables (v0.7.2, D060): every bnox-made durable's live config is
#      its declared one (filters, policies, ack wait, max deliver and ack
#      pending), read as ops;
#   9. the backup actor (v0.8.0, D062): it reads and may snapshot each
#      listed stream, and is refused an update of one and the info of an
#      unlisted one (requests the broker answers harmlessly if allowed);
#  10. the contracts bucket (v0.11.1, D134, D136): each planned facet's
#      key is published and all published facets pass bnox-facet check;
#      a key bnox writes nowhere is flagged, never deleted;
#  11. each thing's own checks (its checks package, built at its pinned
#      commit), as its user with its environment; and the host's checks.
#      A check exits 0 (pass), 1 (fail) or 77 (skip, the reason on stderr).
# Nothing here changes the host.
{
  lib,
  config,
  pkgs,
  bnoxDeclared,
  ...
}:
let
  natsCfg = config.bnox.nats;
  c = natsCfg.computed;
  ob = config.bnox.egress.computed;
  inb = config.bnox.inbound;
  things = lib.filterAttrs (_: t: t.enable) config.bnox.things;
  root = natsCfg.root;
  q = lib.escapeShellArg;

  asUser = u: "setpriv --reuid=${q u} --regid=${q u} --clear-groups --";

  echoPart = lib.optionalString config.bnox.fixtures.echo.enable ''
    echo "== the echo fixture"
    body="bnox-validate $(date +%s)"
    got=$(NATS_NKEY=/var/lib/bnox/nats/bnox-validate.seed nats --inbox-prefix ${root}.inbox.bnox-validate \
      request ${root}.request.bnox-validate.-.bnox_echo.ping.validate "$body" --raw --timeout 5s 2>&1 || true)
    if [ "$got" = "$body" ]; then ok "echo answers a granted caller"; else bad "echo: a granted caller got: $got"; fi
    # natscli exits 0 even when the broker refuses its publish: only the
    # echoed body counts as an answer (rc.3 on bghubtest)
    got=$(NATS_NKEY=/var/lib/bnox/nats/ops.seed nats --inbox-prefix ${root}.inbox.ops \
      request ${root}.request.ops.-.bnox_echo.ping.validate "$body" --raw --timeout 3s 2>/dev/null || true)
    if [ "$got" = "$body" ]; then
      bad "echo: an ungranted caller (ops) was answered"
    else
      ok "echo refuses an ungranted caller"
    fi
  '';

  hostOf = d: builtins.head (lib.splitString ":" d);
  # v0.8.2 (bghub-ec on bghubtest): a granted destination is checked for the
  # tunnel and a TLS handshake only (CONNECT answered, handshake completes),
  # so a non-HTTP port such as IMAP's 993 passes when it works
  withPort = d: if lib.hasInfix ":" d then d else "${d}:443";
  outboundPart = ''
    echo "== outbound"
    # v0.13.0 (D160): each proxy's port, and that its own proxy holds it (a
    # port taken by a program outside bnox's settings shows only here)
    ${lib.concatMapStrings (
      actor:
      let
        port = toString ob.ports.${actor};
        user = q "bnox-out-${actor}";
      in
      ''
        want=$(id -u ${user} 2>/dev/null || echo none)
        line=$(ss -Htlne "( sport = :${port} )" | head -n1)
        held=$(printf '%s' "$line" | grep -o 'uid:[0-9]*' | cut -d: -f2)
        [ -n "$held" ] || held=0 # ss leaves out root's uid
        if [ -z "$line" ]; then
          bad "${actor}'s proxy port ${port} (${ob.portSources.${actor}}): nothing listens"
        elif [ "$held" = "$want" ]; then
          ok "${actor}'s proxy holds port ${port} (${ob.portSources.${actor}})"
        else
          bad "${actor}'s proxy port ${port} (${ob.portSources.${actor}}) is held by uid $held, not bnox-out-${actor}"
        fi
      ''
    ) (builtins.attrNames ob.ports)}
    ${lib.concatMapStrings (
      a:
      let
        port = ob.ports.${a.actor} or null;
        dests = map (d: if d == "any" then "example.com:443" else d) a.granted;
      in
      lib.optionalString (port != null && a.user != null) ''
        ${lib.concatMapStrings (d: ''
          if ${asUser a.user} timeout 15 openssl s_client -brief -verify_return_error -proxy 127.0.0.1:${toString port} -connect ${withPort d} -servername ${hostOf d} </dev/null >/dev/null 2>&1; then
            ok "${a.actor} reaches ${d} through its proxy"
          else
            bad "${a.actor} cannot reach ${d} through its proxy"
          fi
        '') dests}
        ${lib.optionalString (!(builtins.elem "any" a.granted)) ''
          if ${asUser a.user} curl -sS -o /dev/null --max-time 10 -x http://127.0.0.1:${toString port} https://bnox-validate-denied.example.net/ 2>/dev/null; then
            bad "${a.actor}'s proxy let an ungranted destination through"
          else
            ok "${a.actor}'s proxy refuses an ungranted destination"
          fi
        ''}
        if ${asUser a.user} curl -sS -o /dev/null --max-time 5 --noproxy '*' https://${hostOf (builtins.head dests)}/ 2>/dev/null; then
          bad "${a.actor} reaches the outside without its proxy"
        else
          ok "${a.actor}'s direct connection off the host is dropped"
        fi
      ''
    ) (builtins.filter (a: a.granted != [ ]) ob.actors)}
  '';

  # refused (closed) or answered: reached; a timeout: dropped
  loopbackPart = ''
    echo "== loopback"
    reach() { # user port → 0 reached, 1 dropped
      rc=0
      setpriv --reuid="$1" --regid="$1" --clear-groups -- timeout 3 bash -c "exec 3<>/dev/tcp/127.0.0.1/$2" >/dev/null 2>&1 || rc=$?
      [ "$rc" -ne 124 ]
    }
    ${lib.concatMapStrings (
      l:
      let
        unlisted = lib.findFirst (p: !(builtins.elem p l.ports)) 1 [ 1 4222 8080 ];
      in
      lib.concatMapStrings (p: ''
        if reach ${q l.user} ${toString p}; then ok "${l.actor} reaches loopback port ${toString p}"; else bad "${l.actor} is dropped on its listed port ${toString p}"; fi
      '') l.ports
      + ''
        if reach ${q l.user} ${toString unlisted}; then bad "${l.actor} reaches unlisted loopback port ${toString unlisted}"; else ok "${l.actor} is dropped on unlisted port ${toString unlisted}"; fi
      ''
    ) ob.loopbackLimited}
  '';

  entries = lib.concatLists (
    map (
      g:
      let
        comp = config.bnox.things.${g.thing}.components.${g.component};
        routes = if g.routes == null then comp.routes else g.routes;
      in
      map (r: { inherit (g) host level sources; route = r; }) routes
    ) inb.grants
  );
  hostsWithRoot = lib.unique (map (e: e.host) (builtins.filter (e: e.route == "/") entries));
  inboundPart = ''
    echo "== inbound"
    code() { # host path [source] → the HTTP status ("000" when nothing answered)
      if [ -n "''${3:-}" ]; then
        curl -sk -o /dev/null -w '%{http_code}' --max-time 10 --interface "$3" --resolve "$1:443:$3" "https://$1$2" 2>/dev/null || true
      else
        curl -sk -o /dev/null -w '%{http_code}' --max-time 10 --resolve "$1:443:127.0.0.1" "https://$1$2" 2>/dev/null || true
      fi
    }
    ${lib.optionalString (lib.any (e: e.level != "public" && e.sources == [ ]) entries) "outside=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == \"src\") print $(i + 1) }' | head -1)"}
    ${lib.concatMapStrings (e: if e.sources != [ ] then ''
      skip "${e.host}${e.route}: it answers only its listed sources"
    '' else ''
      s=$(code ${q e.host} ${q e.route})
      case "$s" in 000|403) bad "${e.host}${e.route} (${e.level}) did not answer from the host: $s";; *) ok "${e.host}${e.route} answers ($s)";; esac
      ${lib.optionalString (e.level != "public") ''
        if [ -z "$outside" ]; then
          skip "${e.host}${e.route}: no outside address to test the ${e.level} level from"
        else
          s=$(code ${q e.host} ${q e.route} "$outside")
          if [ "$s" = 403 ]; then ok "${e.host}${e.route} refuses a request from outside its ${e.level} level"; else bad "${e.host}${e.route} (${e.level}) answered $s from $outside"; fi
        fi
      ''}
    '') entries}
    ${lib.concatMapStrings (h: ''
      s=$(code ${q h} /__bnox_validate_no_route__)
      if [ "$s" = 404 ]; then ok "${h}: a path outside its routes answers 404"; else bad "${h}: a path outside its routes answered $s"; fi
    '') (builtins.filter (h: !(builtins.elem h hostsWithRoot)) (lib.unique (map (e: e.host) entries)))}
  '';

  # a thing's checks, as its user, with what its units are told
  checkEnv =
    n:
    let
      t = things.${n};
      names = builtins.attrNames t.components;
      # v0.6.1 (bnox_auth on bghubtest): a thing made only of separate parts
      # has no unit of its own; its checks still run as the thing, so they
      # are told the thing's identity (from its first part's declarations,
      # without what only that part is told: BNOX_PART, its state paths)
      firstComp = lib.findFirst (cn: !t.components.${cn}.separate) null names;
      allParts = firstComp == null;
      compName = if allParts then builtins.head names else firstComp;
      unitDecl = bnoxDeclared.unit {
        thing = n;
        inherit compName;
        comp = t.components.${compName};
        part = false;
        instance = null;
        user = n;
        home = "/var/lib/${n}";
        actor = null;
        container = false;
      };
      decl =
        if names == [ ] then
          { env = { }; }
        else if allParts then
          unitDecl // { env = lib.filterAttrs (k: _: k != "BNOX_PART" && k != "BNOX_STATE" && !(lib.hasPrefix "BNOX_STATE_" k)) unitDecl.env; }
        else
          unitDecl;
      proxy = ob.ports.${n} or null;
      env =
        decl.env
        // { BNOX_CHECK_MODE = "validate"; HOME = "/var/lib/${n}"; }
        # v0.6.3 (D054): a key-holding thing's checks are told each held
        # mode's orgs and grants, as its units are; an as/<actor>/ check
        # reads its own entry by BNOX_NATS_ACTOR
        // lib.optionalAttrs ((config.bnox.computed.heldKeys.${n} or [ ]) != [ ]) {
          BNOX_PEOPLE_GRANTS = config.bnox.computed.peopleGrants.${n};
        }
        // lib.optionalAttrs (proxy != null) {
          HTTPS_PROXY = "http://127.0.0.1:${toString proxy}";
          HTTP_PROXY = "http://127.0.0.1:${toString proxy}";
          NO_PROXY = "localhost,127.0.0.1";
        };
    in
    env;
  envFile = n: pkgs.writeText "bnox-check-env-${n}" (lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") (checkEnv n)));
  # D051: a check under a held mode's key is told that mode's identity: the
  # key's path, its actor and its inbox. v0.6.3 (bnox_mcp on bghubtest):
  # systemd-run does not expand specifiers in --setenv, so
  # `--setenv=BNOX_CHECK_KEY=%d/…` reached the check as the literal
  # `%d/person-<actor>`; and the thing's EnvironmentFile= wins over
  # Environment=, so `--setenv=BNOX_NATS_ACTOR/INBOX` were overridden by the
  # thing's own. All three are now set inside the unit, after its
  # environment is loaded
  checkAsText = ''
    # bnox-check-as <actor> <inbox> <check> [args…]: run <check> as the held
    # mode <actor>: BNOX_CHECK_KEY names the credential person-<actor>
    actor=$1; inbox=$2; shift 2
    if [ -z "''${CREDENTIALS_DIRECTORY:-}" ] || [ ! -e "$CREDENTIALS_DIRECTORY/person-$actor" ]; then
      echo "bnox-check-as: no credential person-$actor in the unit (CREDENTIALS_DIRECTORY=''${CREDENTIALS_DIRECTORY:-unset})" >&2
      exit 1
    fi
    BNOX_CHECK_KEY="$CREDENTIALS_DIRECTORY/person-$actor"
    BNOX_NATS_ACTOR=$actor
    BNOX_NATS_INBOX=$inbox
    export BNOX_CHECK_KEY BNOX_NATS_ACTOR BNOX_NATS_INBOX
    exec "$@"
  '';
  checkAs = pkgs.writeShellApplication {
    name = "bnox-check-as";
    text = checkAsText;
  };
  runCheck = ''
    run_check() { # label user envfile seedslot exe [actor]
      label=$1; user=$2; envf=$3; slot=$4; exe=$5; actor=''${6:-}
      args=(--wait --pipe --quiet --collect -p "EnvironmentFile=$envf")
      [ -n "$user" ] && args+=(-p "User=$user")
      [ -n "$slot" ] && args+=(-p "EnvironmentFile=-$slot")
      cmd=("$exe")
      # D051: a check under a held mode's key
      if [ -n "$actor" ]; then
        # its key, actor and inbox are set inside the unit, by bnox-check-as
        # (v0.6.3: the thing's EnvironmentFile= would win over --setenv)
        args+=(-p "LoadCredential=person-$actor:/var/lib/bnox/nats/$actor.seed")
        cmd=(${checkAs}/bin/bnox-check-as "$actor" "${root}.inbox.$actor" "$exe")
      fi
      out=$(systemd-run "''${args[@]}" "''${cmd[@]}" 2>&1); rc=$?
      printf '%s\n' "$out" | sed "s|^|  $label: |"
      case $rc in 0) ok "$label";; 77) skip "$label";; *) bad "$label (exit $rc)";; esac
    }
  '';
  # v0.6.1: every declared state folder, and its parent, exists and is its
  # user's (bnox_auth on bghubtest: tmpfiles made `state` as root and
  # stopped, and the thing could not start)
  stateDirs = config.systemd.tmpfiles.settings.bnox-state or { };
  statePart = lib.optionalString (stateDirs != { }) ''
    echo "== state folders"
    ${lib.concatStrings (
      lib.mapAttrsToList (path: e: ''
        if [ ! -d ${q path} ]; then
          bad "${path}: missing"
        elif [ "$(stat -c '%U:%a' ${q path})" != ${q "${e.d.user}:${lib.removePrefix "0" e.d.mode}"} ]; then
          bad "${path}: $(stat -c '%U:%a' ${q path}), not ${e.d.user}:${lib.removePrefix "0" e.d.mode}"
        else
          ok "${path}"
        fi
      '') stateDirs
    )}
  '';
  # v0.7.0 (D055): each share leaf is the owner's, in its reader's group,
  # 2750; its reader lists it, another reader of the same owner cannot
  leaves = config.bnox.shares.computed;
  asReader = u: "setpriv --reuid=${q u} --regid=${q u} --init-groups --";
  sharesPart = lib.optionalString (leaves != [ ]) ''
    echo "== shares"
    ${lib.concatMapStrings (l: ''
      if [ ! -d ${q l.leaf} ]; then
        bad "${l.owner}.${l.share} for ${l.reader} (${l.org}): missing"
      elif [ "$(stat -c '%U:%G:%a' ${q l.leaf})" != ${q "${l.owner}:${l.readerUser}:2750"} ]; then
        bad "${l.owner}.${l.share} for ${l.reader} (${l.org}): $(stat -c '%U:%G:%a' ${q l.leaf}), not ${l.owner}:${l.readerUser}:2750"
      elif ! ${asReader l.readerUser} ls ${q l.leaf} >/dev/null 2>&1; then
        bad "${l.owner}.${l.share}: ${l.reader} cannot list its own leaf (${l.org})"
      else
        ok "${l.owner}.${l.share} for ${l.reader} (${l.org})"
      fi
    '') leaves}
    ${lib.concatMapStrings (
      l:
      lib.concatMapStrings (n: ''
        if ${asReader l.readerUser} ls ${q n.leaf} >/dev/null 2>&1; then
          bad "${l.owner}.${l.share}: ${l.reader} lists ${n.reader}'s leaf (${n.org})"
        else
          ok "${l.owner}.${l.share}: ${l.reader} cannot list ${n.reader}'s leaf (${n.org})"
        fi
      '') (builtins.filter (n: n.owner == l.owner && n.readerUser != l.readerUser) leaves)
    ) (lib.unique (map (l: l // { org = ""; leaf = ""; mount = ""; rel = ""; }) leaves))}
  '';
  # v0.7.2 (D060, bnox_graph rc.4 on bghubtest): a durable made under an
  # older manifest kept its old filter
  consumerConfig = import ./nats/consumer-config.nix { inherit lib pkgs; };
  durables = c.ownConsumers ++ c.grantedConsumers;
  durablesPart = lib.optionalString (config.services.nats.enable && durables != [ ]) ''
    echo "== durables"
    # the fields bnox sets, filters as one sorted list
    norm='{deliver_policy, ack_policy, ack_wait, max_deliver: (.max_deliver // -1), max_ack_pending, replay_policy, filters: (((.filter_subjects // []) + (if (.filter_subject // "") != "" then [.filter_subject] else [] end)) | sort)}'
    ${lib.concatMapStrings (k: ''
      live=$(NATS_NKEY=/var/lib/bnox/nats/ops.seed nats --inbox-prefix ${c.opsInbox} \
        req "\$JS.API.CONSUMER.INFO.${k.stream}.${k.durable}" '{}' --raw --timeout 5s 2>/dev/null || true)
      e=$(printf '%s' "$live" | jq -r '.error.description // empty' 2>/dev/null || echo "unreadable")
      if [ -z "$live" ] || [ -n "$e" ]; then
        bad "${k.stream}/${k.durable}: ''${e:-no answer}"
      else
        want=$(jq -cS "$norm" ${consumerConfig k})
        # v0.10.0 (D091): a durable the move made starts at its stream's end
        got=$(printf '%s' "$live" | jq -cS --argjson w "$want" ".config | $norm | if .deliver_policy == \"by_start_sequence\" then .deliver_policy = \$w.deliver_policy else . end")
        if [ "$got" = "$want" ]; then ok "${k.stream}/${k.durable}"; else bad "${k.stream}/${k.durable}: live $got, declared $want"; fi
      fi
    '') durables}
  '';
  # v0.10.0 (spec 2737 §10): each org of each thing has its streams,
  # capturing exactly that org; retired streams are deleted in time; what
  # is still thing-wide is listed
  thingStreams = builtins.filter (st: st.org != null) c.streams;
  orgsPart = lib.optionalString (config.services.nats.enable && thingStreams != [ ]) ''
    echo "== streams per org"
    # v0.10.0 (D095): a store that ran out of space keeps refusing writes
    # to the stream it failed on until nats restarts
    since=$(systemctl show nats.service -p ActiveEnterTimestamp --value 2>/dev/null)
    n=$(journalctl -u nats.service --since "''${since:-today}" --no-pager 2>/dev/null | grep -c "no space left on device" || true)
    if [ "''${n:-0}" = 0 ]; then ok "the broker has failed no write for space since it started"; else bad "the broker failed $n write(s) for lack of space since it started: free space, then restart nats"; fi
    ${lib.concatMapStrings (st: ''
      s=$(NATS_NKEY=/var/lib/bnox/nats/ops.seed nats --inbox-prefix ${c.opsInbox} \
        req "\$JS.API.STREAM.INFO.${st.name}" '{}' --raw --timeout 5s 2>/dev/null | jq -c '.config.subjects // empty' 2>/dev/null || true)
      if [ "$s" = '${builtins.toJSON st.subjects}' ]; then ok "${st.name} captures org ${st.org}"; else bad "${st.name}: subjects ''${s:-missing}, want "${lib.escapeShellArg (builtins.toJSON st.subjects)}; fi
    '') thingStreams}
    if [ -f /var/lib/bnox/nats/retired ]; then
      now=$(date +%s)
      while read -r st at; do
        [ -n "$st" ] || continue
        if [ $((now - at)) -le $(((${toString c.keepDays} + 1) * 86400)) ]; then ok "retired $st kept within keepDays"; else bad "retired $st is past keepDays (bnox-nats-retire)"; fi
      done </var/lib/bnox/nats/retired
    fi
    ${lib.concatMapStrings (b: ''
      skip "bucket ${b.name} is thing-wide: its orgs cannot move installs until ${b.owner} ships its split step"
    '') (builtins.filter (b: b.owner != "host") c.buckets)}
  '';
  # v0.8.0 (D062): an answer from the JetStream API means the broker let
  # the request through; a refused publish gets none
  bkc = c.backup;
  unlisted = lib.findFirst (st: !(builtins.elem st bkc.streams)) null (map (st: st.name) c.streams ++ map (b: b.stream) c.buckets);
  backupPart = lib.optionalString (config.services.nats.enable && bkc.on) ''
    echo "== backup"
    bq() { NATS_NKEY=/var/lib/bnox/nats/bnox-backup.seed nats --inbox-prefix ${bkc.inbox} req "$1" "$2" --raw --timeout 3s 2>/dev/null || true; }
    answered() { case "$1" in *io.nats.jetstream.api.v1.*) return 0;; *) return 1;; esac; }
    ${lib.concatMapStrings (st: ''
      if answered "$(bq "\$JS.API.STREAM.INFO.${st}" "")"; then ok "bnox-backup reads ${st}"; else bad "bnox-backup cannot read ${st}"; fi
      # no deliver subject: the broker answers with an error and sends nothing
      if answered "$(bq "\$JS.API.STREAM.SNAPSHOT.${st}" '{}')"; then ok "bnox-backup may snapshot ${st}"; else bad "bnox-backup may not snapshot ${st}"; fi
      # an empty config: refused by the broker if it ever got through
      if answered "$(bq "\$JS.API.STREAM.UPDATE.${st}" '{}')"; then bad "bnox-backup may update ${st}"; else ok "bnox-backup is refused an update of ${st}"; fi
    '') bkc.streams}
    ${lib.optionalString (unlisted != null) ''
      if answered "$(bq "\$JS.API.STREAM.INFO.${unlisted}" "")"; then bad "bnox-backup reads unlisted ${unlisted}"; else ok "bnox-backup is refused unlisted ${unlisted}"; fi
    ''}
  '';
  # v0.11.1 (D134, D136): the contracts bucket. Every planned facet has
  # its key, and what is published passes bnox-facet's check; a key bnox
  # writes nowhere is flagged for a person to delete (bnox never does)
  fcv = config.bnox.facets.computed;
  facetKeys = lib.concatMap (f: f.keys) fcv.files;
  # v0.12.0: what the build covers per backup facet key (modules/things/backup.nix)
  bkCov = natsCfg.backup.computed.coverage or { };
  bkCovFile = natsCfg.backup.computed.coverageFile;
  knownKeys = pkgs.writeText "bnox-contract-keys" (lib.concatMapStrings (k: "${k}\n") (lib.unique (natsCfg.contractKeys ++ facetKeys)));
  contractsPart = lib.optionalString config.services.nats.enable ''
    echo "== contracts bucket"
    cq() { NATS_NKEY=/var/lib/bnox/nats/ops.seed nats --inbox-prefix ${c.opsInbox} "$@"; }
    if ! keys=$(cq kv ls ${natsCfg.contractsBucket} 2>/dev/null); then
      bad "${natsCfg.contractsBucket}: cannot list its keys"
    else
      # an empty bucket is listed as a sentence, not as keys
      keys=$(printf '%s\n' "$keys" | grep -vxF 'No keys found in bucket' || true)
      ${lib.concatMapStrings (k: ''
        if printf '%s\n' "$keys" | grep -qxF ${q k}; then ok "facet key ${k} published"; else bad "facet key ${k} is not published (bnox-nats-facets, or a deploy, publishes it)"; fi
      '') facetKeys}
      ${lib.optionalString (facetKeys != [ ]) ''
        fdir=$(mktemp -d)
        for k in $(printf '%s\n' "$keys" | grep -E '${fcv.keyRe}' || true); do
          cq kv get ${natsCfg.contractsBucket} "$k" --raw >"$fdir/$k" 2>/dev/null || bad "facet key $k: unreadable"
        done
        if fout=$(${fcv.bin} check -plan ${fcv.planFile} -dir "$fdir" 2>&1); then
          ok "published facets pass bnox-facet check"
        else
          printf '%s\n' "$fout" | sed 's/^/  /'
          bad "published facets fail bnox-facet check (the lines above say why)"
        fi
        rm -rf "$fdir"
      ''}
      ${lib.optionalString (bkCov != { }) ''
        # v0.12.0 (D148 item 1, 5KJN): an item a published backup facet
        # names that this build does not cover (bnox.nats.backup) is
        # flagged; a rebuild with it covered, or the host's choice to leave
        # it out, settles it. Secret items are off unless the host covers them.
        for k in $(jq -r 'keys[]' ${bkCovFile}); do
          printf '%s\n' "$keys" | grep -qxF "$k" || continue
          if ! bf=$(cq kv get ${natsCfg.contractsBucket} "$k" --raw 2>/dev/null); then bad "backup facet $k: unreadable"; continue; fi
          if ! gaps=$(printf '%s' "$bf" | jq -r --slurpfile cov ${bkCovFile} --arg k "$k" '
                ($cov[0][$k]) as $c
                | (.items // [])[]
                | select((.secret // false) | not)
                | . as $i
                | if $i.stream then (if ($c.streams | index($i.stream)) != null then empty else "stream \($i.stream)" end)
                  elif $i.bucket then (if ($c.buckets | index($i.bucket)) != null then empty else "bucket \($i.bucket)" end)
                  elif $i.state then (if ($c.state | index($i.state)) != null then empty else "state \($i.state)" end)
                  else empty end' 2>/dev/null); then
            bad "backup facet $k: not JSON jq can read"; continue
          fi
          if [ -z "$gaps" ]; then
            ok "backup facet $k: every item is covered"
          else
            while IFS= read -r g; do
              skip "backup facet $k names $g, which this build does not cover (bnox.nats.backup; a rebuild covers it)"
            done <<<"$gaps"
          fi
        done
      ''}
      stray=0
      for k in $keys; do
        grep -qxF "$k" ${knownKeys} && continue
        bad "stray key $k in ${natsCfg.contractsBucket}: bnox writes no such key; check it, then delete it by hand (nats kv del ${natsCfg.contractsBucket} $k)"
        stray=$((stray + 1))
      done
      [ "$stray" -gt 0 ] || ok "${natsCfg.contractsBucket} holds only keys bnox writes"
    fi
  '';
  thingsWithChecks = lib.filterAttrs (_: t: t.checks != null) things;
  checksPart = ''
    echo "== things' checks"
    ${runCheck}
    ${lib.concatStrings (
      lib.mapAttrsToList (n: t: ''
        dir=/var/lib/bnox/packages/${n}/checks.current/bin
        if [ ! -d "$dir" ]; then
          bad "${n}: its checks are not built (deploy it)"
        else
          for exe in "$dir"/*; do
            [ -x "$exe" ] || continue
            run_check "${n}/$(basename "$exe")" ${q n} ${envFile n} ${lib.optionalString t.hardening.network.nats "/var/lib/bnox/secrets/${n}/nats_seed"} "$exe"
          done
          # D051: checks under each held mode's key
          held=" ${lib.concatStringsSep " " (config.bnox.computed.heldKeys.${n} or [ ])} "
          for adir in "$dir"/../as/*/; do
            [ -d "$adir" ] || continue
            a=$(basename "$adir")
            case "$held" in
              *" $a "*)
                for exe in "$adir"*; do
                  [ -x "$exe" ] || continue
                  run_check "${n}/as/$a/$(basename "$exe")" ${q n} ${envFile n} "" "$exe" "$a"
                done ;;
              *) bad "${n}: checks under as/$a, a key ${n} does not hold (bnox D051)" ;;
            esac
          done
        fi
      '') thingsWithChecks
    )}
    ${lib.concatMapStrings (p: ''
      for exe in ${p}/bin/*; do
        [ -x "$exe" ] || continue
        run_check "host/$(basename "$exe")" "" ${pkgs.writeText "bnox-check-env-host" "BNOX_CHECK_MODE=validate\n"} "" "$exe"
      done
    '') config.bnox.validate.checks}
  '';

  text = ''
    if [ "$(id -u)" != 0 ]; then echo "bnox-validate: run as root (it reads the seeds and acts as each user)" >&2; exit 2; fi
    pass=0; fail=0; skipped=0
    ok() { echo "  ok    $1"; pass=$((pass + 1)); }
    bad() { echo "  FAIL  $1"; fail=$((fail + 1)); }
    skip() { echo "  skip  $1"; skipped=$((skipped + 1)); }
    ${c.brokerProbe}
    ${echoPart}
    ${outboundPart}
    ${loopbackPart}
    ${inboundPart}
    ${statePart}
    ${sharesPart}
    ${durablesPart}
    ${orgsPart}
    ${backupPart}
    ${contractsPart}
    ${checksPart}
    echo "== bnox-validate: $pass passed, $fail failed, $skipped skipped"
    [ "$fail" -eq 0 ]
  '';

  validate = pkgs.writeShellApplication {
    name = "bnox-validate";
    runtimeInputs = [
      pkgs.natscli
      pkgs.jq
      pkgs.curl
      pkgs.openssl
      pkgs.util-linux
      pkgs.iproute2
      pkgs.gawk
      pkgs.gnused
      pkgs.coreutils
      pkgs.bash
      pkgs.systemd
      pkgs.gnugrep
    ];
    # the script counts failures itself
    bashOptions = [ ];
    inherit text;
  };
in
{
  options.bnox.validate = {
    checks = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Host-specific checks, in the things' format (executables in bin/; exit 0, 1 or 77).";
    };
    checkEnv = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.str);
      internal = true;
      readOnly = true;
      default = lib.mapAttrs (n: _: checkEnv n) thingsWithChecks;
      description = "The environment each thing's checks run with (for tests).";
    };
    text = lib.mkOption {
      type = lib.types.str;
      internal = true;
      readOnly = true;
      default = text;
      description = "bnox-validate's script (for tests).";
    };
    checkAsText = lib.mkOption {
      type = lib.types.str;
      internal = true;
      readOnly = true;
      default = checkAsText;
      description = "bnox-check-as's script (for tests).";
    };
  };

  config = lib.mkIf config.services.nats.enable {
    environment.systemPackages = [ validate ];
  };
}
