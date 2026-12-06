# kiem's shape (bnox-bg D636): a proxy (the thing's main part) reading each
# persona's sessions, and a separate per-instance sandbox, an agent actor
{
  nats = true;
  secrets = [ "proxy_key" ];
  components = [ "proxy" "sandbox" ];
  space = {
    splits.event.tamper = { maxAgeDays = 0; softBytes = 1048576; };
    buckets.notes = { softBytes = 1048576; };
    splits.command.tasks = { softBytes = 1048576; };
    consumers.tasks = { split = "command.tasks"; };
    own.publish = [ "event.agentbox.*.agentbox.tamper.>" ];
  };
}
