# v0.11.0 — facets (bnox D106, D108, D109; spec 5KJN; job J024).
#
# A facet is a section of a thing's manifest that another thing, its
# hosting thing, defines. bnox checks it and publishes it per org without
# knowing what it means.
#
#   hosting thing: ships its facet's description as the artifact
#     facet-<name> (a JSON file), and the JSON Schema the description's
#     file_schema names, beside it (D109 F1)
#   using thing:   facets.<name> = { manifest = "<path>"; optional = bool; }
#     in .bnox/thing.nix; the file is JSON, outside .bnox/ (D109 F1, F2)
#   keys:          <thing>.facet.<name> for the default install,
#     <thing>.org.<org>.facet.<name> for a further one (D109 F3)
#   checks:        shape against the schema, references to the thing itself
#     (D108, F6), references to other things per org, and from the
#     dependents' side (F5)
#
# At a rebuild: the build runs each facet's shape and self check (a failing
# one fails the build), and bnox-nats-facets, after the space units, checks
# every facet together and publishes them, or publishes nothing. At a deploy
# (modules/deployment/pinned.nix): a facet file is read from the tagged
# commit, checked against what is published, and published once the
# release is up (F4). Facet files are not under D046's guard.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg = config.bnox.nats;
  c = cfg.computed;
  B = cfg.contractsBucket;
  hardening = import ../things/hardening.nix { inherit lib; };
  natsOn = config.services.nats.enable && config.services.nats.jetstream;

  bnoxFacet = pkgs.buildGoModule {
    pname = "bnox-facet";
    version = "0.11.0";
    src = ../../pkgs/bnox-facet;
    vendorHash = "sha256-0Nkz66ahGO/kChkCc/e63mkx6EhzMNFKji1uq00Y1fY=";
  };

  enabled = lib.mapAttrsToList (n: t: t // { name = n; }) (lib.filterAttrs (_: t: t.enable) config.bnox.things);
  cellOf = t: if t.installOf != null then t.installOf else t.name;
  norm = p: lib.removePrefix "./" p;

  # ---- hosting things -------------------------------------------------------
  facetArtifacts = t: lib.filterAttrs (a: v: lib.hasPrefix "facet-" a && v.path != null) t.artifacts;
  defaults = builtins.filter (t: t.installOf == null) enabled;
  hostedNames = lib.unique (lib.concatMap (t: map (lib.removePrefix "facet-") (builtins.attrNames (facetArtifacts t))) defaults);
  hostsOf = n: builtins.filter (t: facetArtifacts t ? "facet-${n}") defaults;
  hostedAll = lib.genAttrs hostedNames (
    n:
    let
      h = builtins.head (hostsOf n);
      desc = "${h.source}/${norm h.artifacts."facet-${n}".path}";
      d = if builtins.pathExists desc then builtins.fromJSON (builtins.readFile desc) else null;
      schema = if d != null && builtins.isString (d.file_schema or null) then "${dirOf desc}/${d.file_schema}" else null;
    in
    {
      host = h.name;
      description = desc;
      inherit schema;
      problem =
        if builtins.length (hostsOf n) > 1 then "is hosted by more than one thing: ${lib.concatMapStringsSep ", " (t: t.name) (hostsOf n)}"
        else if d == null then "${h.name}'s artifact facet-${n} (${h.artifacts."facet-${n}".path}) is not in its pinned commit"
        else if (d.facet or null) != n then "${h.name}'s description names facet ${builtins.toJSON (d.facet or null)}, not ${n}"
        else if schema == null then "${h.name}'s description names no file_schema"
        else if !(builtins.pathExists schema) then "${h.name}'s description names file_schema ${d.file_schema}, which is not beside it"
        else null;
    }
  );
  hosted = lib.filterAttrs (_: h: h.problem == null) hostedAll;

  # ---- using things ---------------------------------------------------------
  users = lib.concatMap (t: lib.mapAttrsToList (n: f: { inherit t n; f = f // { manifest = norm f.manifest; }; }) t.facets) enabled;
  isHosted = n: hostedAll ? ${n};
  used = builtins.filter (u: isHosted u.n) users;
  skipped = builtins.filter (u: !(isHosted u.n) && u.f.optional) users;
  refused = builtins.filter (u: !(isHosted u.n) && !u.f.optional) users;

  pathProblem =
    u:
    let
      p = u.f.manifest;
      artifactPaths = map norm (builtins.filter (x: x != null) (map (a: a.path) (builtins.attrValues u.t.artifacts)));
    in
    if lib.hasPrefix "/" p || builtins.elem ".." (lib.splitString "/" p) then "must be a path inside the thing's repo"
    else if p == ".bnox" || lib.hasPrefix ".bnox/" p then "is under .bnox/, which a deploy without a rebuild may not change (D046); put it outside .bnox/"
    else if builtins.elem p (map norm u.t.manifestInputs) then "is one of the manifest's manifestInputs; a facet file is read at a deploy, not by the manifest"
    else if builtins.elem p artifactPaths then "is also an artifact's path"
    else if !(builtins.pathExists "${u.t.source}/${p}") then "is not in the pinned commit"
    else null;

  errors =
    lib.mapAttrsToList (n: h: "bnox: facet ${n} ${h.problem} (bnox D109)") (lib.filterAttrs (_: h: h.problem != null) hostedAll)
    ++ map (u: "bnox: ${u.t.name} uses facet ${u.n}, but no thing on this host hosts it (no artifact facet-${u.n}); mark it optional to skip it (bnox D108)") refused
    ++ lib.concatMap (u: let p = pathProblem u; in lib.optional (p != null) "bnox: ${u.t.name}'s facet ${u.n}: ${u.f.manifest} ${p} (bnox D109)") used
    ++ lib.optional (used != [ ] && !natsOn) "bnox: facets are published in the contracts bucket, which needs the broker (services.nats with JetStream); used by ${lib.concatMapStringsSep ", " (u: u.t.name) used}";
  notices = map (u: "bnox: ${u.t.name}'s optional facet ${u.n} is skipped: no thing on this host hosts it (bnox D108)") skipped;

  # ---- the plan -------------------------------------------------------------
  selfOf =
    t:
    let
      sp = if t.space == null then { } else t.space;
    in
    {
      streams = lib.concatLists (lib.mapAttrsToList (kind: splits: map (s: "${kind}.${s}") (builtins.attrNames splits)) (sp.splits or { }));
      buckets = builtins.attrNames (sp.buckets or { });
      state = lib.unique (builtins.attrNames t.state ++ lib.concatMap (cp: builtins.attrNames cp.state) (builtins.attrValues t.components));
    };
  usedOk = builtins.filter (u: hosted ? ${u.n} && pathProblem u == null) used;
  installNames = lib.unique (map (u: u.t.name) usedOk);
  thingOf = n: lib.findFirst (t: t.name == n) null enabled;
  keysOf = t: n: if t.installOf == null then [ "${t.name}.facet.${n}" ] else map (o: "${t.installOf}.org.${o}.facet.${n}") t.orgs;
  plan = {
    facets = lib.mapAttrs (_: h: { inherit (h) host description schema; }) hosted;
    installs = lib.genAttrs installNames (
      i:
      let
        t = thingOf i;
      in
      {
        thing = cellOf t;
        default = t.installOf == null;
        orgs = if t.installOf == null then c.servedOrgs t.name else t.orgs;
        self = selfOf t;
        facets = map (u: u.n) (builtins.filter (u: u.t.name == i) usedOk);
      }
    );
  };
  planFile = pkgs.writeText "bnox-facets-plan.json" (builtins.toJSON plan);

  # every facet file of this build: { install; facet; path; src; keys }
  files = map (u: {
    install = u.t.name;
    facet = u.n;
    path = u.f.manifest;
    src = "${u.t.source}/${u.f.manifest}";
    keys = keysOf u.t u.n;
  }) usedOk;
  filesOf = i: builtins.filter (f: f.install == i) files;

  # at a rebuild: shape and self references, which need nothing live
  shapeCheck =
    f:
    pkgs.runCommand "bnox-facet-${f.install}-${f.facet}" { } ''
      if ! ${bnoxFacet}/bin/bnox-facet shape -plan ${planFile} -install ${f.install} -facet ${f.facet} -file ${f.src} >$out; then
        cat $out >&2; exit 1
      fi
    '';

  # the keys bnox writes: <thing>.facet.<name>, <thing>.org.<org>.facet.<name>
  keyRe = "^[^.]+\\.(org\\.[^.]+\\.)?facet\\.[^.]+$";

  unitScript = ''
    set -uo pipefail
    n() { nats --inbox-prefix ${c.opsInbox} "$@"; }
    d=$(mktemp -d)
    trap 'rm -rf "$d"' EXIT
    # a release deployed since the build published its own facet file; it
    # stays the one published (/var/lib/bnox/pins/facets, written at a deploy)
    pick() { # install facet build-file
      kept=/var/lib/bnox/pins/facets/$1/$2.json
      dep=$(cut -d' ' -f2 "/var/lib/bnox/pins/deployed/$1" 2>/dev/null || true)
      if [ -n "$dep" ] && [ -s "$kept" ] && [ "$(cat "$kept.rev" 2>/dev/null)" = "$dep" ]; then
        echo "$kept"
      else
        echo "$3"
      fi
    }
    ${lib.concatMapStringsSep "\n" (f: ''
      f=$(pick ${f.install} ${f.facet} ${f.src})
      ${lib.concatMapStringsSep "\n" (k: "cp \"$f\" \"$d/${k}\"") f.keys}'') files}
    ${lib.optionalString (files != [ ]) ''
      if ! ${bnoxFacet}/bin/bnox-facet check -plan ${planFile} -dir "$d"; then
        echo "bnox: the facets above are refused; no facet published or deleted (bnox D109)" >&2
        exit 1
      fi
    ''}
    rc=0
    for k in $(ls "$d"); do
      n kv put ${B} "$k" <"$d/$k" >/dev/null || { echo "could not publish $k" >&2; rc=1; }
    done
    keep=" $(ls "$d" | tr '\n' ' ') "
    for k in $(n kv ls ${B} 2>/dev/null | grep -E '${keyRe}' || true); do
      case "$keep" in *" $k "*) ;; *) n kv del ${B} "$k" --force >/dev/null && echo "deleted $k";; esac
    done
    exit $rc
  '';
in
{
  options.bnox.facets.computed = lib.mkOption {
    type = lib.types.attrsOf lib.types.anything;
    readOnly = true;
    internal = true;
    description = "Facets: the plan, the checker and each install's facet files (bnox D109).";
  };

  config = lib.mkMerge [
    {
      bnox.facets.computed = {
        inherit plan files errors notices keyRe;
        planFile = planFile;
        bin = "${bnoxFacet}/bin/bnox-facet";
        inherit filesOf;
        shapeChecks = map shapeCheck files;
      };
      assertions = map (m: { assertion = false; message = m; }) errors;
      warnings = notices;
    }
    (lib.mkIf natsOn {
      systemd.services.bnox-nats-facets = {
        description = "bnox: check and publish the things' facets (bnox D109)";
        wantedBy = [ "multi-user.target" ];
        after = [ "nats.service" ] ++ map (o: "bnox-nats-space-${o}.service") (builtins.attrNames c.owners);
        requires = [ "nats.service" "bnox-nats-space-host.service" ];
        wants = map (o: "bnox-nats-space-${o}.service") (builtins.attrNames c.owners);
        partOf = [ "nats.service" ];
        restartTriggers = [ planFile ] ++ map (f: f.src) files ++ map shapeCheck files;
        environment.NATS_NKEY = "/var/lib/bnox/nats/ops.seed";
        path = [ pkgs.natscli pkgs.coreutils pkgs.gnugrep ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        }
        // (hardening.bundle {
          writablePaths = [ ];
          ipAddressAllow = [ "127.0.0.1" ];
        });
        script = unitScript;
      };
    })
  ];
}
