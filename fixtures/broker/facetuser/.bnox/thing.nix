# v0.11.0 (bnox D109 F1, F2; D108): a thing that uses the graph facet, and
# an optional backup facet that no thing on the test host hosts
{
  nats = true;
  components = [ "main" ];
  space = {
    splits.event.main = { };
    own.publish = [ "event.*.*.{thing}.main.>" ];
  };
  facets.graph = { manifest = "graph/manifest.json"; };
  facets.backup = { manifest = "graph/manifest.json"; optional = true; };
  checks = { package = "bnox-checks"; };   # a package, so a pinned deploy has something to build
}
