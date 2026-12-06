# a thing that names cells outside its space, an undeclared split and an
# offer without placeholders: the host must refuse each; v0.6.0: a watch
# offer that publishes or writes, a bad bucket, a consumer and a consume
# on splits it does not have
{
  nats = true;
  components = [ "main" ];
  space = {
    splits.event.main = { };
    buckets."Bad-Name" = { history = 99; ttl = "soon"; };
    buckets.ok = { };
    consumers.lost = { split = "event.gone"; };
    own.publish = [
      "event.*.*.shop.main.>"
      "command.*.*.rogue.nope.x"
    ];
    offers.bad.publish = [ "event.x.bg.rogue.main.go" ];
    offers.peek = {
      watch = true;
      publish = [ "event.{actor}.{org}.rogue.main.x" ];
      subscribe = [ "event.*.{org}.rogue.main.>" ];
      buckets.ok = { access = "write"; };
      consume = [ "event.gone" ];
    };
  };
}
