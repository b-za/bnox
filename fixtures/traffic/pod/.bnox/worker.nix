{
  shape = "daemon";
  runtime = "container";
  separate = true;
  perInstance = true;
  actorType = "agent";
  outbound = [ "api.anthropic.com" ];
  hardening = { network = "localhost"; memoryMaxMiB = 1024; tasksMax = 128; cpuQuotaPercent = 150; memorySwapMaxMiB = 0; oomScoreAdjust = 500; };
}
