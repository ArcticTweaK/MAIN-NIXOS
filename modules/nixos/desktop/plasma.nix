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
      # The greeter tries to load the image even when it draws a colour.
      sed -i 's|^background=.*|background=|' "$conf"
    ''
    + lib.optionalString cfg.greeterUserList ''
      substituteInPlace "$conf" \
        --replace-fail 'needsFullUserModel=false' 'needsFullUserModel=true'

      # Read the username off the clicked delegate at submit time instead of
      # through `userList.selectedUser`. That property is a binding in
      # plasma-workspace's UserList.qml (`(currentItem as UserDelegate).userName`)
      # which THROWS when an avatar is clicked, and a binding that throws keeps
      # its previous value — so the highlight moves and the old name is sent.
      # Full trace in the greeterUserList option description. The console.info
      # line puts the name actually submitted (never the password) in the
      # journal, so the fix is checkable after every login.
      substituteInPlace "$out/share/sddm/themes/${greeterThemeName}/Login.qml" \
        --replace-fail \
          'const username = showUsernamePrompt ? userNameInput.text : userList.selectedUser' \
          'const username = showUsernamePrompt ? userNameInput.text : ((userList.currentItem && userList.currentItem.userName) || ""); console.info("breeze-arctic: login submitted for", JSON.stringify(username), "at list index", userList.currentIndex)'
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
        it on per host that has accounts to choose between.

        THE LIST HAS A SECOND TRAP, and this option patches it too. Stock
        Login.qml takes the username from `userList.selectedUser`, a binding
        in plasma-workspace 6.8.2's UserList.qml:

          selectedUser: currentItem ? (currentItem as UserDelegate).userName : ""

        On this host, clicking any avatar other than the preselected one makes
        that binding throw `UserList.qml:32: TypeError: Cannot read property
        'userName' of null`. A QML binding that throws KEEPS ITS OLD VALUE: the
        highlight moves to the account you clicked, while the login request
        still carries the preselected name. Correlated over every greeter in
        the journal on arctic, 2026-11-28 to 2026-11-29: the three greeters
        with no TypeError authenticated the right account on the first try;
        all five greeters WITH it sent the wrong `user=` to pam_unix for 1–3
        attempts. That includes clicking roblox-play from the switch-user
        greeter and landing in arctic's session, plus the long-standing
        "arctic needs 2–4 password attempts" symptom, which is this bug
        and not numlock. Why the `as` cast yields null was not established.
        The patch removes the dependency instead of explaining it: Login.qml
        reads `currentItem.userName` itself, with no cast, at submit time.

        Verify after any login with
          journalctl -b -t sddm-greeter-qt6 | rg 'breeze-arctic: login'
        which logs the submitted username and list index (never the password).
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

      # Only meaningful alongside greeterUserList. Main.qml selects
      # `userModel.lastIndex >= 0 ? lastIndex : 0`, so with a remembered last
      # user the greeter opens on WHOEVER LOGGED IN LAST. False makes
      # lastIndex -1, so the list always opens on index 0 (the lowest uid,
      # i.e. the primary account). The daily login is then deterministic, and
      # reaching the play account takes a deliberate click, which is the
      # right way round.
      #
      # CORRECTION 2026-11-29: this was first added to explain three failed
      # `user=roblox-play` attempts at 2026-11-28 18:28-18:29, read at the
      # time as the primary password typed at a preselected play account.
      # The journal shows the selectedUser TypeError in that greeter at
      # 18:28:44, before the first attempt. Those failures were the Login.qml
      # bug patched in greeterTheme above, not a preselection problem. The
      # setting stays for determinism; it was never the fix.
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
