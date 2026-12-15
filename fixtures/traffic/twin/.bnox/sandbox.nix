{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  separate = true;
  hardening = { loopback = [ "{port:front}" ]; cpuQuotaPercent = 80; };   # v0.9.0: CPU quota on a host-install part (D068)
}
