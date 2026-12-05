# writes into sessions/ as image uid 1000 and records what it reaches on the
# host's loopback (front: listed; the egress probe's 18190 and NATS: not)
{
  shape = "daemon";
  runtime = "container";
  separate = true;
  perInstance = true;
  actorType = "agent";
  hardening = { network = "localhost"; loopback = [ 18191 ]; imageUid = 1000; };
}
