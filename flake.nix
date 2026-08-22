{
  description = "Eir-CompressionAndECC development shell";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              nim
              git
              gcc
              binutils
              gnumake
              pkg-config
              powershell
              lz4
              zstd
              libopus
            ];

            shellHook = ''
              export CC=${pkgs.gcc}/bin/gcc
              export AR=${pkgs.binutils}/bin/ar
              echo "Eir Nix shell ready."
              echo "Next steps:"
              echo "  git submodule update --init --recursive"
              echo "  nimble buildThirdParty"
            '';
          };
        });
    };
}
