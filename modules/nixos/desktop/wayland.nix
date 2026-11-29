{ config, lib, ... }:

let
  cfg = config.arctic.desktop.wayland;
  nvidia = config.arctic.gpu.nvidia.enable;
in
{
  options.arctic.desktop.wayland = {
    enable = lib.mkEnableOption "Wayland session environment variables" // { default = true; };

    softwareCursor = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Draw the mouse cursor through the compositor instead of the GPU's
        hardware cursor plane (`KWIN_FORCE_SW_CURSOR`).

        FOR ONE SYMPTOM ONLY: the pointer acts as though it is somewhere other
        than where it is drawn — windows drag to the wrong place, clicks land
        off-target — on a ROTATED output. A hardware cursor is a separate
        scanout plane composited by the display engine, not by KWin, and on
        NVIDIA that plane does not always receive the output's rotation
        transform. The sprite is then placed in unrotated coordinates on a
        rotated panel, which is exactly the observed "hundreds of pixels off".

        WHY NOTHING DETECTS IT: the plane sits BELOW everything software can
        inspect. `kscreen-doctor` reads correct geometry, plasmashell reports
        correct screens, a screenshot composites correctly, and
        desktop/displays.nix's reconciliation unit sees nothing wrong and
        stands down — all while the cursor is visibly misplaced on the glass.
        Measured on arctic 2026-11-07: every one of those checks passed during
        an active fault. Do not read a clean check as a working cursor.

        COST: the cursor is composited with the rest of the frame, so it is
        drawn at the display's refresh rate rather than updated independently.
        On a 240 Hz panel this is imperceptible; on a loaded GPU it can make
        the pointer feel very slightly less immediate. That is the entire
        downside, and it is the standard remedy rather than a hack.

        Off by default: it is a workaround for a specific driver interaction,
        and a machine with no rotated output has no reason to pay for it.
      '';
    };
  };

  config = lib.mkIf (config.arctic.desktop.enable && cfg.enable) {
    environment.sessionVariables = {
      # Electron/Chromium apps: use Wayland natively instead of XWayland.
      NIXOS_OZONE_WL = "1";

      QT_QPA_PLATFORM = "wayland;xcb";
      GDK_BACKEND = "wayland,x11";

      # Some SDL2 titles pick X11 by default and get worse frame pacing.
      SDL_VIDEODRIVER = "wayland";
    }
    // lib.optionalAttrs cfg.softwareCursor {
      # Read by kwin_wayland at startup, so it has to be in the SESSION
      # environment — setting it in a shell profile is too late, the
      # compositor is already running by then.
      KWIN_FORCE_SW_CURSOR = "1";
    }
    // lib.optionalAttrs nvidia {
      __GL_GSYNC_ALLOWED = "1";
      __GL_VRR_ALLOWED = "1";
      LIBVA_DRIVER_NAME = "nvidia";

      # Deliberately NOT set here: MOZ_DISABLE_RDD_SANDBOX = "1".
      #
      # It was added to fix VA-API in Firefox, which is not installed. But Tor
      # Browser IS Firefox and does read it — so the only effect it ever had
      # was disabling the media-decode process sandbox in the one browser on
      # this machine where that sandbox matters most. Dead config that was
      # quietly a live regression.
      #
      # MOZ_ENABLE_WAYLAND went with it for the same reason: no Firefox, and
      # Tor Browser manages its own display backend.
    };
  };
}
