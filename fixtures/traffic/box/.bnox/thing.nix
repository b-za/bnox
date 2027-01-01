# v0.5.0's evaluation tests (bnox D009): a container thing with a slot
# and outbound
{
  components = [ "main" ];
  secrets = [ "token" ];
  outbound = [ "api.example.com" "smtp.example.com:465" ];
  # v0.13.0 (D160): the proxy port it asks for (not in bnox's register)
  outboundPort = 18120;
}
