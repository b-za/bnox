# v0.5.0's traffic proof (bnox D009): answers "ok" on loopback for the
# inbound routes; its user tests outbound through its proxy. Uses the host's
# OpenBSD nc (a test host's tool, not a pattern for things).
{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/sh -c 'while :; do printf \"HTTP/1.1 200 OK\\r\\nContent-Length: 3\\r\\nConnection: close\\r\\n\\r\\nok\\n\" | /run/current-system/sw/bin/nc -N -l 127.0.0.1 18190; done'";
  ingressPort = 18190;
  routes = [ "/" "/probe" ];
  exposure = "public";
}
