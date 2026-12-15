# v0.9.0 (D068): a non-separate container's resource limits are set on its unit
{
  shape = "daemon"; runtime = "container"; ingressPort = 18200; routes = [ "/" ];
  hardening = { memoryMaxMiB = 512; memoryHighMiB = 384; cpuWeight = 50; };
}
