{ lib, pkgs, ... }:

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

      # Three entries in the boot menu, matching the three generations kept
      # below. The ESP is 1 GB and every entry is a signed kernel+initrd
      # bundle, so this is the half that actually constrains /boot.
      boot.configurationLimit = 3;

      nix = {
        # root ONLY. A trusted user can set post-build-hook/builders per
        # invocation (the daemon runs them as root) and import unsigned paths
        # into the store, which makes "trusted" a synonym for root.
        # nixos-rebuild is unaffected — it already runs under sudo.
        trustedUsers = [ "root" ];

        # Keep three system generations, no more. Chosen deliberately on
        # 2026-11-03 over the stock age rule, which had been letting a week of
        # daily rebuilds pile up.
        #
        # keepDays is NULL on purpose, not forgotten: with both rules armed,
        # whichever is stricter wins on any given day and the retention you
        # actually get stops being predictable from reading this file. One
        # policy, stated once.
        #
        # The trade, stated plainly: three is a thin rollback window. A bad
        # build plus two more rebuilds and the last generation known to boot is
        # gone — which on this host means the last one known to boot UNDER
        # SECURE BOOT. Disk is not the constraint that forced this (710 GB
        # free); tidiness is. Raise it if a rebuild ever strands you.
        gc = {
          keepGenerations = 3;
          keepDays = null;
        };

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
          # ventoy breaks the rebuild until this line is bumped with it.
          #   1.1.12 -> 1.1.17   2026-09-17 flake update
          #   1.1.17 -> 1.1.18   2026-10-21 flake update
          # Three breakages in five weeks says the "deliberate re-grant" this
          # was supposed to force is not happening — the version gets bumped to
          # clear the error, which is inheritance with extra steps. If it goes
          # again, derive the string from the package version in core/nix.nix
          # instead of hardcoding it here, and keep the judgement in the
          # usbTooling toggle where it belongs.
          "ventoy-qt5-1.1.18"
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
          "gamemode" # <- programs.gamemode.enable; without it polkit refuses its CPU tuning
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

      # Disposable play account, added 2026-11-28. Keeps Roblox/Sober — a
      # closed-source client this config cannot audit — out of /home/arctic
      # and out of the primary user's ~/.var/app, so its credentials and app
      # state are not mine. Gets NO groups; see the option docs for why each
      # omission matters.
      #
      # Deliberately NOT a security sandbox: same kernel, same GPU driver.
      # It protects my FILES, not the machine. Delete it with the README
      # runbook whenever it has served its purpose.
      users.isolated = {
        # Was roblox-play (2026-11-28). Renamed 2026-12-01 to a plain Linux
        # name. A rename is a NEW account (new uid, empty home), so the old
        # /home/roblox-play had to be removed by hand. Wiped routinely with
        # `sudo reset-sandbox`.
        sandbox = {
          description = "Sandbox";
          # The uid it was created with on 2026-12-01 (`id -u sandbox`).
          # Pinned because isolation.blockLoopback matches the number.
          uid = 1002;
          packages = [
            (pkgs.writeShellApplication {
              name = "mk-install-both";
              runtimeInputs = with pkgs; [
                bash
                coreutils
                curl
                openssl
                zstd
              ];
              text = ''
                if [[ $(id -un) != sandbox || ''${HOME:-} != /home/sandbox ]]; then
                  echo 'Run mk-install-both from the sandbox account.' >&2
                  exit 1
                fi

                installer=$(mktemp)
                trap 'rm -f -- "$installer"' EXIT
                curl --fail --silent --show-error --location \
                  --proto '=https' --proto-redir '=https' \
                  --output "$installer" https://mkcheats.com/install.sh
                bash "$installer" install --apps=both --no-deps
              '';
            })
          ];
        };
      };

      # Added 2026-12-02. The sandbox runs closed-source third-party
      # binaries (Sober, mk). The full check found two holes that home mode
      # 700 does not cover: a VSCodium Five Server on 127.0.0.1:5500 was
      # serving a workspace to any local uid, and a Flatpak install inside
      # the sandbox prompted for (and got) arctic's password. See both
      # option docs for the mechanism and the test.
      users.isolation = {
        blockLoopback = true;
        blockAdminPrompts = true;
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

      # black login screen, matching the black desktop wallpaper. NOT
      # cosmetic: the stock greeter was rendering WHITE because the Breeze
      # wallpaper override in overlays/default.nix deletes the image its
      # theme.conf points at. Set 2026-11-28 — see the option docs.
      greeterBackground = "#000000";

      # ON since 2026-11-28, the day the second account was added
      # (roblox-play then, sandbox since 2026-12-01). Without it the
      # greeter is a username TEXT BOX pre-filled with the last user, so the
      # second account's password gets checked against the first one and the
      # greeter just says the password is wrong. See the option docs.
      greeterUserList = true;

      # Composite the cursor instead of using the GPU's hardware cursor plane.
      #
      # ON because of DP-4, the 270°-rotated panel. On 2026-11-07 the pointer
      # was landing far from where it was drawn on that screen while EVERY
      # software check reported a correct layout: kscreen-doctor geometry,
      # plasmashell's screenGeometry, the desktop-to-screen mapping, a
      # full-desktop screenshot, and the reconciliation unit, which saw nothing
      # wrong and correctly did nothing. A hardware cursor is a separate
      # scanout plane below all of that, and the NVIDIA display engine does not
      # reliably apply the output's rotation to it.
      #
      # Costs an independently-updated cursor; it now redraws with the frame.
      # Imperceptible at 240/165 Hz. Turn off to re-test after a driver bump —
      # currently 595.112.07 on an RTX 3070 Ti.
      wayland.softwareCursor = true;

      # ── Monitor layout ────────────────────────────────────────────────────
      #  Declared here because EDID hashes and connector names are facts about
      #  THIS pair of panels and meaningless anywhere else. Both halves of the
      #  display-race fix read this one list: the greeter config (system) and
      #  the reconciliation unit (home). See modules/nixos/desktop/displays.nix
      #  for the diagnosis of the race itself.
      #
      #  Values copied out of a WORKING ~/.config/kwinoutputconfig.json on
      #  2026-11-02, not hand-written. ORDER MATTERS — KWin's "setups" section
      #  references these by index, so append, never insert.
      displays = {
        enable = true;
        reconcile = true; # the safety net; see the option docs for retiring it

        outputs = [
          {
            # The main monitor. AOC, landscape, 240 Hz.
            connectorName = "DP-3";
            edidHash = "9f7aa6e0654c4fd7cff411a5427c7ebe";
            edidIdentifier = "AOC 46160 2716 49 2025 0";
            transform = "Normal";
            width = 2560;
            height = 1440;

            # y = 1120, NOT 0. This bottom-aligns the landscape panel with the
            # portrait one beside it (1120 + 1440 = 2560), which is what makes
            # the cursor cross between them at the right height. Looks like a
            # magic number; it is the one value that makes the two screens line
            # up physically.
            x = 1440;
            y = 1120;
            priority = 1; # primary -> Plasma screen 0

            # Already Never in KWin's own config, and this panel has never
            # shown the shift. Stated rather than left to the default so the
            # contrast with DP-4 below is visible in one place.
            vrrPolicy = "Never";
          }
          {
            # The vertical panel on the LEFT. Gigabyte, physically rotated, so
            # a native 2560x1440 presents as 1440x2560.
            connectorName = "DP-4";
            edidHash = "636b06730d97583e71399f76c6571171";
            edidIdentifier = "GBT 12806 16843009 34 2021 0";

            # KWin's vocabulary. kscreen-doctor calls this same rotation
            # "right" and reports it as "Rotation: 8" — three names for one
            # thing, which is why the module maps between them.
            transform = "Rotated270";
            width = 2560; # native, BEFORE rotation
            height = 1440;
            x = 0;
            y = 0;
            priority = 2; # -> Plasma screen 1

            # THE CURRENT SUSPECT for the intermittent image shift on this
            # panel. KWin had it on Automatic here and Never on DP-3, and that
            # was the only configuration difference between the monitor that
            # fails and the one that never has — everything else, mode included,
            # read identically on a good boot and a bad one.
            #
            # Greeter-side only; the session value must also be set in System
            # Settings -> Display -> Adaptive Sync. See the option docs.
            # Unproven: the fault is intermittent and cleared by a cold boot, so
            # confirming this needs a run of normal use, not a single test.
            vrrPolicy = "Never";
          }
        ];
      };

      # Added 2026-10-05, for AirPods. Paired with disableBluetooth = false
      # above — both halves or neither, and the module asserts it.
      #
      # Everything else is left at the module defaults on purpose, and the
      # defaults are the interesting part:
      #   powerOnBoot         false — stack present, radio quiet until asked
      #   batteryReporting    true  — BlueZ Experimental, the only way the
      #                               headset battery reaches the Plasma applet
      #   autoSwitchToHeadset false — keeps AAC quality instead of dropping to
      #                               HFP the moment anything opens a mic
      # Turn the last one on if you want the AirPods microphone.
      bluetooth.enable = true;

      # Theme ASSETS. The selection lives in arctic.plasma.theme.* at the
      # bottom of this file — a theme needs both halves or Plasma silently
      # falls back to Breeze.
      themes = {
        icons = true; # Papirus (selected) + candy-icons
        cursors = true; # WhiteSur-cursors (selected)

        # Both OFF: this desktop uses one solid-black wallpaper and the picker
        # should show that and nothing else. These are the only two of the
        # three stock sources that can be removed without rebuilding a
        # load-bearing package — `Next` from breeze stays, and is the one
        # remaining entry beside the black one.
        stockWallpapers = false; # drops 38 from plasma-workspace-wallpapers
        whiteSurWallpapers = false; # drops the 3 inside whitesur-kde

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

      # Held at 595.112.07, the `production` driver of nixpkgs 1c89083 (26.11).
      # The 27.05 bump moved `stable` to 620.73.04, and on 2026-12-01 that
      # driver broke the display:
      #   - boots -2 and -1 black-screened: "nvidia-modeset: Lost display
      #     notification", after which the greeter never drew
      #   - boot 0 got "Flip event timeout on head 0/1" plus kernel WARN
      #     traces, then recovered after ~3 s
      #   - Switch User: the second greeter's kwin_wayland crashed at once
      #     (KCrash), so the screen stayed black
      # Across 4 boots on 595 there were zero such errors, and Switch User
      # worked (boot of 2026-11-29 21:12). Drop this pin once a newer
      # `stable` passes a cold boot plus a Switch User.
      pinnedDriver = {
        version = "595.112.07";
        sha256_64bit = "sha256-Gjjs1Tii2mIypzMBhAY69Z6fyUbJCMylVb0HkJhIufA=";
        openSha256 = "sha256-nQnXGCcvo4i7eGaVft3Xc9dRUPPH0v9Zi87cfI4i/Ys=";
        settingsSha256 = "sha256-2bWSou/9J3EojhSRXBol/+yGGu2XZ6EuCptb5qXHM14=";
        persistencedSha256 = "sha256-cGMEUXN7WPu822zZDLTSu6Owj8VXG4PNmhe9oKqMMKI=";
      };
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

        # On 2026-12-01, to catch the Switch User greeter's kwin_wayland
        # crash, which until then left no trace beyond one KCrash line. Kept
        # on permanently afterwards: backtrace-only beats "off", which still
        # let services drop raw `core` files and recorded nothing. The
        # tradeoff is in the option description.
        crashBacktraces = true;

        # Was one `disableRadios = true`. Split 2026-10-05 because the two
        # radios stopped wanting the same answer, and one switch over two
        # devices could only ever give them one.
        #
        # WiFi stays blacklisted: this box has been on Ethernet since it was
        # built, and blacklisting the driver is what Plasma's airplane mode only
        # appears to do. Reversible without a rebuild — see the option docs.
        # This is also what makes manager.wifiMacAddress below inert; that is
        # kept so the policy is still recorded for other hosts.
        disableWifi = true;

        # Bluetooth is now DELIBERATELY NOT blacklisted, which is a reversal of
        # the posture above and should be read as one. The AX201's Bluetooth
        # side (8087:0026) is wanted for a headset, so the driver has to load.
        #
        # What that costs, stated plainly: an always-listening radio is attack
        # surface that was previously zero, and this is the one hardening
        # decision on this host that got weaker rather than stronger. It is
        # bounded by desktop.bluetooth.powerOnBoot staying false — the stack is
        # present, the radio is not transmitting until asked.
        #
        # To undo completely: set this true AND desktop.bluetooth.enable false.
        # Setting only one of the two is the combination the assertion in
        # desktop/bluetooth.nix exists to catch.
        disableBluetooth = false;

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
      libvirt.isolatedGuests = true;
      libvirt.defaultNetwork = true; # ubuntu26.04 (Roblox play VM) attaches to it
    };

    # ── Applications ────────────────────────────────────────────────────────
    apps = {
      # Empyrean Control Center, added 2026-12-24. The graphical successor to
      # nix-manage.sh, which stays for when there is no desktop.
      control.enable = true;
      control.passwordlessCleanup = true; # delete / clean without the password; Apply still asks
      genesis.enable = true; # Empyrean Code Editor, the light code editor

      flatpak = {
        enable = true;
        apps = [
          # The whole reason Flatpak is here — Roblox. Not in nixpkgs, and
          # `vinegar` is the Studio wrapper, not this.
          "org.vinegarhq.Sober"

          # Roblox Studio, via Vinegar (Wine underneath), added 2026-12-07.
          # Flathub rather than nixpkgs' `vinegar` (same 1.9.4): Flathub is
          # where the Vinegar project publishes it, and the sandbox limits
          # Studio to ~/Documents and ~/Pictures, where nixpkgs' build sees all
          # of $HOME. Runtime GNOME 50 was already installed for Flatseal, so
          # this was an 8 MB download.
          "org.vinegarhq.Vinegar"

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

        # ON again since 2026-12-23. It was off 2026-09-17 -> 2026-12-23:
        # the 0-unstable-2026-06-05 build carried CVE-2026-58592, and a CVE in
        # an engine whose whole job is parsing hostile input from the network
        # is the one place not to grant an insecure-package exception. The
        # pin has since moved to 0-unstable-2026-11-01, with no
        # knownVulnerabilities in nixpkgs (checked 2026-12-23), so no
        # exception is needed. Brave stays the main browser; Ladybird is a
        # pre-release independent engine, here to try out.
        #
        # If a flake.lock bump ever fails with "insecure", that is nixpkgs
        # flagging a new CVE: set this back to false rather than permitting it.
        ladybird = true;
        brave = true;
      };
      dev = {
        enable = true;
        editors = true;
        dotnet = true;

        # Pinokio. Added 2026-09-17. The launcher is pinned by the store path;
        # everything it goes on to install is not — see the option docs.
        ai = true;

        # Official ChatGPT desktop app. Added 2026-11-27. Unfree, and a
        # prebuilt .deb from OpenAI rather than a source build — if it ever
        # fails to fetch, bump flake.lock rather than looking here.
        chatgpt = true;

        # Unity Hub for C# game dev. Added 2026-12-17. Asked for as "Visual
        # Studio and Unity"; VS Code (from `editors`, which replaced VSCodium
        # the same day) stands in for Visual Studio, which is Windows only.
        # Rider waits on a non-insecure nixpkgs build.
        gamedev = true;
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
        phone = true; # scrcpy for the Pixel 9a (GrapheneOS), added 2026-12-08

        # Zoom. OFF again since 2026-12-12. It was on from 2026-08-02 for one
        # meeting that week, as a dated exception, and stayed on for four
        # months after. zoom-us is unfree and proprietary, and the module keeps
        # it off by default for exactly that reason. For the next meeting, set
        # true and date it, or join from the browser (zoom.us works in Brave
        # with no install).
        meetings = false;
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

      # Added 2026-12-02 after the full check found this filesystem had never
      # been scrubbed and nothing was watching SMART. One btrfs filesystem
      # (all subvolumes on cryptroot), so "/" covers the whole disk.
      health = {
        scrub.enable = true;
        smart.enable = true;
      };

      # Added 2026-12-24. Until then every file here existed on one SSD only.
      # Needs `empyrean-backup setup` once by hand (password on paper, Proton
      # sign-in); until that is done the timer does nothing.
      #
      # Recordings and montages (~/media, 168 GB) are left out on purpose
      # until they have been sorted. Everything listed is ~4 GB.
      backup = {
        enable = true;
        paths = [
          "Documents"
          "EMPYREAN"
          "Pictures"
          "Desktop"
          "nixos-config"
          "media/MUSIC"
          "media/cop-chase-montage.kdenlive"
          "media/erlc-dogshitting.kdenlive"
          ".ssh"
          ".gnupg"
          ".config" # includes sops/age/keys.txt, which opens ./secrets
          ".claude"
          ".local/share/cellar/accounts.dat"
          ".local/share/cellar/backups"
          ".local/share/PrismLauncher/instances"
          ".local/share/empyrean-ai/personal.sqlite3"
          ".local/share/empyrean-control/history.sqlite3"
        ];
        exclude = [
          # Rebuilt by the app that made them.
          "node_modules"
          "__pycache__"
          ".venv"
          ".direnv"
          "*Cache*"
          "Service Worker"
          "Crashpad"
          "component_crx_cache"
          # Unity rebuilds Library from Assets.
          "**/Library/Artifacts"
          "**/Library/PackageCache"
          # 3.2 GB Ghidra project without its .gpr file.
          "Documents/Sober.rep"
          # Downloaded again by its app.
          ".config/unityhub"
        ];
        # Small, and the one file whose loss would hurt most.
        canary = "Documents/MAIN-PASSWORD-DATABASE.kdbx";
      };
    };
  };

  # ── home-manager: per-user overrides for this host ──────────────────────────
  home-manager.users.arctic.arctic = {
    dev.git.userEmail = "arctictweak@gmail.com";
    terminal.kitty.fontSize = lib.mkDefault 19;

    # Equibop. Plugin choices are long, so they live in ./discord.nix; this
    # line is the switch. See modules/home/discord.nix for what becomes
    # read-only.
    discord = {
      enable = true;
      plugins = import ./discord.nix;
    };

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

        # ONE path, not a list, and that is the whole point: plasma-manager
        # assigns a bare path inside its `for (const desktop of desktops())`
        # loop, so it lands on EVERY screen. A list would index by
        # `images[desktop.screen]` instead and would have to be kept in step
        # with monitor count and priority order forever.
        #
        # So this needs no per-screen mapping and no `kscreen-doctor -o` check,
        # which is what the previous two-element list required: screen 0 = DP-3
        # (2560x1440@240, landscape) got basement.jpg, screen 1 = DP-4 (rotated
        # 270°, so 1440x2560 portrait) got blackhole-abyss. Both are now black.
        #
        # The image is 2560x1440 landscape and one of the monitors is portrait.
        # Irrelevant here and only here: the file is uniformly black, so every
        # FillMode — scaled, cropped, stretched, centred — produces the same
        # result. Do NOT copy this path for a wallpaper with actual content, or
        # the portrait screen gets a cropped or letterboxed landscape image.
        #
        # Plug in a third monitor and it is black too, with no edit. That is
        # the property the list form did not have.
        wallpaper = ../../assets/wallpapers/FULL-2560x1440-BLACK-WALLPAPER.jpg;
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

        # KWallet's standard interface for other programs. It was off here
        # (KDE's default is on), and proton-drive can store its login nowhere
        # else, so `empyrean-backup setup` failed (2026-12-24). Read at login.
        kwalletrc."org.freedesktop.secrets".apiEnabled = true;
      };
    };
  };
}
