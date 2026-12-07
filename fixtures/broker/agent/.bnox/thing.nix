# v0.6.0 (bnox D033): a thing whose actor is an agent (hermes' shape); it
# owns no streams, it is granted others' offers; it takes another thing's
# artifact in a slot and host files (briefs); v0.6.3: checks, as a
# key-holding thing has (bnox_mcp's shape; D054)
{
  nats = true;
  actorType = "agent";
  checks = { package = "bnox-checks"; };
  components = [ "main" ];
  uses.plugins = { };
  hostFiles = [ "briefs" ];
  space = { };
}
