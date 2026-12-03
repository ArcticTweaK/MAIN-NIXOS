{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.disk.health;
in
{
  options.arctic.disk.health = {
    scrub = {
      enable = lib.mkEnableOption ''
        a periodic btrfs scrub.

        A scrub reads every block and checks it against its checksum. It is
        the only way btrfs finds silent corruption in data nobody has read
        lately. Normal reads catch bad blocks only in files you happen to
        open. With `single` data (one disk, no RAID) a scrub cannot repair a
        bad data block. It can still name the damaged file while the backup
        is fresh, and DUP metadata can be repaired from its second copy.

        Measured 2026-12-02 on arctic: `btrfs scrub status /` reported "no
        stats available". The filesystem had never been scrubbed since the
        2026-08 reinstall, although every device error counter was 0.

        Cost: one full read of the used space, at low I/O priority (the
        NixOS unit runs it idle-class). On a 980 PRO that is roughly ten
        minutes per 300 GiB, and it wears nothing, because a scrub only
        reads
      '';

      interval = lib.mkOption {
        type = lib.types.str;
        default = "monthly";
        description = ''
          systemd calendar expression. Monthly is the btrfs wiki's suggestion
          for a desktop. The timer is Persistent, so a month the machine was
          off catches up at the next boot.
        '';
      };

      fileSystems = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "/" ];
        description = ''
          One mount point PER FILESYSTEM, not per subvolume. A scrub works on
          the whole filesystem whichever subvolume it is started from. Listing
          /, /home and /nix on a one-filesystem disko layout would read the
          same disk three times over.
        '';
      };
    };

    smart = {
      enable = lib.mkEnableOption ''
        smartd, which watches the drives' SMART health, plus `smartctl` on
        PATH.

        smartd polls every 30 minutes. It logs to the journal, and the NixOS
        module also writes to every terminal (`wall`) when a drive reports a
        problem: critical warning bits, spare capacity below threshold, new
        media errors, or a growing error log.

        Desktop pop-ups (`notifications.systembus-notify`) are deliberately
        NOT turned on. That service lets ANY local account put a notification
        on every session's screen, and with an isolated account running
        unaudited code (arctic.core.users.isolated), a spoofable
        system-looking pop-up in the primary session is exactly what should
        not exist.

        Baseline 2026-12-02 (Samsung 980 PRO 1 TB, firmware 5B2QGXA7):
        PASSED, spare 100%, 24% used, 135 TB written, 0 media errors,
        27,079 power-on hours. 142 of 507 power cycles were unsafe shutdowns
        (held power button during black screens)
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.scrub.enable {
      services.btrfs.autoScrub = {
        enable = true;
        inherit (cfg.scrub) interval fileSystems;
      };
    })

    (lib.mkIf cfg.smart.enable {
      services.smartd = {
        enable = true;
        # Autodetect every drive and monitor all attributes (-a). No
        # scheduled self-tests: the NVMe health log already reports what a
        # short test would, and a long test only adds wear-free reading that
        # the monthly scrub covers.
        autodetect = true;
      };
      environment.systemPackages = [ pkgs.smartmontools ];
    })
  ];
}
