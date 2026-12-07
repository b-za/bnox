# v0.6.0 (bnox D040): every component a separate part, like bnox-auth
{
  nats = true;
  components = [ "worker" ];
  # v0.6.1: checks of a thing with no unit of its own
  checks = { package = "bnox-checks"; };
  space = {
    splits.command.work = { softBytes = 1048576; };
    consumers.work = { split = "command.work"; };
  };
}
