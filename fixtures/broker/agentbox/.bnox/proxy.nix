{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  reads = [ { part = "sandbox"; path = "sessions"; } ];
}
