# v0.5.0 — inbound routes (bnox D009 point 5, bnox-bg D639 point 6, choice 4).
#
# A component declares the routes it serves (path prefixes) and the most
# exposure it accepts, in its .bnox file:
#   routes = [ "/google/cb" ];  exposure = "public";   # local | tailnet | public
# (it also names its ingressPort, on loopback). The host grants routes:
#   bnox.inbound.grants = [ {
#     thing = "google_auth"; component = "google_auth";
#     routes = [ "/google/cb" ];        # null: every route it declares
#     host = "bghub.example.com";
#     level = "public";                 # no more than the component accepts
#     sources = [ "203.0.113.0/24" ];   # optional: narrows who may connect
#   } ];
# bnox writes one Caddy site per hostname: each route (longest prefix first)
# proxies to the component's loopback port, behind a remote-address guard for
# its level (local: loopback; tailnet: loopback and the tailnet's ranges;
# public: anyone) and its sources. A path no route serves answers 404.
# Certificates: ACME when a hostname has a public route, Caddy's own
# otherwise (or as the grant's `tls` says). Login stays the application's.
{ lib, config, ... }:
let
  cfg = config.bnox.inbound;

  rank = {
    local = 0;
    tailnet = 1;
    public = 2;
  };

  loopback = [ "127.0.0.1/8" "::1" ];

  compOf = g: ((config.bnox.things.${g.thing} or { components = { }; }).components.${g.component} or null);

  # one entry per granted (host, route)
  entries = lib.concatMap (
    g:
    let
      c = compOf g;
      routes = if g.routes == null then (if c == null then [ ] else c.routes) else g.routes;
    in
    map (
      r:
      g
      // {
        route = r;
        port = if c == null then null else c.ingressPort;
        # v0.6.0 (D020): a static site serves its artifact from the pinned commit
        siteRoot =
          let
            t = config.bnox.things.${g.thing};
          in
          if c == null || c.shape != "static-site" || c.site == null || !(t.artifacts ? ${c.site}) || t.artifacts.${c.site}.path == null then
            null
          else
            "${t.source}/${t.artifacts.${c.site}.path}";
      }
    ) routes
  ) cfg.grants;

  hosts = lib.unique (map (e: e.host) entries);
  entriesOf = h: builtins.filter (e: e.host == h) entries;

  rangesOf = level: if level == "local" then loopback else if level == "tailnet" then loopback ++ cfg.tailnetRanges else [ ];

  tlsOf =
    h:
    let
      es = entriesOf h;
      asked = lib.unique (builtins.filter (t: t != null) (map (e: e.tls) es));
    in
    if asked != [ ] then builtins.head asked
    else if lib.any (e: e.level == "public") es then "acme"
    else "internal";

  routeBlock =
    i: e:
    let
      ranges = rangesOf e.level;
      matcher = if e.route == "/" then "" else "@r${toString i}";
      guard =
        lib.optionalString (ranges != [ ]) ''
          @r${toString i}_level not remote_ip ${lib.concatStringsSep " " ranges}
          respond @r${toString i}_level 403
        ''
        + lib.optionalString (e.sources != [ ]) ''
          @r${toString i}_sources not remote_ip ${lib.concatStringsSep " " e.sources}
          respond @r${toString i}_sources 403
        '';
    in
    lib.optionalString (e.route != "/") ''
      @r${toString i} path ${e.route} ${lib.removeSuffix "/" e.route}/*
    ''
    + ''
      handle ${matcher} {
      ${guard}  ${if e.siteRoot != null then "root * ${e.siteRoot}
  file_server" else "reverse_proxy 127.0.0.1:${toString e.port}"}
      }
    '';

  siteConfig =
    h:
    let
      # longest prefix first; "/" last
      es = lib.sort (a: b: lib.stringLength a.route > lib.stringLength b.route) (entriesOf h);
      hasRoot = lib.any (e: e.route == "/") es;
    in
    lib.optionalString (tlsOf h == "internal") "tls internal\n"
    + lib.concatImapStrings routeBlock es
    + lib.optionalString (!hasRoot) ''
      handle {
        respond 404
      }
    '';

  errors =
    lib.concatMap (
      g:
      let
        c = compOf g;
        name = "${g.thing}.${g.component}";
      in
      if c == null || !(config.bnox.things.${g.thing}.enable) then
        [ "bnox.inbound: ${name} is no enabled component" ]
      else
        lib.optional (c.ingressPort == null && c.shape != "static-site") "bnox.inbound: ${name} has no ingressPort"
        ++ lib.optional (c.routes == [ ]) "bnox.inbound: ${name} declares no routes"
        ++ map (r: "bnox.inbound: ${name} does not declare the route ${r}") (
          builtins.filter (r: !(builtins.elem r c.routes)) (if g.routes == null then [ ] else g.routes)
        )
        ++ lib.optional (rank.${g.level} > rank.${c.exposure})
          "bnox.inbound: ${name} accepts at most ${c.exposure}, the host grants ${g.level}"
    ) cfg.grants
    ++ map (d: "bnox.inbound: ${d} is granted twice") (
      let keys = map (e: "${e.host}${e.route}") entries; in lib.unique (builtins.filter (k: lib.count (x: x == k) keys > 1) keys)
    )
    ++ map (r: "bnox.inbound: the route \"${r}\" must start with \"/\"") (
      builtins.filter (r: !(lib.hasPrefix "/" r)) (map (e: e.route) entries)
    );
in
{
  options.bnox.inbound = {
    grants = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule {
        options = {
          thing = lib.mkOption { type = lib.types.str; };
          component = lib.mkOption { type = lib.types.str; };
          routes = lib.mkOption { type = lib.types.nullOr (lib.types.listOf lib.types.str); default = null; };
          host = lib.mkOption { type = lib.types.str; };
          level = lib.mkOption { type = lib.types.enum [ "local" "tailnet" "public" ]; };
          sources = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
          tls = lib.mkOption { type = lib.types.nullOr (lib.types.enum [ "acme" "internal" ]); default = null; };
        };
      });
      default = [ ];
      description = "Inbound routes the host grants (bnox D009 point 5).";
    };
    tailnetRanges = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "100.64.0.0/10" "fd7a:115c:a1e0::/48" ];
      description = "The addresses a tailnet route admits (Tailscale's by default).";
    };
    # v0.6.0 (D024): each component's granted addresses, for its environment
    addresses = lib.mkOption {
      type = lib.types.anything;
      internal = true;
      readOnly = true;
      default = lib.mapAttrs (
        _: es: map (e: { inherit (e) host route level; url = "https://${e.host}${if e.route == "/" then "" else e.route}"; }) es
      ) (lib.groupBy (e: "${e.thing}.${e.component}") entries);
      description = "\"<thing>.<component>\" -> its granted routes (host, route, level, url).";
    };
    computed = lib.mkOption {
      type = lib.types.anything;
      internal = true;
      readOnly = true;
      default = builtins.listToAttrs (map (h: lib.nameValuePair h { config = siteConfig h; tls = tlsOf h; }) hosts);
      description = "The Caddy site per hostname (for tests).";
    };
  };

  config = lib.mkMerge [
    { assertions = map (m: { assertion = false; message = m; }) errors; }
    (lib.mkIf (cfg.grants != [ ] && errors == [ ]) {
      services.caddy.enable = true;
      services.caddy.virtualHosts = builtins.listToAttrs (
        map (h: lib.nameValuePair h { extraConfig = siteConfig h; }) hosts
      );
      networking.firewall.allowedTCPPorts = lib.mkIf (lib.any (e: e.level == "public") entries) [ 80 443 ];
    })
  ];
}
