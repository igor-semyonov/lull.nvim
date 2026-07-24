rec {
  description = "a neovim slack frontend";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs = {flake-parts, ...} @ inputs:
    flake-parts.lib.mkFlake {inherit inputs;} {
      imports = [inputs.treefmt-nix.flakeModule];
      systems = inputs.nixpkgs.lib.platforms.all;

      perSystem = {
        pkgs,
        self',
        lib,
        ...
      }: {
        packages.lull-nvim = pkgs.vimUtils.buildVimPlugin {
          pname = "lull.nvim";
          version = "0-unstable-2026-07-24";
          src = lib.cleanSource ./.;
          postPatch = ''
            # shellcheck disable=SC1073,1072,1009
            substituteInPlace lua/lull/client.lua \
              --replace-fail '@curl@' '${pkgs.lib.getExe pkgs.curl}'
          '';
          meta = {
            inherit description;
            homepage = "https://github.com/igor-semyonov/lull.nvim";
            license = pkgs.lib.licenses.mit;
          };
        };
        packages.default = self'.packages.lull-nvim;

        treefmt = {
          projectRootFile = "flake.nix";
          programs = {
            alejandra.enable = true; # Nix
            stylua.enable = true; # lua
            taplo.enable = true; # TOML
            prettier.enable = true; # JSON / JS / HTML / Markdown / YAML
            yamlfmt.enable = true;
            ruff-check.enable = true; # Python import sorting (isort) + lint fixes
            ruff-format.enable = true; # Python formatting (black-compatible)
          };
        };
      };
    };
}
