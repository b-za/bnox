{
  shape = "daemon";
  runtime = "host-install";
  execStart = "{home}/.local/bin/hermes gateway run";
  hostInstall = { loginShell = true; nixLd = true; unixSockets = true; };
  hardening = { memoryMaxMiB = 1500; cpuQuotaPercent = 100; };
}
