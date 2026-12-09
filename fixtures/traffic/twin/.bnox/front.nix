{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true --port {port:front}";
  ingressPort = "{port:admin}";
}
