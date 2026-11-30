{
  outputs =
    inputs@{
      nixpkgs,
      home-manager,
      ...
    }:
    let
      system = "x86_64-linux";
      mkNixosConfig =
        { user, desktop }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            ./modules
          ];
          specialArgs = {
            inherit home-manager inputs specs;
            currentUser = user;
            currentDesktop = desktop;
          };
        };
      specs = import ./config-specifications.nix;

    in
    {
      nixosConfigurations = {
        pro = mkNixosConfig {
          user = specs.users.pro;
          desktop = specs.desktops.niri;
        };

        perso = mkNixosConfig {
          user = specs.users.perso;
          desktop = specs.desktops.niri;
        };

        perso-workstation = mkNixosConfig {
          user = specs.users.perso-workstation;
          desktop = specs.desktops.niri;
        };
      };
    };
  inputs = {
    # --- Unstable channels ---
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    neovim-nightly-overlay = {
      url = "github:nix-community/neovim-nightly-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Sandbox VM for autonomous agents (modules/agent-vm).
    microvm = {
      url = "github:microvm-nix/microvm.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    mitos = {
      url = "github:mitos-editor/mitos/75ef520732895c52d497d8c00caeb60eb354660c";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # herdr-desktop 0.1.15 + herdr-core 0.1.20 from nixpkgs PR #586601 (not merged yet).
    # herdr-desktop is bumped past the PR in overlays.nix (version/src/cargoDeps).
    # Source only: overlays.nix builds the two package.nix files with our nixpkgs.
    # Drop this input (and the overlay entries) once the PR lands in nixos-unstable.
    herdr-pr = {
      url = "github:tophcodes/nixpkgs/502613d8d70bc0b9b2416f58cc7174a792e8ebaa";
      flake = false;
    };

    # --- Stable channels ---
    # nixpkgs.url = "github:nixos/nixpkgs/nixos-23.11";
    # home-manager.url = "github:nix-community/home-manager/release-23.11";

    # --- Dev Flakes ---

    # helix-flake = {
    #   url = "github:helix-editor/helix/?ref=079a789e8cb08ead67f19e1971a1b7438b37354b";
    #   inputs.nixpkgs.follows = "nixpkgs";
    # };
  };
}
