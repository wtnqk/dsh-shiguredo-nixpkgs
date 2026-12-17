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

    in
    {
      packages = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};

          # nixpkgs' Node, with the package patching the one place that needs more than it
          # provides: see nix/patches/expose-internals.patch.
          node = pkgs.nodejs_24;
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
