{ config, lib, ... }:

let
  cfg = config.arctic.apps.flatpak;
in
{
  options.arctic.apps.flatpak = {
    enable = lib.mkEnableOption ''
      declarative Flatpak.

      Needed here for one thing with no nixpkgs equivalent:
      org.vinegarhq.Sober, which is how Roblox runs on Linux. (`vinegar` in
      nixpkgs is the Roblox *Studio* wrapper, not Sober.)

      Everything installed by hand with `flatpak install` is invisible to this
      repo and dies with a wipe, which is exactly the reproducibility hole
      this closes
    '';

    apps = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "org.vinegarhq.Sober" ];
      description = "Flathub application IDs to keep installed.";
    };

    uninstallUnmanaged = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Remove any Flatpak or remote not declared above.

        This is what makes the declaration authoritative rather than additive,
        and it is the end state you want. Left off initially so that flipping
        it is a deliberate act — it WILL delete anything you installed by hand
        and forgot to list here, including its ~/.var/app data.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Sober and Cellar both claim Roblox links. With no default set, KDE picked
    # Cellar (2026-12-25). This is only the system default: Cellar's own setting
    # "Open the website's Play button" writes ~/.config/mimeapps.list, which wins.
    xdg.mime.defaultApplications = lib.mkIf (lib.elem "org.vinegarhq.Sober" cfg.apps) {
      "x-scheme-handler/roblox" = "org.vinegarhq.Sober.desktop";
      "x-scheme-handler/roblox-player" = "org.vinegarhq.Sober.desktop";
    };

    # ── NVIDIA GL for Flatpak apps ──────────────────────────────────────────
    # A Flatpak app never sees the host's NVIDIA userspace. It needs the
    # Flathub extension org.freedesktop.Platform.GL.nvidia-<driver version>,
    # matching the loaded kernel module EXACTLY. With none installed, every
    # Flatpak falls back to no GPU. Sober then dies with "couldn't find a
    # supported graphics device".
    #
    # Measured 2026-11-30, nixpkgs bump 595.112.07 -> 620.73.04: at boot,
    # flatpak-managed-install's uninstallUnused correctly REMOVED
    # GL.nvidia-595-112-07, and nothing installed the 620 one. A plain
    # `flatpak update` adds it, but update.onActivation is off (see below)
    # and update.auto is weekly. So every driver bump left Sober broken for
    # up to a week.
    #
    # Why a unit rather than adding the ID to `services.flatpak.packages`:
    # an explicitly installed runtime is PINNED by Flatpak, so uninstallUnused
    # would never remove the old one, and nix-flatpak's own cleanup only looks
    # at apps. Every bump would leave a ~300 MB extension behind. This unit
    # installs the matching extension and removes any other GL.nvidia-*, so
    # exactly one is present. It is ordered after nix-flatpak so the two
    # never run flatpak at the same time.
    #
    # It hangs off default.target, NOT multi-user.target. nix-flatpak's
    # flatpak-managed-install is itself After=multi-user.target, so a unit
    # that multi-user.target pulls in and that waits for nix-flatpak is a
    # cycle. Measured 2026-12-01: every boot logged "Found ordering cycle ...
    # Job flatpak-nvidia-gl.service/start deleted", so the unit never ran.
    # Hanging off default.target copies nix-flatpak's own ordering.
    systemd.services.flatpak-nvidia-gl =
      let
        want = "org.freedesktop.Platform.GL.nvidia-"
          + lib.replaceStrings [ "." ] [ "-" ] config.hardware.nvidia.package.version;
      in
      lib.mkIf config.arctic.gpu.nvidia.enable {
        description = "Keep the Flatpak NVIDIA GL extension matching the driver (${want})";
        wantedBy = [ "default.target" ];
        wants = [ "network-online.target" ];
        after = [
          "multi-user.target"
          "network-online.target"
          "flatpak-managed-install.service"
        ];
        path = [ config.services.flatpak.package ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # Flathub down, or not yet publishing the new driver's extension
          # (it lags nixpkgs by days at most): retry instead of failing the
          # boot quietly for a week.
          Restart = "on-failure";
          RestartSec = "10min";
        };
        unitConfig.StartLimitIntervalSec = 0;
        script = ''
          want=${want}
          installed=$(flatpak --system list --runtime --columns=application)
          if ! printf '%s\n' "$installed" | grep -qx "$want"; then
            flatpak --system install --noninteractive flathub "$want"
          fi
          for old in $(printf '%s\n' "$installed" | grep '^org\.freedesktop\.Platform\.GL\.nvidia-' | grep -vx "$want"); do
            flatpak --system uninstall --noninteractive "$old"
          done
          # An explicit `flatpak install` of a runtime also PINS it, and
          # uninstalling leaves the pin behind. Measured 2026-12-03: a pin for
          # GL.nvidia-620-73-04 remained after 620 was removed. Drop every
          # GL.nvidia pin except the current driver's.
          for pin in $(flatpak --system pin | grep 'Platform\.GL\.nvidia-' | grep -v "/$want/"); do
            flatpak --system pin --remove "$pin"
          done
        '';
      };

    services.flatpak = {
      enable = true;

      remotes = [
        {
          name = "flathub";
          location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
        }
      ];

      packages = cfg.apps;

      inherit (cfg) uninstallUnmanaged;
      uninstallUnused = cfg.uninstallUnmanaged;

      update.auto = {
        enable = true;
        onCalendar = "weekly";
      };

      # Not on activation: it would make every `nixos-rebuild switch` block on
      # network I/O against Flathub, and fail the rebuild when it is down.
      update.onActivation = false;

      restartOnFailure = {
        enable = true;
        restartDelay = "60s";
        exponentialBackoff = {
          enable = true;
          steps = 5;
          maxDelay = "30m";
        };
      };
    };
  };
}
