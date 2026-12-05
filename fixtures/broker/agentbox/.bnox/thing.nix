# kiem's shape (bnox-bg D636): a proxy (the thing's main part) reading each
# persona's sessions, and a separate per-instance sandbox, an agent actor
{
  nats = true;
  components = [ "proxy" "sandbox" ];
  space = {
    splits.event.tamper = { maxAgeDays = 0; };
    own.publish = [ "event.agentbox.*.agentbox.tamper.>" ];
  };
}
