{
  description = "bnox v0.5.1's sandbox probe (D010): a container part as a non-root image user";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/8623c4c20aa4ca2f5fb81510d2944066c3fb0d96";
  outputs =
    { nixpkgs, ... }:
    let
      system = "x86_64-linux";
    in
    {
      images.${system}.sbx = import ./image.nix { pkgs = nixpkgs.legacyPackages.${system}; };
    };
}
