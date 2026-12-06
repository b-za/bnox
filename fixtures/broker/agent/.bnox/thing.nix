# v0.6.0 (bnox D033): a thing whose actor is an agent (hermes' shape); it
# owns no streams, it is granted others' offers; it takes another thing's
# artifact in a slot and host files (briefs)
{
  nats = true;
  actorType = "agent";
  components = [ "main" ];
  uses.plugins = { };
  hostFiles = [ "briefs" ];
  space = { };
}
