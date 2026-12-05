{
  shape = "daemon";
  runtime = "container";
  separate = true;
  perInstance = true;
  actorType = "agent";
  outbound = [ "api.anthropic.com" ];
  hardening = { network = "localhost"; loopback = [ 18300 "nats" ]; imageUid = 1000; };
}
