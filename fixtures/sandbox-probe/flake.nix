{
  description = "bnox v0.5.1's sandbox probe (D010): a container part as a non-root image user";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/8623c4c20aa4ca2f5fb81510d2944066c3fb0d96";
  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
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
    {
      images.${system}.sbx = pkgs.dockerTools.buildLayeredImage {
        name = "sandbox-probe-sbx";
        tag = "latest";
        config = {
          User = "1000:1000";
          Cmd = [ "${probe}" ];
        };
      };
    };
}
