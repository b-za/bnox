# answers "front" on loopback 18191; its user reads sbx's sessions. Uses the
# host's OpenBSD nc (a test host's tool, not a pattern for things).
{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/sh -c 'while :; do printf \"HTTP/1.1 200 OK\\r\\nContent-Length: 6\\r\\nConnection: close\\r\\n\\r\\nfront\\n\" | /run/current-system/sw/bin/nc -N -l 127.0.0.1 18191; done'";
  ingressPort = 18191;
  reads = [ { part = "sbx"; path = "sessions"; } ];
}
