# v0.6.0 (bnox D040): every component a separate part, like bnox-auth
{
  nats = true;
  components = [ "worker" ];
  space = {
    splits.command.work = { softBytes = 1048576; };
    consumers.work = { split = "command.work"; };
  };
}
