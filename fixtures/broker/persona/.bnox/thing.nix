# v0.5.1's evaluation tests (bnox D011): one repo run under several names,
# each its own owner; "{thing}" is the host's name for the thing
{
  nats = true;
  components = [ "main" "sandbox" ];
  space = {
    splits.event.main = { };
    own.publish = [ "event.{thing}.*.{thing}.main.>" ];
    offers.watch.subscribe = [ "event.{actor}.{org}.{thing}.main.>" ];
  };
}
