{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  separate = true;
  perInstance = true;
  actorType = "agent";
  consumers = [ "tasks" ];
  buckets = { notes = "write"; };
  secrets = [ "sandbox_key" ];
  hardening = { network = "localhost"; memoryMaxMiB = 2048; tasksMax = 64; };
}
