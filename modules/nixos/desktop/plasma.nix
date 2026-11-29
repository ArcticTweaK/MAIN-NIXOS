{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.desktop;

  greeterThemeName = "breeze-arctic";

  # Stock breeze's theme.conf is `type=image` with an absolute `background=`
  # pointing INSIDE breeze's own share/wallpapers — which overlays/default.nix
  # deletes to get "Hanabi" out of the wallpaper picker. The image then fails
  # to load and the greeter falls back to WHITE. That is a standing cost of
  # that overlay, not a Plasma bug, and this is the repair.
  #
  # `type=color` rather than re-pointing `background=` at another image: it
  # removes the dependency on any file outside this derivation, so the greeter
  # cannot go white again the next time a wallpaper moves. Checked against
  # Main.qml 6.8.2 before relying on it — `config.type != "image"` only forces
  # `blockUI`, whose sole effect is cancelling the 60s UI fade-out (the login
  # UI stays up instead of hiding), and it correctly hides WallpaperFader.
  #
  # --replace-fail, NOT --replace: if a future Plasma rewrites these keys, the
  # BUILD breaks loudly instead of silently handing back a white login screen.
  greeterPatched = cfg.greeterBackground != null || cfg.greeterUserList;

  greeterTheme = pkgs.runCommandLocal "sddm-${greeterThemeName}" { } (
    ''
      mkdir -p "$out/share/sddm/themes"
      cp -r ${pkgs.kdePackages.plasma-desktop}/share/sddm/themes/breeze \
        "$out/share/sddm/themes/${greeterThemeName}"
      chmod -R u+w "$out/share/sddm/themes/${greeterThemeName}"
      conf="$out/share/sddm/themes/${greeterThemeName}/theme.conf"
    ''
    + lib.optionalString (cfg.greeterBackground != null) ''
      substituteInPlace "$conf" \
        --replace-fail 'type=image' 'type=color' \
        --replace-fail 'color=#1d99f3' 'color=${toString cfg.greeterBackground}'
    ''
    + lib.optionalString cfg.greeterUserList ''
      substituteInPlace "$conf" \
        --replace-fail 'needsFullUserModel=false' 'needsFullUserModel=true'
    ''
  );
in
{
  options.arctic.desktop = {
    enable = lib.mkEnableOption "a graphical desktop";

    plasma = lib.mkEnableOption "KDE Plasma 6" // { default = true; };

    xserver = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run the X server alongside Wayland.

        Not required for a Wayland-only Plasma session — XWayland comes from
        plasma6 itself. Keep it on only if you want an X11 fallback session
        selectable at the SDDM greeter (useful when a driver update breaks
        Wayland). Turning it off shrinks the closure.
      '';
    };

    greeterBackground = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "#1b1e20";
      description = ''
        Solid background colour for the SDDM login screen, as `#rrggbb`.

        null leaves the stock `breeze` greeter exactly as shipped. Set it and
        this builds a patched copy of that theme (`${greeterThemeName}`) with
        `type=color`, and points SDDM at the copy — the original store path is
        read-only, so a copy is the only way to change a theme's own config.

        WHY THIS EXISTS, because it looks cosmetic and is not: stock breeze
        hard-codes an image background living inside breeze's share/wallpapers,
        and overlays/default.nix REMOVES that directory. A missing background
        image makes the greeter render WHITE — a blinding login screen on a
        machine themed dark everywhere else. Observed on arctic 2026-11-28.
        Leaving this null is therefore only correct on a host that is not
        running that overlay.

        Takes a colour and not a path deliberately: an image would re-create
        the same class of breakage the first time the file it names moves.
      '';
    };

    greeterUserList = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Make the login screen list the accounts as clickable avatars instead
        of asking you to TYPE a username.

        Stock breeze ships `needsFullUserModel=false`, which has a consequence
        that is invisible until the day a host has two accounts. Traced
        through the theme on arctic 2026-11-28:

          theme.conf needsFullUserModel=false
            -> SDDM supplies a PARTIAL user model
            -> Main.qml: `!userListModel.containsAllUsers` -> showUserList = false
            -> Login.qml: `showUsernamePrompt: !showUserList` -> a text box

        So the greeter silently becomes a username PROMPT pre-filled with the
        last user. On a single-user host that is indistinguishable from a
        normal login screen. On a multi-user host it is a trap: typing the
        second account's password without first clearing the username
        authenticates it against the FIRST account, and the only evidence is
        `pam_unix(sddm:auth): authentication failure ... user=<wrong one>` in
        the journal. It reads as "my password is wrong" and it is not.

        On, SDDM builds the full model and the avatar list appears (while the
        account count stays under `disableAvatarsThreshold`, default 7).

        Off by default: it is only a fix on a host that HAS more than one
        login, and it makes the greeter enumerate every account rather than
        just the last one — the stock default is the more private choice. Turn
        it on per host that has accounts to choose between
      '';
    };

    speech = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Text-to-speech (speech-dispatcher).

        plasma6 enables this by default, and it is the single largest thing in
        this system's closure that nothing here asked for: speech-dispatcher
        pulls mbrola, which pulls mbrola-voices at ~676 MB of recorded
        diphones. Nothing in this config speaks.

        Turn it back on if you want a screen reader (Orca), KDE's "Speak Text"
        actions, or any accessibility TTS — those genuinely need it, and 676 MB
        is a bad reason to go without if you do.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.plasma) {
    services.xserver.enable = cfg.xserver;

    services.displayManager.sddm = {
      enable = true;
      wayland.enable = true;
      theme = if greeterPatched then greeterThemeName else "breeze";
      autoNumlock = true;

      # Only meaningful alongside greeterUserList, and it is the other half of
      # that fix. Main.qml selects `userModel.lastIndex >= 0 ? lastIndex : 0`,
      # so with a remembered last user the greeter opens on WHOEVER LOGGED IN
      # LAST. Log into the play account once and the next login screen is
      # pointed at it, so typing the primary password there fails against the
      # wrong account — the identical confusion the user list was added to
      # end, just in the other direction. Measured on arctic 2026-11-28:
      # three failed `acct="roblox-play"` attempts at 18:28-18:29 that were
      # the primary user's password.
      #
      # False makes lastIndex -1, so the list always opens on index 0 — the
      # lowest uid, i.e. the primary account. The daily login becomes
      # deterministic and reaching the play account takes a deliberate click,
      # which is the right way round.
      settings.Users.RememberLastUser = lib.mkIf cfg.greeterUserList false;
    };

    services.desktopManager.plasma6.enable = true;

    # Orca is the real switch, not speechd. plasma6 sets `services.orca.enable`
    # to mkDefault true, and the orca module then turns on speechd itself — so
    # disabling speechd alone gets silently re-enabled and keeps the screen
    # reader installed anyway. Note orca is NOT in plasma6's `optionalPackages`,
    # so `environment.plasma6.excludePackages` does not reach it either.
    #
    # A plain assignment is enough here: it outranks the mkDefault upstream.
    services.orca.enable = cfg.speech;

    # Belt and braces, and the thing that actually drops mbrola-voices: orca is
    # the only reason speechd was on, but pin it so a future module quietly
    # enabling speechd cannot pull ~700 MB of diphones back in unnoticed.
    services.speechd.enable = lib.mkForce cfg.speech;

    # SDDM finds themes under ThemeDir, which NixOS points at
    # /run/current-system/sw/share/sddm/themes — i.e. systemPackages is how a
    # greeter theme becomes selectable at all.
    environment.systemPackages = with pkgs; [
      kdePackages.spectacle
    ]
    ++ lib.optional greeterPatched greeterTheme;
  };
}
