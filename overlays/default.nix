{ inputs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Overlays. Wired into every host by lib/mkHost.nix.
# ─────────────────────────────────────────────────────────────────────────────

{
  # Packages defined locally in ./pkgs — exposed as pkgs.<name>.
  additions = final: _prev: import ../pkgs { pkgs = final; };

  # Tweaks to existing nixpkgs packages. Keep each one commented with WHY,
  # and delete it the moment upstream fixes the thing.
  modifications = final: prev: {
    # mat2 0.15.0 fails its own tests with the exiftool from late December 2026
    # (JPEG XL files gained an Orientation field), which stopped the whole system
    # update on 2026-12-24. This is the upstream commit nixpkgs added in PR
    # 603855. Steps aside by itself once nixpkgs has it (then it carries four
    # patches, not three); DELETE this block after that.
    mat2 = prev.mat2.overrideAttrs (old: {
      patches = old.patches ++ prev.lib.optionals (builtins.length old.patches < 4) [
        (final.fetchpatch {
          url = "https://github.com/jvoisin/mat2/commit/4d2ec1523b058629a2b95fac9468d1218d7f7799.patch";
          hash = "sha256-+YXmPvQIazuHIiDIQYYEZTURBJSM6e7zVElFUZT9WOs=";
        })
      ];
    });

    # Breeze without its bundled wallpaper.
    #
    # WHY: this desktop runs one solid-black wallpaper and the chooser should
    # offer that and nothing else. `arctic.desktop.themes.stockWallpapers =
    # false` removes the 38 from plasma-workspace-wallpapers, but Breeze ships
    # one of its own and Breeze cannot simply be left uninstalled — it is the
    # fallback widget style, the SDDM theme and the icon fallback.
    #
    # It has to be an OVERLAY rather than part of desktop/themes.nix: the
    # chooser enumerates every `wallpapers/` directory on XDG_DATA_DIRS, and
    # Breeze's own store path is on that list no matter what the module system
    # installs. Nothing `environment.systemPackages` or `excludePackages` can
    # do will change what lives inside a store path, so the package itself has
    # to be rewritten. The two halves are therefore coupled across two files —
    # see the option docs in modules/nixos/desktop/themes.nix, which point back
    # here.
    #
    # The directory is named `Next` but its metadata.json says
    # `Name: Hanabi` (Krystian Zajdel) — `Next` is KDE's name for "whatever the
    # current default is", not the artwork. Searching for a wallpaper called
    # Next finds nothing, which is confusing enough to be worth writing down.
    #
    # VERIFIED SAFE: the SDDM Breeze theme draws its own background from
    # share/sddm/themes/breeze and contains no reference to share/wallpapers,
    # so the login screen is unaffected. Only image files are removed; the
    # style, icons and colour schemes are untouched.
    #
    # overrideScope AND NOT `//`. This was tried the cheap way first and the
    # cheap way does not work; the reason is worth keeping, because `//` looks
    # obviously sufficient and is obviously wrong for a non-obvious reason.
    #
    # `kdePackages // { breeze = ...; }` shadows the attribute, so the stripped
    # Breeze lands in environment.systemPackages and the system path genuinely
    # loses its share/wallpapers directory. The chooser still listed the
    # wallpaper. It does not read the system path:
    #
    #   plasmashell is a makeBinaryWrapper around .plasmashell-wrapped, and that
    #   wrapper BAKES IN an XDG_DATA_DIRS assembled from plasma-workspace's own
    #   build closure. Read it back with:
    #       strings -a $(which plasmashell) | grep -o '/nix/store/.*-breeze-[0-9.]*'
    #
    # Shadowing an attribute changes nothing about what plasma-workspace was
    # BUILT against, so that wrapper kept pointing at the stock Breeze. The
    # closure path is short and entirely unavoidable:
    #
    #       plasma-workspace.drv -> kwin.drv -> breeze.drv    (nix why-depends)
    #
    # Rewriting Breeze therefore has to rewrite kwin and plasma-workspace too,
    # which is exactly what overrideScope does and exactly why it is expensive.
    #
    # VERIFIED at derivation level, before building: the only Breeze reachable
    # from plasma-workspace.drv is this stripped one.
    #
    # COST, measured, accepted deliberately: 67 derivations, 80.6 MiB fetched,
    # and ~12 genuine compiles — kwin, plasma-desktop, plasma-workspace,
    # powerdevil, kinfocenter, kdeplasma-addons, bluedevil, plasma-pa,
    # plasma-integration, plasma-browser-integration, breeze-gtk,
    # xdg-desktop-portal-kde. It RECURS: any nixpkgs bump that changes Breeze's
    # hash — a Qt bump is enough — invalidates all of them, so an ordinary
    # `nix flake update` can turn into an hour of compiling with no cache to
    # fall back on. That is the standing price of a chooser with one entry.
    #
    # Delete this whole block to get back the cached, upstream-built Plasma and
    # a chooser that lists Breeze's wallpaper alongside yours. Nothing else
    # depends on it; the configured wallpaper is set in themes.nix and does not
    # care what the chooser offers.
    kdePackages = prev.kdePackages.overrideScope (_kfinal: kprev: {
      breeze = kprev.breeze.overrideAttrs (old: {
        postInstall = (old.postInstall or "") + ''
          rm -rf "$out/share/wallpapers"
        '';
      });
    });
  };
}
