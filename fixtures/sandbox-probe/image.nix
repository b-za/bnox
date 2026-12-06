# the sandbox probe's image (bnox D010), shared by this folder's flake and
# bnox's fixture module (modules/fixtures.nix, D026)
{ pkgs }:
let
  probe = pkgs.writeShellScript "sandbox-probe" ''
    export PATH=${pkgs.lib.makeBinPath [ pkgs.busybox pkgs.curl ]}
    umask 027
    reach() { if [ -n "$(curl -s -m 3 "$1" </dev/null)" ]; then echo ok; else echo blocked; fi; }
    while :; do
      { id; date -u; } > "$BNOX_HOME/sessions/last"
      mkdir -p "$BNOX_HOME/sessions/sub" && date -u > "$BNOX_HOME/sessions/sub/f"
      echo "front=$(reach http://10.0.2.2:18191/) probe=$(reach http://10.0.2.2:18190/) nats=$(reach telnet://10.0.2.2:4222)" > "$BNOX_HOME/reach"
      sleep 20
    done
  '';
in
pkgs.dockerTools.buildLayeredImage {
  name = "sandbox-probe-sbx";
  tag = "latest";
  config = {
    User = "1000:1000";
    Cmd = [ "${probe}" ];
  };
}
