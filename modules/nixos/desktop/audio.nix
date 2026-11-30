{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.desktop.audio;
in
{
  options.arctic.desktop.audio = {
    enable = lib.mkEnableOption "PipeWire audio" // { default = true; };

    lowLatency = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Pin the quantum to 32 samples @ 48 kHz (~0.67 ms).

        Good for games and voice chat. If you get crackling under heavy CPU
        load, this is the first thing to turn off — a starved quantum produces
        xruns, and the fix is a larger buffer, not a faster CPU.
      '';
    };
  };

  config = lib.mkIf (config.arctic.desktop.enable && cfg.enable) {
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true; # 32-bit games / Wine audio
      pulse.enable = true;
      # No `jack.enable`: deprecated in nixpkgs 27.05 (bump of 2026-11-30)
      # because it puts PipeWire's libjack on LD_LIBRARY_PATH for EVERY
      # process. Nothing here is a JACK client. If one appears, launch it as
      # `pw-jack <app>` (installed below) and it gets PipeWire's JACK for that
      # process only.

      extraConfig.pipewire."92-low-latency" = lib.mkIf cfg.lowLatency {
        context.properties = {
          default.clock.rate = 48000;
          default.clock.quantum = 32;
          default.clock.min-quantum = 32;
          default.clock.max-quantum = 32;
        };
      };
    };

    # Realtime scheduling privileges — required for the low-latency quantum
    # above to actually be met rather than just requested.
    security.rtkit.enable = true;

    environment.systemPackages = with pkgs; [
      pavucontrol
      pamixer
      pipewire.jack # pw-jack: per-process JACK, replacing jack.enable
    ];
  };
}
