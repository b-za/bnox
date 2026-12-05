# v0.5.0's evaluation tests (bnox D009): a container thing with a slot
# and outbound
{
  components = [ "main" ];
  secrets = [ "token" ];
  outbound = [ "api.example.com" "smtp.example.com:465" ];
}
