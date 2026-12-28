# Pinned deploys (v0.3.2; bnox-bg D630, D631, D632).
#
#   deployer's machine: bnox-deploy <ssh-host> [pins path]
#     → git push each pinned thing's commit to <host>:/srv/<name> (refs/tags/<tag>)
#     → git push the host repo's commit to <host>:/srv/bnox-host.git (refs/heads/deploy)
#     → ssh <host> bnox-deploy-request <host-repo rev>
#   host: bnox-pins.path → bnox-pins.service (root)
#     → reads the pins file at that commit (bnox.pins.repoPath)
#     → for each thing whose rev differs from the deployed one:
#         <name>-build.service: guard (the commit's .bnox equals the evaluated
#         manifest, else "rebuild needed"), nix build from the commit's git
#         objects, podman load + tag :current, restart, record the rev
#     → writes the result to /var/lib/bnox/pins/status/<rev>
#
# Deployers are ordinary users in the bnox-deploy group: no sudo, no rebuild.
# The host never fetches from GitHub. A thing new to the pins file, or whose
# manifest changed, needs a rebuild first (D631).
{ lib, config, pkgs, ... }:
let
  cfg = config.bnox.pins;
  natsCli = pkgs.natscli;
  images = import ./images.nix { inherit lib pkgs config; };
  natsRoot = config.bnox.nats.root;
  natsSeed = name: "/var/lib/bnox/nats/bnox-deploy-${name}.seed";
  system = pkgs.stdenv.hostPlatform.system;
  stateDir = "/var/lib/bnox/pins";
  hostRepo = "/srv/bnox-host.git";

  pinnedThings = lib.mapAttrsToList (n: t: t // { name = n; }) (
    lib.filterAttrs (_: t: t.enable && t.pin != null) config.bnox.things
  );

  withComps = map (
    thing:
    thing
    // {
      compNames = builtins.attrNames (
        lib.filterAttrs (
          _: c: c.enable && c.runtime == "container" && c.shape != "static-site"
        ) thing.components
      );
    }
  ) pinnedThings;

  # v0.6.0 (D038): a thing's package artifacts are built at its pinned
  # commit too, kept as gc roots its host-install units run from
  withPkgs = map (
    t:
    t
    // {
      # { root = the gc root's name (the artifact's, or "checks"); output = the flake package }
      pkgs' =
        lib.mapAttrsToList (n: a: { root = n; output = a.package; }) (lib.filterAttrs (_: a: a.package != null) t.artifacts)
        ++ lib.optional (t.checks != null) { root = "checks"; output = t.checks.package; };
      pkgUnits = lib.mapAttrsToList (cn: _: "${t.name}-${cn}") (
        lib.filterAttrs (_: c: c.enable && c.runtime == "host-install" && !c.separate && c.package != null) t.components
      );
    }
  ) withComps;
  buildable = builtins.filter (t: t.compNames != [ ] || t."pkgs'" != [ ]) withPkgs;
  buildableNames = map (t: t.name) buildable;

  gitIn = name: "${pkgs.git}/bin/git -c safe.directory='*' -C /srv/${name}";

  buildService =
    thing:
    let
      name = thing.name;
      dirPrefix = if thing.pin.dir == "." then "" else "${thing.pin.dir}/";
      guarded = lib.unique (
        [ ".bnox" ]
        ++ map (a: a.path) (builtins.filter (a: a.path != null) (builtins.attrValues thing.artifacts))
        ++ thing.manifestInputs
      );
      buildLoop = images.buildLoop {
        inherit name;
        comps = thing.compNames;
        ref = comp: "git+file:///srv/${name}?ref=refs/tags/$tag&rev=$rev#images.${system}.${comp}";
        rev = "$rev";
      };
      restartLoop = images.restartLoop name thing.compNames;
      rootfulRefs = images.rootfulRefs name thing.compNames;
      # v0.11.0 (D109 F4, F5): its facet files, read at the deploy
      facets = config.bnox.facets.computed.filesOf name;
      fc = config.bnox.facets.computed;
      B = config.bnox.nats.contractsBucket;
      nk = "NATS_NKEY=/var/lib/bnox/nats/ops.seed ${natsCli}/bin/nats --inbox-prefix ${natsRoot}.inbox.ops";
    in
    lib.nameValuePair "${name}-build" {
      description = "bnox: build and restart the pinned thing ${name}";
      after = [ "network.target" ];
      path = [
        pkgs.git
        pkgs.nix
        pkgs.podman
        natsCli
        pkgs.systemd
        pkgs.gawk
        pkgs.coreutils
        pkgs.diffutils
        pkgs.gnutar
      ];
      # v0.6.4: root's build never writes in the thing's home (its HOME stays
      # root's; its cache is its own, /var/cache/bnox/build/<name>)
      environment.XDG_CACHE_HOME = images.cacheDir name;
      # builds and fetches go through the Nix daemon: its builders (nixbld)
      # reach out under the lockdown's rules, not this unit's loopback-only
      # filter (bnox_id's first deploy on bghubtest; bnox-bg G102, D243)
      environment.NIX_REMOTE = "daemon";
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        Group = "root";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        CacheDirectory = images.cacheSub name;
        ReadWritePaths = "/srv/${name} -/var/lib/bnox/images -/var/lib/bnox/packages ${stateDir} /var/lib/containers /nix/var/nix /nix/var/log/nix /run/lock /run/libpod /run/containers /var/cache/containers";
        IPAddressDeny = "any";
        IPAddressAllow = "127.0.0.0/8 ::1";
      };
      script = ''
        set -uo pipefail
        # deploy events in the host space (bnox D008): actor bnox-deploy-${name}
        ev() { # what json
          [ -r ${natsSeed name} ] || return 0
          NATS_NKEY=${natsSeed name} ${natsCli}/bin/nats pub "${natsRoot}.event.bnox-deploy-${name}.-.host.deploy.${name}.$1" "$2"
        }
        fail() {
          echo "bnox: ${name}: $1" >&2
          ev failed "{\"thing\":\"${name}\",\"reason\":\"$1\"}" >/dev/null 2>&1 || true
          exit 1
        }
        want=${stateDir}/wanted/${name}
        [ -s "$want" ] || fail "no wanted release in $want (deploy with bnox-deploy)"
        read -r tag rev < "$want"
        case "$rev" in *[!0-9a-f]*|"") fail "bad rev '$rev'";; esac
        [ "''${#rev}" -eq 40 ] || fail "bad rev '$rev'"
        ${gitIn name} cat-file -e "$rev^{commit}" 2>/dev/null || fail "commit $rev is not in /srv/${name} (bnox-deploy pushes it)"
        tagged=$(${gitIn name} rev-parse -q --verify "refs/tags/$tag^{commit}") || fail "tag $tag is not in /srv/${name}"
        [ "$tagged" = "$rev" ] || fail "tag $tag is $tagged in /srv/${name}, the pins file says $rev"

        # D631, D046: the commit's manifest, its path artifacts and the files
        # the manifest reads must be those this host was built with
        tmp=$(mktemp -d)
        for p in ${lib.concatMapStringsSep " " lib.escapeShellArg guarded}; do
          ${gitIn name} archive "$rev" "${dirPrefix}$p" 2>/dev/null | tar -x -C "$tmp" 2>/dev/null || fail "cannot read $p at $rev"
          if ! diff -r "${thing.source}/$p" "$tmp/${dirPrefix}$p" >/dev/null 2>&1; then
            fail "$p at $tag differs from the one this host was built with: rebuild the host first"
          fi
        done
        rm -rf "$tmp"
        ${lib.optionalString (facets != [ ]) ''
        # v0.11.0 (D109 F4, F5): the release's facet files, checked with
        # the published ones (and those that depend on them) before anything
        # is built; published once the release is up
        fdir=$(mktemp -d) fnew=$(mktemp -d)
        for k in $(${nk} kv ls ${B} 2>/dev/null | grep -E '${fc.keyRe}' || true); do
          ${nk} kv get ${B} "$k" --raw >"$fdir/$k" 2>/dev/null || fail "cannot read the published facet $k"
        done
        changed=""
        ${lib.concatMapStringsSep "\n" (f: ''
        ${gitIn name} show "$rev:${dirPrefix}${f.path}" >"$fnew/${f.facet}" 2>/dev/null || fail "cannot read ${f.path} at $tag (facet ${f.facet})"
        ${lib.concatMapStringsSep "\n" (k: ''cp "$fnew/${f.facet}" "$fdir/${k}"; changed="$changed,${k}"'') f.keys}'') facets}
        # v0.11.1 (DPA4): the first problem goes into the refusal itself, so
        # the deployer's output names it
        if ! fout=$(${fc.bin} check -plan ${fc.planFile} -dir "$fdir" -changed "''${changed#,}" 2>&1); then
          printf '%s\n' "$fout" >&2
          first=$(printf '%s\n' "$fout" | grep -v '^bnox-facet: notice:' | awk '/^bnox-facet: /{n++} n==1' | sed 's/^bnox-facet: //' | tr '\n"' " '" | sed 's/ *$//')
          rm -rf "$fdir" "$fnew"
          msg="its facets are refused at $tag: $first (bnox D109; the lines above give every problem)"
          echo "bnox: ${name}: $msg" >&2
          # the event's reason as JSON: the problem may hold backslashes
          ev failed "{\"thing\":\"${name}\",\"reason\":\"$(printf '%s' "$msg" | sed 's/\\/\\\\/g')\"}" >/dev/null 2>&1 || true
          exit 1
        fi
        ''}

        ev synced "{\"thing\":\"${name}\",\"sha\":\"$rev\",\"tag\":\"$tag\"}" >/dev/null 2>&1 || true
        ${buildLoop}
        ${lib.concatMapStrings (p: ''
          mkdir -p /var/lib/bnox/packages/${name} && chmod 0755 /var/lib/bnox/packages/${name} || fail "mkdir packages failed"
          ${pkgs.nix}/bin/nix build --out-link "/var/lib/bnox/packages/${name}/${p.root}-$rev" \
            "git+file:///srv/${name}?ref=refs/tags/$tag&rev=$rev#packages.${system}.${p.output}" || fail "nix build package ${p.output} failed"
          ln -sfn "${p.root}-$rev" "/var/lib/bnox/packages/${name}/${p.root}.current" || fail "link package ${p.root} failed"
        '') thing."pkgs'"}
        ev built "{\"thing\":\"${name}\",\"sha\":\"$rev\",\"tag\":\"$tag\"}" >/dev/null 2>&1 || true
        ${lib.optionalString (rootfulRefs != [ ]) ''
        # the rootful images' tar set, beside the rootless links (v0.6.4: no
        # longer in the thing's home)
        imgdir=${images.linkDir name}
        mkdir -p "$imgdir" && chmod 0755 "$imgdir" || fail "mkdir $imgdir failed"
        tarpath="$imgdir/$rev.tar"
        rm -f "$tarpath"
        ${pkgs.podman}/bin/podman save -o "$tarpath" ${lib.concatStringsSep " " rootfulRefs} || fail "podman save failed"
        ''}
        ${if thing.stopped then "echo \"bnox: ${name} is kept stopped: not restarted\"" else restartLoop + lib.concatMapStrings (u: ''
          systemctl restart "${u}" || fail "restart ${u} failed"
        '') thing.pkgUnits}
        echo "$tag $rev" > ${stateDir}/deployed/${name}
        ${lib.optionalString (facets != [ ]) ''
        # v0.11.0 (D109 F4): published, and kept for bnox-nats-facets, which
        # publishes this copy at a later switch while this release stays
        mkdir -p ${stateDir}/facets/${name}
        fpub=0
        ${lib.concatMapStringsSep "\n" (f: ''
        cp "$fnew/${f.facet}" ${stateDir}/facets/${name}/${f.facet}.json && echo "$rev" > ${stateDir}/facets/${name}/${f.facet}.json.rev
        ${lib.concatMapStringsSep "\n" (k: ''${nk} kv put ${B} ${k} <"$fnew/${f.facet}" >/dev/null || { echo "bnox: ${name}: could not publish ${k}" >&2; fpub=1; }'') f.keys}'') facets}
        rm -rf "$fdir" "$fnew"
        [ "$fpub" = 0 ] || fail "deployed, but a facet could not be published"
        ''}
        ${lib.optionalString (thing.hardening.network.nats && thing.space != null && thing.installOf == null) ''
          # the deployed release's tag and commit in <thing>.version (bghubtest,
          # bnox_id's code-only redeploy). Its contract number can't have
          # changed without a rebuild (D046's guard), so it is the built one.
          NATS_NKEY=/var/lib/bnox/nats/ops.seed ${natsCli}/bin/nats --inbox-prefix ${natsRoot}.inbox.ops \
            kv put ${config.bnox.nats.contractsBucket} ${name}.version \
            "{\"contract\":${if thing.contract == null then "null" else toString thing.contract},\"tag\":\"$tag\",\"rev\":\"$rev\"}" >/dev/null \
            || echo "bnox: ${name}: could not publish its version (its tag and rev stay those of the build)" >&2
        ''}${lib.optionalString (thing.hardening.network.nats && thing.space != null && thing.installOf != null) ''
          # v0.11.1 (LQ3I, D135): a further install's tag and commit go where
          # the space unit puts them, <thing>.org.<org>.version for each org
          # it serves (D080 point 4); the contract number is the built one
          ${lib.concatMapStringsSep "\n" (o: ''
          ${nk} kv put ${B} ${thing.installOf}.org.${o}.version \
            "{\"contract\":${if thing.contract == null then "null" else toString thing.contract},\"tag\":\"$tag\",\"rev\":\"$rev\"}" >/dev/null \
            || echo "bnox: ${name}: could not publish ${thing.installOf}.org.${o}.version (its tag and rev stay those of the build)" >&2'') thing.orgs}
        ''}
        ev deployed "{\"thing\":\"${name}\",\"sha\":\"$rev\",\"tag\":\"$tag\"}" >/dev/null 2>&1 || true
      '';
    };

  pinsService = {
    description = "bnox: deploy the pinned things a host-repo commit names";
    path = [
      pkgs.git
      pkgs.jq
      pkgs.coreutils
      pkgs.systemd
    ];
    serviceConfig = {
      Type = "oneshot";
      User = "root";
      Group = "root";
    };
    script = ''
      set -uo pipefail
      shopt -s nullglob
      known=" ${lib.concatStringsSep " " buildableNames} "
      for req in ${stateDir}/requests/*; do
        rev=$(tr -dc '0-9a-f' < "$req" | head -c 40)
        rm -f "$req"
        [ "''${#rev}" -eq 40 ] || continue
        out=${stateDir}/status/$rev
        log() { echo "$*" | tee -a "$out.part"; }
        : > "$out.part"
        log "host repo $rev"
        pins=$(${pkgs.git}/bin/git -c safe.directory='*' -C ${hostRepo} show "$rev:${toString cfg.repoPath}" 2>&1) || {
          log "FAIL cannot read ${toString cfg.repoPath} at $rev: $pins"; mv "$out.part" "$out"; continue; }
        result=ok
        for name in $(echo "$pins" | jq -r '.things | keys[]'); do
          tag=$(echo "$pins" | jq -r --arg n "$name" '.things[$n].tag')
          prev=$(cat ${stateDir}/deployed/$name 2>/dev/null || true)
          if [ "$prev" = "$tag $(echo "$pins" | jq -r --arg n "$name" '.things[$n].rev')" ]; then
            log "$name $tag: unchanged"
            # v0.11.2 (CHHA): a build refused earlier stays failed when the
            # pins go back to the release already deployed; that release is
            # the wanted one, so the failed state is cleared
            if systemctl is-failed --quiet "$name-build.service" 2>/dev/null; then
              systemctl reset-failed "$name-build.service" 2>/dev/null && log "$name: cleared $name-build's failed state (an earlier deploy of it failed; the deployed release is the wanted one)"
            fi
            continue
          fi
          case "$known" in
            *" $name "*) ;;
            *) log "$name $tag: SKIP — nothing to build for it in this host's build (rebuild the host first)"; result=fail; continue;;
          esac
          echo "$pins" | jq -r --arg n "$name" '.things[$n] | "\(.tag) \(.rev)"' > ${stateDir}/wanted/$name
          if systemctl start "$name-build.service"; then
            log "$name $tag: deployed"
          else
            log "$name $tag: FAIL — journalctl -u $name-build"
            # v0.11.1 (DPA4): the build's own last lines in its last run, not
            # systemd's (exit status, CPU time) that follow them
            inv=$(systemctl show -p InvocationID --value "$name-build.service" 2>/dev/null || true)
            journalctl _SYSTEMD_UNIT="$name-build.service" ''${inv:+_SYSTEMD_INVOCATION_ID="$inv"} -n 5 --no-pager -o cat 2>/dev/null | sed 's/^/    /' | tee -a "$out.part" >/dev/null
            result=fail
          fi
        done
        log "result: $result"
        mv "$out.part" "$out"
      done
    '';
  };

  # v0.6.4: up to v0.6.3 the build unit (root) kept its cache in
  # /var/lib/<thing>/.cache and made /var/lib/<thing>/images, in the
  # thing's own home; a host-install agent then could not write its
  # ~/.cache (bghubtest, bnox-bg S081). Once, and harmlessly after: root's
  # nix cache there is removed and a root-owned ~/.cache given back to the
  # thing; a root-owned ~/images holding only the rootful tar set has the
  # tars moved to /var/lib/bnox/images/<thing> and is removed (anything
  # else in it is left, with a message); the old rootless build cache in
  # /var/lib/bnox/images/<thing>/.cache goes too.
  homeFixupText = ''
    set -u
    for name in ${lib.concatStringsSep " " buildableNames}; do
      home=/var/lib/$name
      c=$home/.cache
      if [ -d "$c/nix" ] && [ ! -L "$c/nix" ] && [ "$(stat -c %u "$c/nix")" = 0 ]; then
        rm -rf -- "$c/nix" && echo "bnox: $c/nix (the build's, root's) removed"
      fi
      if [ -d "$c" ] && [ ! -L "$c" ] && [ "$(stat -c %u "$c")" = 0 ]; then
        find "$c" -xdev -uid 0 -exec chown -h "$name:$name" {} + && chmod 0700 "$c" \
          && echo "bnox: $c given back to $name"
      fi
      i=$home/images
      if [ -d "$i" ] && [ ! -L "$i" ] && [ "$(stat -c %u "$i")" = 0 ]; then
        if [ -n "$(find "$i" -mindepth 1 \( ! -type f -o ! -name '*.tar' \) -print -quit)" ]; then
          echo "bnox: $i is root's but holds more than bnox's tar set: left as it is" >&2
        else
          mkdir -p /var/lib/bnox/images/$name && chmod 0755 /var/lib/bnox/images/$name
          find "$i" -mindepth 1 -maxdepth 1 -type f -name '*.tar' -exec mv -n -t /var/lib/bnox/images/$name {} +
          rm -f -- "$i"/*.tar
          rmdir -- "$i" && echo "bnox: $i (the build's, root's) removed; its tars are in /var/lib/bnox/images/$name"
        fi
      fi
      rm -rf -- /var/lib/bnox/images/$name/.cache
    done
    exit 0
  '';

  requestCmd = pkgs.writeShellApplication {
    name = "bnox-deploy-request";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      rev="''${1:-}"
      case "$rev" in *[!0-9a-f]*|"") echo "usage: bnox-deploy-request <host-repo commit, 40 hex>" >&2; exit 2;; esac
      [ "''${#rev}" -eq 40 ] || { echo "bnox-deploy-request: need the full 40-hex commit" >&2; exit 2; }
      rm -f "${stateDir}/status/$rev"
      echo "$rev" > "${stateDir}/requests/$(date +%s%N)-$rev"
      for i in $(seq 1 1800); do
        if [ -f "${stateDir}/status/$rev" ]; then
          cat "${stateDir}/status/$rev"
          grep -q '^result: ok$' "${stateDir}/status/$rev"
          exit $?
        fi
        # a line a minute, so the deployer's session is never idle (b-za/bnox#9)
        [ $((i % 60)) -ne 0 ] || echo "bnox-deploy-request: waiting, $((i / 60)) min"
        sleep 1
      done
      echo "bnox-deploy-request: no result after 30 minutes; see journalctl -u bnox-pins" >&2
      exit 1
    '';
  };
in
{
  config = lib.mkIf (cfg.file != null) {
    users.groups.bnox-deploy = { };
    users.users = lib.genAttrs cfg.deployers (_: { extraGroups = [ "bnox-deploy" ]; });

    environment.systemPackages = [ requestCmd ];

    # deployers push into root-owned shared repos: git (receive-pack, as the
    # deployer) refuses them as "dubious ownership" without this
    environment.etc."gitconfig".text = lib.mkAfter (
      "[safe]\n\tdirectory = ${hostRepo}\n"
      + lib.concatMapStrings (t: "\tdirectory = /srv/${t.name}\n") buildable
    );

    systemd.tmpfiles.rules = [
      "d ${stateDir} 0755 root root - -"
      "d /var/lib/bnox/packages 0755 root root - -"
      "d ${stateDir}/requests 1770 root bnox-deploy - -"
      "d ${stateDir}/status 0755 root root - -"
      "d ${stateDir}/wanted 0755 root root - -"
      "d ${stateDir}/deployed 0755 root root - -"
    ]
    # the build's image links and rootful tar sets (v0.6.4: every build may
    # write there); container.nix makes it already when a unit is rootless
    ++ lib.optional (!(lib.any (c: c.rootless) config.bnox.containers.computed)) "d /var/lib/bnox/images 0755 root root -";

    # the bare repos deployers push into: the host repo, and each pinned
    # thing's /srv/<name> unless one exists already
    systemd.services = {
    bnox-pins-repos = {
      description = "bnox: create the repos pinned deploys push into";
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.git pkgs.coreutils ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        for repo in ${hostRepo} ${lib.concatMapStringsSep " " (t: "/srv/${t.name}") buildable}; do
          if [ ! -e "$repo" ]; then
            git init -q --bare --shared=group "$repo"
            chgrp -R bnox-deploy "$repo"
            chmod -R g+rwX "$repo"
            find "$repo" -type d -exec chmod g+s {} +
          fi
        done
        # a deploy may go back to an older host-repo commit (a rollback):
        # the deploy ref moves both ways (--shared turns this on)
        git -c safe.directory='*' -C ${hostRepo} config receive.denyNonFastForwards false
      '';
    };
    bnox-pins = pinsService;
    bnox-pins-home-fixup = lib.mkIf (buildable != [ ]) {
      description = "bnox: give the things' homes back from root's builds (v0.6.4)";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" "systemd-tmpfiles-setup.service" ];
      path = [ pkgs.coreutils pkgs.findutils ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = homeFixupText;
    };
    } // builtins.listToAttrs (map buildService buildable);

    systemd.paths.bnox-pins = {
      wantedBy = [ "multi-user.target" ];
      pathConfig = {
        PathExistsGlob = "${stateDir}/requests/*";
        MakeDirectory = true;
      };
    };
  };
}
