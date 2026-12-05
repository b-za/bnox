{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  separate = true;
  actorType = "agent";
  own.publish = [ "event.{thing}-sandbox.*.{thing}.main.>" ];
}
