# v0.8.0's evaluation tests (bnox D063): one repo run under two names, each
# with its own numbers for the ports it names
{
  components = [ "front" "sandbox" ];
  ports = [ "front" "admin" ];
  env = { FRONT = "127.0.0.1:{port:front}"; };
}
