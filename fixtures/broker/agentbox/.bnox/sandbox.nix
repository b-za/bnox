{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  separate = true;
  perInstance = true;
  actorType = "agent";
  hardening = { network = "localhost"; memoryMaxMiB = 2048; tasksMax = 64; };
}
