{ config, lib, pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Backups of the primary user's own files, to Proton Drive.
#
#  Runs as the USER, not root: signing in to Proton needs that user's keyring
#  (KWallet), and every path here belongs to them anyway. Nothing about the
#  system itself is backed up, because this repository already is that backup.
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.disk.backup;
  user = config.arctic.core.users.primary.name;

  tool = pkgs.writeShellApplication {
    name = "empyrean-backup";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      jq
      proton-drive-cli
      restic
      util-linux # flock
    ];
    runtimeEnv = {
      BACKUP_PATHS = lib.concatStringsSep "\n" cfg.paths;
      BACKUP_EXCLUDES = pkgs.writeText "empyrean-backup-excludes" (lib.concatLines cfg.exclude);
      BACKUP_REMOTE = cfg.remoteFolder;
      BACKUP_CANARY = cfg.canary;
      BACKUP_KEEP_DAILY = toString cfg.keep.daily;
      BACKUP_KEEP_WEEKLY = toString cfg.keep.weekly;
      BACKUP_KEEP_MONTHLY = toString cfg.keep.monthly;
    };
    text = builtins.readFile ./backup.sh;
  };

  keepOption =
    default: what:
    lib.mkOption {
      type = lib.types.ints.positive;
      inherit default;
      description = "How many ${what} snapshots to keep on this disk.";
    };
in
{
  options.arctic.disk.backup = {
    enable = lib.mkEnableOption ''
      daily encrypted backups of the primary user's files to Proton Drive.

      restic takes the snapshot into ~/.local/share/empyrean-backup, then
      Proton's official `proton-drive` tool uploads the new repository files.
      Not restic-over-rclone: rclone's Proton backend is still marked
      experimental (checked 2026-12-23), and 1.75.0 shipped a bug that cut
      restic packs short while reporting success (rclone issue 9722).

      Does nothing until `empyrean-backup setup` has been run once by hand.
      That creates the backup password, shows it to be written on paper, and
      signs in to Proton. Neither can be declared here without putting a
      secret in the Nix store
    '';

    paths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Files and folders to back up, relative to the home folder.";
    };

    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "restic exclude patterns, one per entry.";
    };

    canary = lib.mkOption {
      type = lib.types.str;
      description = ''
        File, relative to the home folder, that `empyrean-backup test`
        restores from the downloaded copy and compares byte for byte.
      '';
    };

    remoteFolder = lib.mkOption {
      type = lib.types.str;
      default = "Empyrean Backup/${config.networking.hostName}";
      defaultText = lib.literalExpression ''"Empyrean Backup/''${config.networking.hostName}"'';
      description = "Folder under My files on Proton Drive.";
    };

    startAt = lib.mkOption {
      type = lib.types.str;
      default = "daily";
      description = ''
        systemd calendar expression. The timer is Persistent, so a day the
        machine was off catches up at the next login.
      '';
    };

    keep = {
      daily = keepOption 7 "daily";
      weekly = keepOption 5 "weekly";
      monthly = keepOption 12 "monthly";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.paths != [ ];
        message = "arctic.disk.backup.paths is empty: the backup would contain nothing.";
      }
      {
        assertion = lib.all (p: !lib.hasPrefix "/" p) (cfg.paths ++ [ cfg.canary ]);
        message = "arctic.disk.backup paths are relative to the home folder, without a leading slash.";
      }
    ];

    users.users.${user}.packages = [
      tool
      pkgs.proton-drive-cli
    ];

    systemd.user.services.empyrean-backup = {
      description = "Encrypted backup to Proton Drive";
      # User units are global: without this the isolated accounts' managers
      # would try it too.
      unitConfig.ConditionUser = user;
      unitConfig.ConditionPathExists = "%h/.local/share/empyrean-backup/repo/config";
      onFailure = [ "empyrean-backup-failed.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe tool} run";
        Nice = 15;
        IOSchedulingClass = "idle";
      };
    };

    systemd.user.services.empyrean-backup-failed = {
      description = "Tell the user the backup needs attention";
      unitConfig.ConditionUser = user;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.escapeShellArgs [
          (lib.getExe pkgs.libnotify)
          "--app-name=Empyrean Control Center"
          "--urgency=critical"
          "Backup needs attention"
          "The last backup did not reach Proton Drive. Run empyrean-backup status to see why."
        ];
      };
    };

    systemd.user.timers.empyrean-backup = {
      wantedBy = [ "timers.target" ];
      unitConfig.ConditionUser = user;
      timerConfig = {
        OnCalendar = cfg.startAt;
        Persistent = true;
        RandomizedDelaySec = "10m";
      };
    };
  };
}
