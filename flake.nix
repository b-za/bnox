{
  description = "bnox — unified NixOS base";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware";
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      agenix,
      disko,
      ...
    }:
    let
      system = "x86_64-linux";
    in
    {
      nixosModules.bnox = {
        imports = [
          home-manager.nixosModules.home-manager
          agenix.nixosModules.default
          disko.nixosModules.disko
          ./modules/default.nix
        ];
      };

      nixosModules.bnox-base = {
        imports = [
          home-manager.nixosModules.home-manager
          ./modules/base/default.nix
        ];
      };

      profiles = {
        minimal = ./modules/profiles/minimal.nix;
        server = ./modules/profiles/server.nix;
        desktop = ./modules/profiles/desktop.nix;
      };

      hardware = { };

      # v0.6.0 (D023, D026): fixtures are enabled with bnox.fixtures.<name>,
      # built from bnox's own source; no fixture paths for a host to set

      lib = import ./lib/default.nix { lib = nixpkgs.lib; };

      # v0.3.2: the deployer's commands (bnox-bg D631, D632), for the machine
      # of whoever works in the host repo
      packages = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" "x86_64-darwin" ] (
        sys:
        let
          pkgs = nixpkgs.legacyPackages.${sys};
          tool =
            name: deps:
            pkgs.writeShellApplication {
              inherit name;
              runtimeInputs = deps;
              text = builtins.readFile ./pkgs/${name}.sh;
            };
        in
        {
          bnox-pin = tool "bnox-pin" [ pkgs.git pkgs.jq pkgs.gawk pkgs.gnugrep pkgs.coreutils ];
          bnox-deploy = tool "bnox-deploy" [ pkgs.git pkgs.jq pkgs.openssh pkgs.coreutils pkgs.nix ];
          bnox-release = tool "bnox-release" [ pkgs.git pkgs.gnused pkgs.gnugrep pkgs.coreutils pkgs.openssh ];
        }
      );

      # v0.6.0: the evaluation tests' good hosts as whole systems, for building
      # on an x86_64 builder before a tag (the Mac only evaluates; shellcheck
      # and the Linux-only derivations run at build)
      testSystems = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (
        sys:
        nixpkgs.lib.genAttrs [ "broker" "traffic" ] (
          t:
          (import ./tests/${t}.nix {
            inherit nixpkgs;
            system = sys;
            bnoxModule = self.nixosModules.bnox;
          }).goodHost.config.system.build.toplevel
        )
      );

      # v0.4.0: evaluation tests of the broker and separate parts (bnox D008)
      checks = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ] (sys: {
        broker =
          (import ./tests/broker.nix {
            inherit nixpkgs;
            system = sys;
            bnoxModule = self.nixosModules.bnox;
          }).check;
        # v0.5.0: rootless containers, outbound per actor, the lockdown (bnox D009)
        traffic =
          (import ./tests/traffic.nix {
            inherit nixpkgs;
            system = sys;
            bnoxModule = self.nixosModules.bnox;
          }).check;
      });
    };
}
