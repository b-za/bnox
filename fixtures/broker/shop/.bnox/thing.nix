# a thing on the broker's grammar (bnox D008): its streams, own cells, offers;
# v0.6.0: buckets, consumers, watch offers, streamed replies, its contract
# v0.10.1 (b-za/bghub#3, 7853759704): its cells say "{thing}", as real things' cells
# do, so a further install's expansion is tested
{
  nats = true;
  contract = 3;
  checks = { package = "bnox-checks"; };
  components = [ "main" "front" ];
  artifacts = {
    contract = { path = "contract/contract.json"; };
    playbooks = { path = "playbooks"; };
    plugin = { path = "plugin"; };
    front = { package = "front"; };
  };
  space = {
    splits = {
      command.main = { };
      event.main = { softBytes = 1048576; };
      event.journal = { maxAgeDays = 0; maxBytes = 2097152; };
    };
    buckets = {
      prices = { history = 5; softBytes = 1048576; };
      carts = { ttl = "2h"; };
      presence = { memoryOnly = true; };
    };
    consumers.audit = { split = "event.journal"; ackWaitSec = 60; };
    responses = { max = 100; expiresSec = 300; };
    own = {
      subscribe = [ "command.*.*.{thing}.main.>" "request.*.*.{thing}.price.>" ];
      publish = [
        "event.*.*.{thing}.main.>"
        "event.{thing}.*.{thing}.journal.>"
      ];
    };
    offers.buyer = {
      publish = [
        "command.{actor}.{org}.{thing}.main.buy"
        "request.{actor}.{org}.{thing}.price.>"
      ];
      subscribe = [ "event.{actor}.{org}.{thing}.main.>" ];
      consume = [ "event.main" ];
      buckets.prices = { access = "read"; keys = "{org}.>"; };
    };
    offers.watch = {
      watch = true;
      subscribe = [ "event.*.{org}.{thing}.main.>" ];
      consume = [ { split = "event.main"; ephemeral = true; } ];
    };
  };
}
