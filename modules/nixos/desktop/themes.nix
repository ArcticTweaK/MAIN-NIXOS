{ config, lib, pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Theme PACKAGES — the assets, not the selection.
#
#  Split of responsibility, and it matters:
#
#      this file                      installs the theme files    (system)
#      modules/home/desktop/plasma.nix  picks which one is active (user)
#
#  A theme only works if BOTH halves are done. Naming a theme in
#  `arctic.plasma.theme.*` whose package is not installed here does not error —
#  Plasma silently falls back to Breeze, which is the single most confusing
#  failure mode in a declarative KDE setup.
#
#  KDE finds these under /run/current-system/sw/share/{icons,color-schemes,
#  plasma,aurorae,Kvantum}, exactly where it finds Breeze.
#
#  ── Themes installed BY HAND do not live here ───────────────────────────────
#  Anything dropped into ~/.local/share or ~/.icons by a KDE Store "Get New
#  Themes" download is invisible to this file and is DELETED by a reinstall.
#  See the audit table in EMPYREAN.md §10 for which of this desktop's themes
#  are currently in that category.
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.desktop.themes;

  # whitesur-kde with its bundled wallpapers removed. overrideAttrs rather than
  # a copy, so the Plasma style / Aurorae / colour schemes it is actually
  # installed for stay byte-identical; only share/wallpapers goes.
  whiteSurPkg =
    if cfg.whiteSurWallpapers then
      pkgs.whitesur-kde
    else
      pkgs.whitesur-kde.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          rm -rf "$out/share/wallpapers"
        '';
      });
in
{
  options.arctic.desktop.themes = {
    enable = lib.mkEnableOption "declarative theme packages" // { default = true; };

    icons = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Icon theme packages: Papirus (in all three tints) and candy-icons.

        Papirus is what this desktop selects; the rest are alternatives that
        cost closure size only while this is on.
      '';
    };

    cursors = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Cursor theme packages. `whitesur-cursors` provides `WhiteSur-cursors`,
        which is what this desktop selects — the name in
        `arctic.plasma.cursor.theme` must match a directory this installs.
      '';
    };

    sweet = lib.mkEnableOption ''
      the Sweet theme family (`sweet-nova`).

      Provides the Sweet-Dark and Sweet-Dark-transparent window decorations,
      the Sweet colour scheme, Sweet-cursors, the Sweet Kvantum styles and the
      `com.github.eliverlara.sweet` Global Theme.

      NOT the Ambar Blue or Mars variants — upstream nixpkgs packages only the
      base Sweet set. If you are running Sweet-Ambar-Blue, this package does
      not cover it
    '';

    stockWallpapers = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Ship Plasma's bundled wallpaper collection.

        On (the default, matching stock Plasma) the picker lists the ~38
        wallpapers from `plasma-workspace-wallpapers` — Altai, Cascade, Flying
        Konqui and the rest.

        Off strips that package from the desktop, which is the ONLY way to get
        them out of the picker: they are files inside a store path, not entries
        in a list, so System Settings offers no delete for them and a
        right-click cannot remove them. Nothing selects them, so removing them
        changes nothing but the picker and the closure.

        What this does NOT remove, because they live in other packages:
          - `Next` (its metadata calls it `Hanabi`), from `breeze`. Handled
            instead by the Breeze override in overlays/default.nix, which is
            unconditional and expensive — read the cost note there before
            assuming it is free. It cannot be done from here: excludePackages
            can drop a package, but Breeze has to stay, and no module can
            change what is inside a store path.
          - `WhiteSur`, `WhiteSur-dark`, `WhiteSur-light`, from `whitesur-kde`
            — see `whiteSur` below, and `whiteSurWallpapers` to drop just those.

        Wallpapers installed BY HAND into ~/.local/share/wallpapers are also
        untouched — see this file's header.
      '';
    };

    whiteSurWallpapers = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Keep the three wallpapers bundled inside `whitesur-kde`.

        Off rewrites the package without its `share/wallpapers`, keeping the
        Plasma style, Aurorae decoration and colour schemes that are the reason
        it is installed. Cheap: that package only copies files, so this costs a
        re-copy rather than a compile.

        Only meaningful while `whiteSur` is on.
      '';
    };

    whiteSur = lib.mkEnableOption ''
      the WhiteSur theme family (`whitesur-kde` + `whitesur-icon-theme`).

      A complete macOS-alike set: window decorations, colour schemes, Plasma
      styles, Global Themes, a Kvantum style and icons. Pairs with the
      WhiteSur cursors this desktop already uses
    '';

    vendored = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Themes committed into this repo under `pkgs/`, because nixpkgs does not
        carry them: `sweet-ambar-blue` (Plasma style + Aurorae decoration +
        colour scheme) and `simpletux-splash`.

        These are what this desktop actually selects. Turning this off does not
        break the build — it makes Plasma silently fall back to Breeze, which
        is the failure mode this whole module exists to prevent.
      '';
    };
  };

  config = lib.mkIf (config.arctic.desktop.enable && cfg.enable) {
    # plasma-workspace-wallpapers is installed by the plasma6 module, not by
    # this file, so it cannot be dropped by leaving it out of a list — it has
    # to be excluded explicitly. This is the supported hook for exactly that.
    environment.plasma6.excludePackages = lib.optionals (!cfg.stockWallpapers) [
      pkgs.kdePackages.plasma-workspace-wallpapers
    ];

    environment.systemPackages =
      lib.optionals cfg.icons [
        # Moved here from apps/utilities.nix — an icon theme is a theme, not a
        # utility, and it belongs next to the module that selects it.
        pkgs.papirus-icon-theme
        pkgs.candy-icons
      ]
      ++ lib.optionals cfg.cursors [
        pkgs.whitesur-cursors
      ]
      ++ lib.optionals cfg.sweet [
        pkgs.sweet-nova
      ]
      ++ lib.optionals cfg.whiteSur [
        whiteSurPkg
        pkgs.whitesur-icon-theme
      ]
      ++ lib.optionals cfg.vendored [
        # From ./pkgs, reachable as pkgs.* via overlays/default.nix `additions`.
        pkgs.sweet-ambar-blue
        pkgs.simpletux-splash
      ];
  };
}
