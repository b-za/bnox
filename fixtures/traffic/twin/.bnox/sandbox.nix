{
  shape = "daemon";
  runtime = "host-install";
  execStart = "/run/current-system/sw/bin/true";
  separate = true;
  hardening.loopback = [ "{port:front}" ];
}
