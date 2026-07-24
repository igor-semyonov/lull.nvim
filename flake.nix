{
  description = "lull.nvim: a neovim slack frontend";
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
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      perSystem = {
        pkgs,
        system,
        ...
      }: {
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
