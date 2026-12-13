{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.apps.utilities;
in
{
  # Removed 2026-11-30. `chat` only ever installed equibop system-wide, and
  # Equibop is now a per-user home-manager install with declared settings.
  imports = [
    (lib.mkRemovedOptionModule [ "arctic" "apps" "utilities" "chat" ] ''
      Equibop moved to home-manager: set
      home-manager.users.<user>.arctic.discord.enable (modules/home/discord.nix).
      It installs per user, with its plugins and settings declared. A
      system-wide copy would put a second, unmanaged Equibop on PATH.
    '')
  ];

  options.arctic.apps.utilities = {
    enable = lib.mkEnableOption "desktop utilities";

    monitoring = lib.mkEnableOption "system monitors" // { default = true; };
    archives = lib.mkEnableOption "archive and sync tools" // { default = true; };
    fileManagers = lib.mkEnableOption "terminal file managers" // { default = true; };

    meetings = lib.mkEnableOption ''
      video conferencing (Zoom).

      Deliberately its own toggle rather than part of `chat`, and deliberately
      off by default: zoom-us is unfree, proprietary and telemetry-heavy. That
      is an acceptable trade for a meeting somebody actually scheduled, and a
      bad default for every host this config can build. Turn it on in the
      manifest for as long as it is needed
    '';

    usbTooling = lib.mkEnableOption "bootable-USB creation (ventoy)";
    automation = lib.mkEnableOption "input automation (ydotool, macros, autoclicker)";

    phone = lib.mkEnableOption ''
      Android phone mirroring and control: scrcpy plus adb (android-tools).

      scrcpy shows the phone's real screen in a window, forwards its audio,
      and sends the PC's mouse and keyboard back, over USB or Wi-Fi. It needs
      USB debugging (or Wireless debugging) on the phone, and the phone asks
      you to approve the PC's key on first connect.

      No `adbusers` group and no udev rules: systemd 258+ ships uaccess rules
      for ADB and fastboot (measured 2026-12-08: systemd 262's
      70-uaccess.rules), so the logged-in seat user gets the device and
      nobody else does. nixpkgs dropped `programs.adb` for the same reason.

      Wi-Fi mode needs no firewall change: the PC connects OUT to the phone.

      USB/Wireless debugging is a real hole in the phone's security while it
      is on: anything holding an authorised key gets a shell on the phone.
      Turn debugging off on the phone when you are done
    '';
  };

  config = lib.mkIf cfg.enable {
    # Use the module, not the bare package: it runs the ydotoold daemon and
    # creates the `ydotool` group, without which the group listed in the
    # user's extraGroups does not exist and membership means nothing.
    programs.ydotool.enable = cfg.automation;

    # papirus-icon-theme moved to modules/nixos/desktop/themes.nix — an icon
    # theme belongs next to the module that selects it, not in "utilities".
    environment.systemPackages = with pkgs;
    lib.optionals cfg.monitoring [
      btop
      iotop
      hardinfo2
    ]
    ++ lib.optionals (cfg.monitoring && config.arctic.gpu.nvidia.enable) [
      nvtop # was nvtopPackages.nvidia; nixpkgs 27.05 merged all GPU families into one package
    ]
    ++ lib.optionals cfg.archives [
      unzip
      p7zip
      rsync
    ]
    ++ lib.optionals cfg.fileManagers [
      yazi
      superfile
    ]
    ++ lib.optionals cfg.meetings [
      # Screen sharing goes through xdg-desktop-portal-kde, which plasma6
      # already pulls in — nothing extra to enable here. Zoom is Qt, so it
      # reads the QT_QPA_PLATFORM = "wayland;xcb" set in desktop/wayland.nix
      # and starts as a native Wayland client. If screen share misbehaves,
      # that variable is the first thing to override, not the portal.
      zoom-us
    ]
    ++ lib.optionals cfg.phone [
      scrcpy
      android-tools # adb, fastboot
    ]
    ++ lib.optionals cfg.usbTooling [
      ventoy-full-qt
    ]
    ++ lib.optionals cfg.automation [
      # Two injection paths, deliberately both present, because they reach
      # different things on a Wayland session:
      #
      #   crossmacro -> /dev/uinput. A virtual KERNEL input device, so the
      #   events enter libinput ahead of the compositor and are
      #   indistinguishable from a real keyboard or mouse. Reaches every
      #   client, Wayland-native and Flatpak-sandboxed alike. Verified on
      #   arctic 2026-11-18: `crossmacro doctor` reports input-simulator
      #   "Linux UInput", and LEGACY direct mode works even with the
      #   crossmacro daemon socket absent.
      #
      #   xclicker -> XTest, via Xlib. Upstream calls it an autoclicker "for
      #   x11 linux desktops" and means it: XTest requests go to the X server,
      #   which here is XWayland. Whether they become real seat input depends
      #   on KWin choosing to globalise XWayland's XTEST, which is NOT
      #   something any local check can confirm — `xinput list` shows a
      #   "Virtual core XTEST pointer" on every XWayland server whether the
      #   forwarding happens or not, so that device's presence is not evidence.
      #
      # The reason this matters rather than being trivia: `xlsclients -a`
      # returns NOTHING on arctic — there are zero X11 clients, Sober included
      # (it is a native Wayland client under bubblewrap). So xclicker has no
      # X11 window to aim at, and only works at all if the XTEST path is
      # globalised. Keep crossmacro as the path that is known to work.
      crossmacro
      xclicker
    ];
  };
}
