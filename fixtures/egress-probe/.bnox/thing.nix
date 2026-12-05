# v0.5.0's traffic proof (bnox D009): a thing that holds a user, a proxy and a
# loopback responder; a host tests its grants. Asks for more than a host
# would grant (example.org), to show the overlap.
{
  components = [ "main" ];
  outbound = [ "github.com" "api.github.com" "example.org" ];
}
