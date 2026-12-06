{ bnox, ... }:
{
  imports = [
    bnox.profiles.server
    ./hardware-configuration.nix
  ];

  bnox.users.<name> = {
    keys = [ "ssh-ed25519 AAAA your-key-here" ];
  };

  networking.hostName = "apphost";
  networking.useDHCP = true;

  # v0.6.0: every thing is pinned (manual/deployment.md); its .bnox comes
  # from the pinned commit
  bnox.pins = {
    file = ./pins.json;
    repoPath = "hosts/apphost/pins.json";
    deployers = [ "<name>" ];
  };

  # the broker: bnox_id's packet and the file store (manual/identity.md, broker.md)
  bnox.identity.packet = ./bnox-id/packet.json;
  bnox.nats.storeMax = "40GiB";

  bnox.things.mywebapp = {
    enable = true;
    components.web = { };
  };

  bnox.things.mysite = {
    enable = true;
    components.www = { };                     # a static-site component (its files: an artifact)
  };

  bnox.things.mydaemon = {
    enable = true;
    components.main = { };
  };

  # inbound routes (manual/traffic.md); a public route opens 80 and 443
  bnox.inbound.grants = [
    { thing = "mywebapp"; component = "web"; host = "mywebapp.example.com"; level = "public"; }
    { thing = "mysite"; component = "www"; host = "mysite.example.com"; level = "public"; }
  ];
}
