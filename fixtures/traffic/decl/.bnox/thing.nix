# v0.6.0 (bnox D034, D038): what a thing declares about itself
{
  nats = true;
  identityPacket = true;
  components = [ "web" "job" ];
  env = { LOG_LEVEL = "info"; SITE = "{thing}.example"; };
  state.db = { mount = "/state"; };
  shared.media = { access = "rw"; mount = "/media"; };
  space = {
    splits.event.main = { softBytes = 1048576; };
    own.publish = [ "event.decl.*.decl.main.>" ];
  };
}
