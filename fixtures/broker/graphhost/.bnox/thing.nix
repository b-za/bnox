# v0.11.0 (bnox D109 F1): a hosting thing: it ships the graph facet's
# description (bnox-graph TGG0 B1, with always_present) and its schema
{
  nats = true;
  components = [ "main" ];
  space = { };
  artifacts."facet-graph" = { path = "facets/graph.json"; };
}
