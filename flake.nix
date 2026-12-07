{
  description = "arctic — NixOS configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative KDE Plasma 6. Writes the same ~/.config/*rc keys that System
    # Settings writes, from Nix. Inert until arctic.plasma.enable; see
    # modules/home/desktop/plasma.nix.
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Secrets. Encrypted files live in ./secrets and ARE committed; the age
    # private key that opens them never is. See README.md.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative disk partitioning. Inert until arctic.disk.useDisko; see
    # hosts/arctic/disko.nix. This is what makes a wipe-and-reinstall one
    # command instead of an hour of fdisk from memory.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # UEFI Secure Boot.
    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Ephemeral root. Staged off; see modules/nixos/disk/impermanence.nix.
    #
    # The follows matter even while it is off. Without them the lock carried a
    # second nixpkgs and home-manager from 2026-01-16 for impermanence alone
    # (measured 2026-12-02, 320 days old). Its NixOS module uses only `lib`,
    # so pointing both at ours costs nothing.
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Declarative Flatpak. Needed for exactly one thing with no nixpkgs
    # equivalent: org.vinegarhq.Sober, which is how Roblox runs on Linux.
    # (It declares no flake inputs of its own, so it adds nothing to the lock.)
    nix-flatpak.url = "github:gmodena/nix-flatpak";

    nur.url = "github:nix-community/NUR";

    # Declarative Equibop: Equicord plugins and client settings as typed Nix
    # options instead of ~/.config/equibop state. Inert until
    # arctic.discord.enable; see modules/home/discord.nix.
    #
    # Its home-manager module needs only `lib` from nixpkgs-packages, and with
    # useGlobalPkgs (the default) it builds against OUR package set, so every
    # nixpkgs it declares follows ours. nix-darwin, treefmt-nix and nixpkgs-ci
    # feed only its own checks, dev shells and formatter. `follows = ""`
    # points them at this flake instead of fetching them. Measured 2026-11-30:
    # this leaves nixcord as the only new node in flake.lock.
    #
    # The repo moved from FlameFlag/nixcord to 4evy/nixcord (noticed
    # 2026-12-02). GitHub was still redirecting, but a redirect is not a
    # promise, so the URL names the new owner.
    nixcord = {
      url = "github:4evy/nixcord";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-packages.follows = "nixpkgs";
      inputs.nixpkgs-ci.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
      inputs.nix-darwin.follows = "";
      inputs.treefmt-nix.follows = "";
    };
  };

  outputs = { self, nixpkgs, ... }@inputs:
    let
      inherit (nixpkgs) lib;

      systems = [ "x86_64-linux" ];
      forAllSystems = lib.genAttrs systems;
      pkgsFor = forAllSystems (system: nixpkgs.legacyPackages.${system});

      outputs = self;
      myLib = import ./lib { inherit inputs outputs; };
    in
    {
      overlays = import ./overlays { inherit inputs; };
      packages = forAllSystems (system: import ./pkgs { pkgs = pkgsFor.${system}; });

      # ── Hosts ─────────────────────────────────────────────────────────────
      nixosConfigurations.arctic = myLib.mkHost {
        hostName = "arctic";
        stateVersion = "24.11";
      };

      # Exposed at top level so `disko-install --flake .#arctic` and
      # `nix run github:nix-community/disko -- --flake .#arctic` can find the
      # layout WITHOUT evaluating the whole host. Same source file that the
      # (currently disabled) NixOS-side disko module reads.
      diskoConfigurations.arctic = import ./hosts/arctic/disko.nix;

      # ── Reusable module trees, so a future host elsewhere can consume them ─
      nixosModules.default = ./modules/nixos;
      homeManagerModules.default = ./modules/home;

      formatter = forAllSystems (system: pkgsFor.${system}.nixfmt-tree);

      checks = forAllSystems (_system: {
        # `nix flake check` builds the whole system. This is the check that
        # matters: it catches every eval error, assertion and type mismatch.
        arctic = self.nixosConfigurations.arctic.config.system.build.toplevel;
      });

      devShells = forAllSystems (system: {
        default = pkgsFor.${system}.mkShell {
          name = "nixos-config";
          packages = with pkgsFor.${system}; [
            # formatting / linting
            nixfmt-tree
            statix
            deadnix
            # build ergonomics
            nix-output-monitor
            nvd
            # secrets & boot (used by the README runbook)
            sops
            age
            ssh-to-age
            sbctl
            mkpasswd
          ];
          shellHook = ''
            export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
            echo "nixos-config devshell — fmt | statix check | deadnix | sops secrets/arctic.yaml"
          '';
        };
      });
    };
}
