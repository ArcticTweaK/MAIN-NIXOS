{ pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Locally-defined packages. Exposed two ways:
#    - as flake output   .#<name>
#    - as pkgs.<name>    via overlays/default.nix `additions`
#
#  Adding one is a single line below.
# ─────────────────────────────────────────────────────────────────────────────

{
  # KDE themes this desktop runs that nixpkgs does not carry. Vendored rather
  # than fetched — see each package's header for why.
  sweet-ambar-blue = pkgs.callPackage ./sweet-ambar-blue { };
  simpletux-splash = pkgs.callPackage ./simpletux-splash { };

  # This computer's own control center. Switch: arctic.apps.control.enable.
  empyrean-nixos-control = pkgs.callPackage ./empyrean-nixos-control { };

  # This computer's own code editor. Switch: arctic.apps.genesis.enable.
  empyrean-genesis = pkgs.callPackage ./empyrean-genesis { };
}
