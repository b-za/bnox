# v0.7.0 (bnox D055): a thing that shares read-only sub-folders of its state
{
  nats = true;
  components = [ "main" ];
  state.data = { mount = "/data"; };
  shares.libraries = { state = "data"; path = "libraries/{org}/{reader}"; };
  space = {
    splits.event.main = { softBytes = 1048576; };
    own.publish = [ "event.lib.*.lib.main.>" ];
  };
}
