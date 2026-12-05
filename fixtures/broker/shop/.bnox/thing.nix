# a thing on the broker's grammar (bnox D008): its streams, own cells, offers
{
  nats = true;
  components = [ "main" ];
  space = {
    splits = {
      command.main = { };
      event.main = { };
      event.journal = { maxAgeDays = 0; };
    };
    own = {
      subscribe = [ "command.*.*.shop.main.>" ];
      publish = [
        "event.*.*.shop.main.>"
        "event.shop.*.shop.journal.>"
      ];
    };
    offers.buyer = {
      publish = [
        "command.{actor}.{org}.shop.main.buy"
        "request.{actor}.{org}.shop.price.>"
      ];
      subscribe = [ "event.{actor}.{org}.shop.main.>" ];
    };
  };
}
