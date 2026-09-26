{ lib, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  arctic — desktop workstation
#
#  This file is the machine's complete manifest. It should contain nothing but
#  `arctic.*` switches and host-specific facts; if you find yourself writing a
#  raw NixOS option here, that option probably wants to become an `arctic.*`
#  one in modules/nixos/ instead.
# ─────────────────────────────────────────────────────────────────────────────

{
  imports = [
    ./hardware.nix
    ./disko.nix # declares the TARGET layout; inert while useDisko = false
  ];

  arctic = {

    # ── Core ────────────────────────────────────────────────────────────────
    core = {
      # 50% of RAM, not a fixed 32G. This box has 31.2 GiB and the nix daemon
      # builds in /tmp — a fixed size at ~100% of RAM lets one large Electron
      # or Chromium build take the whole machine down with it.
      boot.tmpfsSize = "50%";

      nix = {
        # root ONLY. A trusted user can set post-build-hook/builders per
        # invocation (the daemon runs them as root) and import unsigned paths
        # into the store, which makes "trusted" a synonym for root.
        # nixos-rebuild is unaffected — it already runs under sudo.
        trustedUsers = [ "root" ];

        permittedInsecurePackages = [
          # Required by pkgs.ventoy-full-qt, which ships prebuilt binary blobs
          # (nixpkgs#404663). Accepted knowingly: it is only ever run manually
          # to write a bootable USB stick.
          #
          # olm-3.2.16 used to be listed here too and was verified absent from
          # the system closure — nothing needed it. Every entry in this list
          # needs a comment like this one, or it outlives its reason.
          #
          # The version is part of the string, so every nixpkgs bump that moves
          # ventoy breaks the rebuild until this line is bumped with it. That is
          # the mechanism working as intended: it forces the exception to be
          # re-granted deliberately rather than inherited forever.
          # 1.1.12 -> 1.1.17 on the 2026-09-17 flake update.
          "ventoy-qt5-1.1.17"
        ];
      };

      locale = {
        timeZone = "America/New_York";
        defaultLocale = "en_US.UTF-8";
      };

      users.primary = {
        name = "arctic";
        description = "arctic";

        # NixOS silently DROPS groups that do not exist, so a wrong entry here
        # fails open and looks like it worked. Every group below is asserted
        # to exist by something this config actually enables.
        extraGroups = [
          "wheel" # sudo
          "networkmanager"
          "video"
          "render"
          "audio"
          "input"
          "i2c" # <- hardware.i2c.enable (DDC/CI monitor control)
          "dialout" # serial devices (Pico)
          "tor" # <- services.tor.enable
          "wireshark" # <- programs.wireshark.enable
          "ydotool" # <- programs.ydotool.enable
          "kvm"
          "libvirtd" # root-equivalent: can pass through arbitrary host devices

          # No `docker` group. It was root-equivalent by design and is not
          # needed by rootless podman, which is what replaced it.
        ];

        # FIXME(commit 3): replaced with a sops-provided hashedPasswordFile.
        #
        # null, NOT "". The empty string is not "unset" — it declares an EMPTY
        # PASSWORD, which let anyone at the physical console get a shell as
        # this wheel/libvirtd user. mutableUsers = true means the password set
        # via `passwd` is untouched by this change.
        hashedPassword = null;
      };

      packages.database = true; # postgresql
      hardware.android = true; # adb / fastboot / MTP udev
    };

    # ── Desktop ─────────────────────────────────────────────────────────────
    desktop = {
      enable = true;
      plasma = true;
      xserver = true; # keeps an X11 fallback session at the SDDM greeter
      audio.lowLatency = true;

      # Theme ASSETS. The selection lives in arctic.plasma.theme.* at the
      # bottom of this file — a theme needs both halves or Plasma silently
      # falls back to Breeze.
      themes = {
        icons = true; # Papirus (selected) + candy-icons
        cursors = true; # WhiteSur-cursors (selected)

        # The Sweet family as nixpkgs has it — base Sweet-Dark only. It does
        # NOT contain the Ambar Blue variants this desktop actually uses, so
        # this is on for the Kvantum styles and as the closest packaged
        # fallback, not because it reproduces the current look.
        sweet = true;

        # Full WhiteSur KDE set, matching the WhiteSur cursors already in use.
        whiteSur = true;

        # The Ambar Blue set and the splash, committed to pkgs/ because
        # nixpkgs does not have them. This is what the theme selection at the
        # bottom of this file actually resolves against.
        vendored = true;
      };
    };

    gpu.nvidia = {
      enable = true;
      open = true; # RTX 3070 Ti is Ampere — open module is correct
      branch = "stable";
      vaapi = true;
    };

    # ── Gaming ──────────────────────────────────────────────────────────────
    gaming = {
      enable = true;
      steam.protonGE = true;
      launchers.minecraft = true;
      launchers.wine = true;
      peripherals.wooting = true;
      peripherals.pico = true;
      peripherals.logitech = true; # Unifying receiver 046d:c547, see plasma.input.mice
    };

    # ── Network ─────────────────────────────────────────────────────────────
    network = {
      # Fresh MAC per WiFi association. "stable" was still a persistent
      # per-SSID identifier that every AP could log and correlate.
      # Ethernet stays permanent: the cable already identifies the location,
      # and randomising it breaks DHCP reservations for nothing.
      manager.wifiMacAddress = "random";
      manager.ethernetMacAddress = "permanent";

      dns = {
        enable = true;
        provider = "quad9";
        overTls = true; # strict: encrypted or it does not resolve
        dnssec = true; # strict, NOT allow-downgrade
        mdns = true; # LocalSend + network printers
        llmnr = false;
      };

      firewall = {
        backend = "nftables";
        localsend = true; # opens TCP+UDP 53317

        # No extra rules at all. Both rules that used to be here were
        # deletable rather than translatable: the docker0 blanket ACCEPT went
        # with docker, and the ESTABLISHED,RELATED accept was redundant —
        # every NixOS firewall backend already does that in the input chain.
      };

      tor.enable = true; # SOCKS5 on 127.0.0.1:9050 for proxychains/torsocks

      # VPN is the Proton GUI app, not a declarative tunnel — see the comment
      # in modules/nixos/network/default.nix for why.

      tools = {
        enable = true;
        capture = true; # creates the wireshark group + setcap dumpcap wrapper
        scanning = true;
      };

      # GTA V Online refuses to connect through these BattlEye endpoints on
      # Linux; blackholing them is the standard workaround.
      extraHosts = ''
        0.0.0.0 paradise-s1.battleye.com
        0.0.0.0 test-s1.battleye.com
        0.0.0.0 paradiseenhanced-s1.battleye.com
      '';
    };

    # ── Security ────────────────────────────────────────────────────────────
    security = {
      kernel = {
        hardenSysctl = true;
        hardenParams = true;
        blacklistModules = true;
        ipv6PrivacyExtensions = true;

        # This box has been on Ethernet since it was built. Blacklisting the
        # two radio drivers is what Plasma's airplane mode only appears to do:
        # that toggle left hci0 powered, because it reaches Bluetooth through
        # a bluetoothd this host does not run. Reversible without a rebuild —
        # see the option docs. Note this makes manager.wifiMacAddress below
        # inert; it is kept so the policy is still recorded for other hosts.
        disableRadios = true;

        # 16 = sync only. NOT 0: with NVIDIA + Wayland, Alt+SysRq is the only
        # clean way out of a wedged compositor, and cutting power to btrfs is
        # worse than the threat sysrq=0 defends against.
        sysrq = 16;

        # The one hardening param that shows up in frametime graphs. Try it
        # and A/B the 1% lows in MangoHud before leaving it on.
        initOnFree = false;
      };

      sudo.harden = true;
      gpg.enable = true;

      secrets = {
        enable = true;

        # ON. Both preconditions are met:
        #   1. secrets/arctic.yaml holds real yescrypt hashes for
        #      arctic-password and root-password (verified $y$j9T$..., 73 ch)
        #   2. /var/lib/sops-nix/key.txt is in place, 0600 root
        #
        # On a fresh install the hash SEEDS the account at creation; with
        # users.mutableUsers = true it is not re-asserted afterwards, so
        # `passwd` still works and survives every rebuild.
        managePasswords = true;
      };

      # OFF, and this is the honest setting rather than a downgrade.
      #
      # AppArmor only loads profiles from security.apparmor.policies;
      # security.apparmor.packages merely adds an #include search path and
      # loads nothing, and upstream apparmor-profiles are keyed on FHS paths
      # (/usr/bin/firefox) that do not exist on NixOS. So `enable = true` with
      # no policies confined NOTHING while looking like coverage.
      #
      # Landlock — which modern applications actually use — is active either
      # way. Turn this on only together with real, hand-written policies.
      apparmor.enable = false;

      audit.enable = true; # now includes the auditd daemon
      clamav.enable = true; # updater + weekly scan, no resident daemon

      # ON. This replaces systemd-boot with lanzaboote, which signs the kernel,
      # initrd and stub with keys generated on this machine — so firmware
      # refuses to boot anything not built here. It is what closes the
      # evil-maid gap LUKS leaves open: /boot is unencrypted, so an attacker
      # with physical access could otherwise swap in a kernel that captures the
      # passphrase.
      #
      # Verified safe with the NVIDIA module on THIS running kernel (6.12.100):
      #     zcat /proc/config.gz | grep -E 'LOCKDOWN|MODULE_SIG'
      #     # CONFIG_MODULE_SIG is not set
      #     # CONFIG_SECURITY_LOCKDOWN_LSM is not set
      # With no lockdown LSM there is nothing for Secure Boot to trigger, so the
      # unsigned out-of-tree module keeps loading. This is the failure everyone
      # else hits and it cannot happen here.
      #
      # Enrollment still needs ONE trip into firmware — see README.md phase 6.
      # Until that trip, autoProvision keeps allowUnsigned on, so the machine
      # boots normally with Secure Boot still disabled and nothing is at risk.
      #
      # BACK UP /var/lib/sbctl once enrolled. It is not in git and not
      # recoverable; losing it with Secure Boot enforcing means clearing the
      # keys in firmware. Do NOT flash a BIOS update afterwards — that clears
      # NVRAM and undoes the enrollment.
      secureboot = {
        enable = true;
        autoProvision = true;
        includeMicrosoftKeys = true; # GPU option ROMs are signed by the MS CA

        # OFF: this board's TPM has no free NV index, so systemd-pcrlogin@
        # fails for every UID once measured boot is active. Nothing here reads
        # those measurements. See the option docs for the full error.
        measureUserRecords = false;
      };

      # fail2ban and usbguard are gone entirely. fail2ban's only jail was
      # sshd and this host runs no sshd; usbguard was disabled and had both
      # policies set to "allow", so it would have blocked nothing either way.

      tools = {
        enable = true;
        crypto = true;
        proton = true;
        opsec = true;
        audit = true;
        offensive = true;
      };
    };

    # ── Virtualisation ──────────────────────────────────────────────────────
    virt = {
      podman.enable = true;
      podman.dockerCompat = true; # `docker` and `docker compose` still work
      libvirt.enable = true;
    };

    # ── Applications ────────────────────────────────────────────────────────
    apps = {
      flatpak = {
        enable = true;
        apps = [
          # The whole reason Flatpak is here — Roblox. Not in nixpkgs, and
          # `vinegar` is the Studio wrapper, not this.
          "org.vinegarhq.Sober"

          "com.github.tchx84.Flatseal" # per-app permission editor
          "io.github.flattool.Warehouse" # flatpak data management
          "tv.plex.PlexDesktop"
        ];

        # On. Audited 2026-08-01: the installed set was exactly the four above,
        # so taking authority here removed nothing. It now also prunes unused
        # runtimes (the module ties uninstallUnused to this), which is the only
        # thing that ever grows /var/lib/flatpak unattended.
        #
        # Consequence to keep in mind: `flatpak install` from a terminal is now
        # temporary — the next rebuild reverts it, along with its ~/.var/app
        # data. Add the app ID to the list above instead.
        uninstallUnmanaged = true;
      };

      browsers = {
        enable = true;

        # OFF since 2026-09-17. The 0-unstable-2026-06-05 build nixpkgs now
        # pins carries CVE-2026-58592, and nothing here is worth granting a
        # browser an insecure-package exception for: Ladybird was on for the
        # novelty of a third rendering engine, brave is the browser actually
        # used, and a CVE in an engine whose entire job is parsing hostile
        # input from the network is the one place not to make an exception.
        #
        # Turn back on once nixpkgs carries a build past the fix — the pin is
        # the date in the version string, so check that it has moved.
        ladybird = false;
      };
      dev = {
        enable = true;
        editors = true;
        dotnet = true;

        # Pinokio. Added 2026-09-17. The launcher is pinned by the store path;
        # everything it goes on to install is not — see the option docs.
        ai = true;
      };
      media = {
        enable = true;
        creation = true;
        server = true;
        torrent = true;
      };
      office.enable = true;
      utilities = {
        enable = true;
        usbTooling = true;
        automation = true;

        # Zoom. Turned on 2026-08-02 for a meeting later that week. This is a
        # dated exception, not a standing part of the desktop — zoom-us is
        # unfree and proprietary, and the module keeps it off by default for
        # exactly that reason. Set back to false once the meeting has passed.
        meetings = true;
      };
      reverseEngineering.enable = true;
    };

    # ── Disk ────────────────────────────────────────────────────────────────
    disk = {
      # THE reinstall flip. false = today's ext4 machine (./filesystems.nix).
      # Set true in the commit you install FROM, then delete filesystems.nix.
      # Do not `nixos-rebuild switch` with this true on the old disk.
      useDisko = true;

      # Staged. Path list written while the live machine was still observable.
      # wipeHome stays false even when this is turned on: /home is its own
      # subvolume, so wiping / alone already proves the config is complete
      # without putting a 119 GB Steam library and a decade of app state
      # behind a list I have to get exactly right.
      impermanence = {
        enable = false;
        wipeHome = false;
      };
    };
  };

  # ── home-manager: per-user overrides for this host ──────────────────────────
  home-manager.users.arctic.arctic = {
    dev.git.userEmail = "arctictweak@gmail.com";
    terminal.kitty.fontSize = lib.mkDefault 19;

    # ── KDE Plasma ────────────────────────────────────────────────────────────
    #  Captured from the live desktop, so applying this is a no-op — it takes
    #  ownership of settings that were already true rather than changing them.
    #  Every key not named here still belongs to System Settings; see the
    #  overrideConfig note in modules/home/desktop/plasma.nix.
    plasma = {
      theme = {
        # NO lookAndFeel. Deliberate, and the reason is the whole shape of this
        # block: this desktop does not run one Global Theme, it runs a Sweet
        # Ambar Blue mix assembled part by part. Declaring a Global Theme would
        # re-apply it on top and undo the parts below — which is exactly what
        # kept happening by hand (see EMPYREAN.md §10, "why your theme resets").
        #
        # ── PACKAGED (survives a reinstall) ─────────────────────────────────
        iconTheme = "Papirus"; # <- desktop/themes.nix, themes.icons
        soundTheme = "freedesktop"; # <- ships with Plasma

        # ── VENDORED (committed to this repo, so also reproducible) ─────────
        #  nixpkgs has no Ambar Blue: `sweet-nova` ships only the base
        #  Sweet-Dark set, and `sweet`/`ant-theme` were removed outright when
        #  gtk-engine-murrine went with GTK 2. So these four live in pkgs/ and
        #  install through desktop/themes.nix `themes.vendored`.
        #
        #  Each name below has to match a directory that package installs —
        #  Plasma does not error on a missing theme, it falls back to Breeze.
        colorScheme = "SweetAmbarBlue"; # <- pkgs/sweet-ambar-blue
        plasmaStyle = "Sweet-Ambar-Blue"; # <- pkgs/sweet-ambar-blue
        splashScreen = "SimpleTuxSplash-Plasma6"; # <- pkgs/simpletux-splash

        windowDecoration = {
          # Aurorae is the SVG decoration engine; the theme name carries the
          # `__aurorae__svg__` prefix KWin writes for engine-loaded themes.
          # Lowercase `ambar` here vs capitalised in plasmaStyle is upstream's
          # own inconsistency, taken from each metadata.desktop. Not a typo.
          library = "org.kde.kwin.aurorae.v2";
          theme = "__aurorae__svg__Sweet-ambar-blue"; # <- pkgs/sweet-ambar-blue
        };

        # Not set: widgetStyle (Application Style). kdeglobals currently has no
        # such key, meaning Plasma's built-in default is in force. Both Sweet
        # and WhiteSur ship Kvantum styles if you want to change that — turn on
        # the family in desktop/themes.nix and name it here.

        # Per-screen wallpaper, indexed by Plasma SCREEN NUMBER (not connector).
        # Verified against this machine with `kscreen-doctor -o`:
        #
        #   screen 0 = DP-3, priority 1, 2560x1440@240, rotation normal
        #              -> the main monitor. basement.jpg
        #   screen 1 = DP-4, priority 2, 2560x1440@165, rotation 8 (270°),
        #              geometry 0,0 1440x2560 -> the vertical panel on the LEFT.
        #              blackhole-abyss, whose 3838x7890 is natively portrait.
        #
        # If the wallpapers ever swap monitors the priorities changed — re-run
        # kscreen-doctor and reorder this list rather than editing anything else.
        wallpaper = [
          ../../assets/wallpapers/basement.jpg
          ../../assets/wallpapers/blackhole-abyss-wallpaper.jpg
        ];
      };

      cursor = {
        # Packaged: whitesur-cursors, via desktop/themes.nix `themes.cursors`.
        # This one IS reproducible — the package name and the theme directory
        # it installs (share/icons/WhiteSur-cursors) have to keep matching.
        theme = "WhiteSur-cursors";
        size = 24;
      };

      fonts = {
        family = "Noto Sans";
        monospace = "JetBrainsMono Nerd Font"; # matches kitty + fonts.nix
        size = 10;
      };

      input = {
        mice = [
          {
            # A wireless Logitech: libinput sees the RECEIVER, so that is what
            # the settings key is built from. Confirm after any dongle change:
            #     grep '^\[Libinput' ~/.config/kcminputrc
            name = "Logitech USB Receiver";
            vendorId = "046d"; # 1133 decimal, as kcminputrc writes it
            productId = "c547"; # 50503 decimal

            sensitivity = 0.0; # dead centre of the System Settings slider

            # Flat, i.e. no mouse acceleration: pointer distance stays a fixed
            # multiple of mouse distance regardless of how fast you move. This
            # is the setting that keeps aim consistent in games — do not change
            # it to "default" without meaning to.
            accelerationProfile = "none";
          }
        ];

        # SDDM already does autoNumlock (modules/nixos/desktop/plasma.nix);
        # this is the session's, and they want to agree.
        keyboard.numlockOnStartup = "on";
      };

      behavior = {
        # 0.75 = animations at 3/4 duration. Visible feedback kept, latency cut.
        animationSpeed = 0.75;
        doubleClickInterval = 200;
      };

      kwin = {
        virtualDesktops = {
          number = 1;
          rows = 1;
        };
        tilingPadding = 4;

        # Off. Alt+Tab and the Meta+N task manager bindings already do this,
        # and it fires by accident during fast mouse movement in games.
        effects.shakeCursor = false;
      };

      # This machine is a desktop that is either in use or off, and it is the
      # LUKS passphrase that actually protects it at rest — an idle timer adds
      # interruption without adding much.
      screenLocker = {
        autoLock = false;
        lockOnResume = false;
      };

      extraSettings = {
        # kdeglobals has no plasma-manager wrapper for these two, and they are
        # what makes "Open Terminal Here" in Dolphin open kitty.
        kdeglobals.General.TerminalApplication = "kitty";
        kdeglobals.General.TerminalService = "kitty.desktop";
      };
    };
  };
}
