{ config, lib, ... }:

let
  cfg = config.arctic.desktop.bluetooth;
in
{
  options.arctic.desktop.bluetooth = {
    enable = lib.mkEnableOption ''
      BlueZ, for Bluetooth audio and peripherals.

      Off by default, and it is a security decision rather than a cost one: an
      always-listening radio is attack surface, and every host this config can
      build is assumed not to want it until it says so. A desktop that lives on
      Ethernet with a USB headset genuinely does not need this.

      Enabling it requires `security.kernel.disableBluetooth = false` — the
      driver has to exist before a daemon can find an adapter. There is an
      assertion for that pairing below, because the failure mode is otherwise
      a bluetoothd that starts cleanly and finds nothing
    '';

    powerOnBoot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Power the adapter up at boot instead of leaving it to be turned on.

        Off by default, which is the quieter half of enabling Bluetooth at all:
        the stack is present and one click away, but the radio is not
        transmitting from boot on a machine that mostly does not need it.

        Turn this on if reaching for the tray toggle before every use is the
        thing that makes you stop using the headset.
      '';
    };

    batteryReporting = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Set BlueZ's `Experimental` flag, which is what actually surfaces
        headset battery percentage to UPower and therefore to Plasma.

        "Experimental" names the D-Bus interface's stability, not the code
        quality — battery reporting for AirPods and most modern headsets rides
        on it, and without this the battery simply never appears. The cost is a
        slightly larger D-Bus surface on a daemon that is already running.
      '';
    };

    autoSwitchToHeadset = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Let WirePlumber drop a headset from A2DP to the HFP headset profile
        whenever something opens a recording stream.

        Off here, against the upstream default of on, because of what it does
        to AirPods: HFP is a narrowband mono voice codec, so the moment any
        application so much as looks at a microphone the music collapses to
        telephone quality — and browsers and Discord open capture streams
        without being in a call.

        Turn it on if you actually want the AirPods microphone. Expect the
        quality drop; that is the profile, not a misconfiguration. Plasma's
        audio applet can also switch profiles by hand, which is usually the
        better trade: full quality by default, HFP on the rare call.
      '';
    };
  };

  config = lib.mkIf (config.arctic.desktop.enable && cfg.enable) {
    assertions = [
      {
        # The whole reason this module has an assertion. Without the driver
        # there is no adapter, and bluetoothd does not treat that as an error:
        # the unit goes active, `bluetoothctl list` prints nothing, and the
        # Plasma applet shows "No Bluetooth adapters found" with no hint that a
        # kernel module blacklist two directories away is the cause.
        assertion = !config.arctic.security.kernel.disableBluetooth;
        message = ''
          arctic.desktop.bluetooth.enable needs
          arctic.security.kernel.disableBluetooth = false — btusb is
          blacklisted, so bluetoothd would start and find no adapter.
        '';
      }
    ];

    hardware.bluetooth = {
      enable = true;
      powerOnBoot = cfg.powerOnBoot;

      settings.General = lib.mkIf cfg.batteryReporting {
        Experimental = true;
      };
    };

    # No blueman, and deliberately no package list here at all. plasma6 pulls
    # bluedevil, bluez-qt and openobex itself, gated on hardware.bluetooth.enable
    # (nixos/modules/services/desktop-managers/plasma6.nix) — so the tray applet
    # and the pairing wizard arrive on their own the moment this module is on.
    # Adding blueman would put a second, worse pairing UI next to the one Plasma
    # already integrates with.

    # NOTHING here touches the PipeWire quantum, and that is a deliberate
    # conclusion rather than an omission.
    #
    # The reasoning that almost went in: desktop/audio.nix `lowLatency` asks for
    # min-quantum = max-quantum = 32, that clamp is graph-wide, and A2DP over a
    # radio link cannot live inside it — so Bluetooth would need the ceiling
    # widened back out. Correct in theory, and measured to be moot in fact:
    #
    #     pw-metadata -n settings
    #     clock.quantum '1024'   clock.min-quantum '32'   clock.max-quantum '2048'
    #
    # Those are PipeWire's own defaults. audio.nix writes its properties as
    # NESTED json ({"default":{"clock":{...}}}) where PipeWire reads a flat dict
    # keyed on the literal string "default.clock.quantum", so the clamp has
    # never been applied and there is nothing here to widen. See §28.
    #
    # If audio.nix is ever fixed to the quoted-flat form, that clamp becomes
    # real and THIS is where the headroom override belongs — a
    # "93-bluetooth-headroom" raising only max-quantum, which outranks 92.

    services.pipewire.wireplumber.extraConfig."93-bluetooth-profile" = {
      "wireplumber.settings" = {
        "bluetooth.autoswitch-to-headset-profile" = cfg.autoSwitchToHeadset;

        # Upstream's default, set explicitly because it is the setting that
        # picks AAC over SBC for AirPods and it would be easy to "clean up".
        "bluetooth.profile-preference" = "quality";
      };
    };
  };
}
