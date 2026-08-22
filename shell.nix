{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell {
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
}
