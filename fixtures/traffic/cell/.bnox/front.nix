{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  ingressPort = 18300;
  reads = [ { part = "sbx"; path = "sessions"; } ];
}
