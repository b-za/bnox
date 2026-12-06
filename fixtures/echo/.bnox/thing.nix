# bnox's echo fixture (bnox D026): answers a request with its body. A host
# turns it on with bnox.fixtures.echo.enable; bnox-validate calls it as its
# own actor and expects the body back, and a refusal for an ungranted caller.
{
  nats = true;
  components = [ "main" ];
  space = {
    own.subscribe = [ "request.*.*.{thing}.ping.>" ];
    offers.call.publish = [ "request.{actor}.{org}.{thing}.ping.>" ];
  };
}
