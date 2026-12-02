{ config, lib, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Discord: Equibop (Vesktop fork) with Equicord, declared through nixcord.
#
#  Why Equibop, re-checked 2026-11-30 against Vesktop, Legcord, Dorion,
#  WebCord and the official client. It keeps Vesktop's Wayland and venmic
#  screen-share-with-audio support, and on top of that ships Equicord's 380+
#  plugins. About a dozen of the plugins in use here exist ONLY in Equicord
#  (Questify, Declutter, FavoriteAnything, VoiceMessageTranscriber,
#  ClientSideBlock, BetterBlockedUsers, ...), so Vesktop would be a downgrade.
#  Legcord is lighter at idle (~120 vs ~159 MB RAM, one third-party
#  measurement) but has no equivalent plugin set.
#
#  Why nixcord: before this, all 47 enabled plugins and every client setting
#  lived only in ~/.config/equibop, invisible to the flake and lost on any
#  reinstall. Three consequences to know about:
#
#    1. IN-APP CHANGES DO NOT STICK. Both settings.json files are installed
#       from the store. Toggle a plugin in the app and it reverts on the next
#       launch or rebuild. Change it in the host's discord.nix and rebuild
#       instead. (Equibop rewrites its own file anyway, see `force` below.)
#    2. Equicord is PINNED. nixcord patches Equibop to load the Equicord it
#       built from source (Bun), replacing the self-updating
#       sessionData/equicord.asar. Equicord moves when the nixcord input moves
#       (`nix flake update nixcord`), never on its own.
#    3. The Equibop package itself is OUR nixpkgs' (useGlobalPkgs, nixcord's
#       default), so it moves with ordinary nixpkgs bumps.
#
#  Not touched: logins (sessionData), MessageLoggerData, window state
#  (state.json stays writable because no `state` is declared here).
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.discord;
in
{
  options.arctic.discord = {
    enable = lib.mkEnableOption "Equibop, with its Equicord plugins and settings declared";

    hardwareAcceleration = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Chromium GPU acceleration in Equibop: compositing, rasterisation and
        WebGL on the GPU instead of the CPU.

        On arctic it was found OFF on 2026-11-30 (`"hardwareAcceleration":
        false` in ~/.config/equibop/settings.json). The GPU process confirmed
        it, running with `--use-gl=disabled`. Nothing recorded why. It most
        likely dates from the display/NVIDIA debugging, which was later
        traced to other causes. If turning it on brings back flicker or blank
        windows, that is the finding: set this false here and record what
        broke.

        Deliberately NOT enabled alongside it: Equibop's separate
        `hardwareVideoAcceleration` and `hardwareVideoEncoding`. Electron picks
        the NVIDIA render node on this host (renderD129, PCI 01:00.0), and
        nvidia-vaapi-driver can only decode. It cannot encode at all, and
        Chromium is not its supported target (Firefox is). Both stay at
        Equibop's default (off) until someone measures them working.
      '';
    };

    plugins = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
      description = ''
        Equicord plugins, passed unchanged to nixcord's
        `programs.nixcord.config.plugins`. nixcord types and checks every
        attribute, so a misspelt plugin or setting is an evaluation error
        here, not a silently ignored key.

        Names are lowerCamelCase forms of the in-app plugin names
        (`MessageLogger` -> `messageLogger`, `CustomRPC` -> `customRpc`).
        Setting keys inside a plugin are Equicord's own names, unchanged.
        The `*API` plugins are not listed: Equicord enables them
        automatically when a plugin depends on them.

        This is a preference list, so it lives with the host
        (hosts/<name>/discord.nix), not here.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.nixcord = {
      enable = true;

      # nixcord manages the official client by default. Only Equibop here.
      discord.enable = false;

      equibop = {
        enable = true;

        # Equibop's own preferences: ~/.config/equibop/settings.json.
        # Keys checked against Equibop v3.3.4 src/shared/settings.d.ts.
        settings = {
          discordBranch = "stable";
          minimizeToTray = true;
          # 3.3.0 replaced the arRPC bridge with built-in Rich Presence. The
          # key kept its name and is still the on/off switch.
          arRPC = true;
          inherit (cfg) hardwareAcceleration;
          enableSplashScreen = false;
          splashTheming = false;
          # 3.3.0 inverted `customTitleBar` into `nativeTitleBar`. The old
          # file had customTitleBar = false, i.e. the native title bar.
          nativeTitleBar = true;
          spellCheckLanguages = [
            "en-US"
            "en"
          ];
          webRTCIPHandlingPolicy = "default";
        };
      };

      # Equicord's settings: ~/.config/equibop/settings/settings.json.
      # Only values that differed from Equicord's defaults on 2026-11-30 are
      # declared. Everything else stays at Equicord's default.
      config = {
        # The file is in the store and cannot update itself. See (2) above.
        autoUpdate = false;
        autoUpdateNotification = false;
        transparent = true;
        inherit (cfg) plugins;
      };

      # Real Equicord settings that nixcord's typed `config` does not model.
      extraConfig = {
        mainWindowFrameless = true;
        disableBackgroundOptimization = true;
      };
    };

    # Equibop does not leave its own settings.json alone: on 2026-12-01 03:22
    # it rewrote the file with ~20 default keys added, replacing the store
    # symlink with a regular file. Home-manager then had to back that file up
    # on every activation, but settings.json.hm-bak already existed from the
    # first switch, so activation aborted ("would be clobbered") on every
    # boot. `force` overwrites it without a backup, which is what a declared
    # file should do. The keys Equibop adds are its defaults, and it re-adds
    # them at runtime, so nothing is lost. (The Equicord settings file next to
    # it stayed a symlink. Equicord does not rewrite it.)
    home.file."${config.xdg.configHome}/equibop/settings.json".force = true;
  };
}
