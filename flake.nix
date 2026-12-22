{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      url = "github:catppuccin/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zen-browser = {
      url = "github:youwen5/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Noctalia shell (native C++/OpenGL ES, no Qt/GTK). Keeps upstream's own
    # nixpkgs pin: the package needs unstable, and following our stable input
    # would break the build.
    noctalia.url = "github:noctalia-dev/noctalia";

    # Noctalia Greeter for greetd (login screen), built against our existing
    # unstable nixpkgs to avoid a third copy.
    noctalia-greeter = {
      url = "github:noctalia-dev/noctalia-greeter";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # Luciole, the Noctalia file manager (see hosts/ideapad/configuration.nix
    # for the file-manager and portal wiring). Upstream builds from source
    # against nixos-unstable; reusing our unstable input avoids a second
    # nixpkgs copy.
    luciole = {
      url = "github:noctalia-dev/luciole";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      home-manager,
      catppuccin,
      ...
    }:
    let
      system = "x86_64-linux";
    in
    {
      # The repacked OpenChamber and OpenCode packages are exposed here so
      # that `nix-update --flake <name>` and `nix build .#<name>` can find
      # them; the host reuses the same derivations through the pkgs/ overlay.
      # Note that `nix flake update` never bumps them: both are pinned by
      # hand in pkgs/ and bumped by update.sh.
      packages.${system} = {
        openchamber = nixpkgs.legacyPackages.${system}.callPackage ./pkgs/openchamber.nix { };
        opencode = nixpkgs.legacyPackages.${system}.callPackage ./pkgs/opencode.nix { };
        pi-roam = nixpkgs.legacyPackages.${system}.callPackage ./pkgs/pi-roam.nix { };
      };

      # `nix fmt` formats the repo with nixfmt (RFC style).
      formatter.${system} = nixpkgs.legacyPackages.${system}.nixfmt;

      nixosConfigurations.ideapad = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/ideapad/configuration.nix
          home-manager.nixosModules.home-manager
          catppuccin.nixosModules.catppuccin
          inputs.noctalia-greeter.nixosModules.default
          inputs.luciole.nixosModules.default
        ];
      };
    };
}
