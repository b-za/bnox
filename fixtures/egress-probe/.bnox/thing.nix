# v0.5.0's outbound proof (bnox D009): a thing that only holds a user and a
# proxy; a host tests its grant as that user. Asks for more than a host
# would grant (example.org), to show the overlap.
{
  components = [ "main" ];
  outbound = [ "github.com" "api.github.com" "example.org" ];
}
