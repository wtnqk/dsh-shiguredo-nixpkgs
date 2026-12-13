{
  description = "Nix packaging that tracks the Shiguredo fork of DeepSeek Harness";

  inputs = {
    # The fork input is declared for `nix flake update`; the commit actually built comes
    # from `nix/pnpm-deps.nix`, because the pnpm store hash only matches that commit.
    # `shiguredo` is the fork's default branch; naming it explicitly keeps the input
    # pointing at the same branch if the default moves.
    dsh = {
      url = "github:shiguredo/deepseek-harness/shiguredo";
      flake = false;
    };

    # 26.11 drops x86_64-darwin, which the fork still ships a prebuilt addon for.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
  };

  outputs =
    {
      self,
      dsh,
      nixpkgs,
    }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;

      # The fork's manifest names the version the package reports.
      manifest = builtins.fromJSON (builtins.readFile (source + "/package.json"));

      # The fork input is locked in `flake.lock`, so `dsh` is one fetch of one commit.
      # `nix/pnpm-deps.nix` records the store hash for that commit's lockfile and the
      # commit the client build stamps; CI rewrites the file when it moves the input.
      deps = import ./nix/pnpm-deps.nix;
      source = dsh;

      # Official Node release the package runs. Every platform needs the same version; the
      # four hashes pin the nodejs.org tarballs.
      nodeVersion = "26.12.1";
      nodeSources = {
        aarch64-darwin = {
          version = nodeVersion;
          platform = "darwin-arm64";
          src = nixpkgs.legacyPackages.aarch64-darwin.fetchurl {
            url = "https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}-darwin-arm64.tar.gz";
            hash = "sha256-GQHVOZEsAq+hDRzBJpQ6iFWn7t6+gwEZRjRw215sWeg=";
          };
        };
        x86_64-darwin = {
          version = nodeVersion;
          platform = "darwin-x64";
          src = nixpkgs.legacyPackages.x86_64-darwin.fetchurl {
            url = "https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}-darwin-x64.tar.gz";
            hash = "sha256-uFwupEIK0LxKvy3Gzx9VEw7WgfHKv2DPP1JuTJ4nEv8=";
          };
        };
        aarch64-linux = {
          version = nodeVersion;
          platform = "linux-arm64";
          src = nixpkgs.legacyPackages.aarch64-linux.fetchurl {
            url = "https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}-linux-arm64.tar.gz";
            hash = "sha256-psAa9FndiXKrP7CO5dqBJE0muoxJRKYtW7uoxZeuFU8=";
          };
        };
        x86_64-linux = {
          version = nodeVersion;
          platform = "linux-x64";
          src = nixpkgs.legacyPackages.x86_64-linux.fetchurl {
            url = "https://nodejs.org/dist/v${nodeVersion}/node-v${nodeVersion}-linux-x64.tar.gz";
            hash = "sha256-D9Hrd3BZj1KiGZXt9u01/GkEAPpDfCOGrzKVGekUMTI=";
          };
        };
      };
    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          # The runtime Node is the upstream binary, not nixpkgs' build: dsh loads
          # node-addon-require-builtin before any profile starts, and that addon patches
          # V8 by matching machine-code patterns of the official release. nixpkgs' Node
          # (24 and 26 alike) does not contain them, so a profile cannot boot there.
          node = pkgs.callPackage ./nix/node-official.nix nodeSources.${system};

          # The build uses the same Node, so the store pnpm writes is readable by the
          # runtime and the native addons it compiles target that ABI.
          pnpm = pkgs.pnpm_11.override { nodejs-slim = node; };

          dshPackage = pkgs.callPackage ./nix/dsh.nix {
            src = source;
            version = manifest.version;
            inherit node pnpm;
            pnpmDepsHash = deps.pnpmDepsHash;
            # The client build stamps browser metadata with the fork commit; the source
            # tree carries no .git directory.
            rev = deps.rev;
          };
        in
        {
          inherit node;
          dsh = dshPackage;
          default = dshPackage;
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = [
              self.packages.${system}.node
              pkgs.pnpm_11
            ]
            ++ [
              pkgs.python3
              pkgs.git
              pkgs.pkg-config
            ];
            shellHook = ''
              echo "dsh packaging shell: 'nix build' builds the fork at the pinned commit."
            '';
          };
        }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt);
    };
}
