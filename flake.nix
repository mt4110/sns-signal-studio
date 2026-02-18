{
  description = "SNS niche crawler and short-video pipeline dev shell";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      mkShellFor = system:
        let
          pkgs = import nixpkgs { inherit system; };
        in
        pkgs.mkShell {
          packages = with pkgs; [
            bash
            coreutils
            curl
            ffmpeg
            findutils
            gawk
            git
            gnugrep
            gnused
            jq
            nodejs_22
            python3
            python3Packages.pillow
            sqlite
          ];

          shellHook = ''
            export OPENCRAW_NIX_MODE=1
            export CAPSULE_DIR="''${PWD}"
            echo "[nix] sns video ops dev shell: ${system}"
          '';
        };
    in
    {
      devShells.aarch64-darwin.default = mkShellFor "aarch64-darwin";
      devShells.x86_64-darwin.default = mkShellFor "x86_64-darwin";
      devShells.aarch64-linux.default = mkShellFor "aarch64-linux";
      devShells.x86_64-linux.default = mkShellFor "x86_64-linux";
    };
}
