{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.core.users;
in
{
  options.arctic.core.users = {
    enable = lib.mkEnableOption "declarative user accounts" // { default = true; };

    primary = {
      name = lib.mkOption {
        type = lib.types.str;
        default = "arctic";
      };

      description = lib.mkOption {
        type = lib.types.str;
        default = "arctic";
      };

      shell = lib.mkOption {
        type = lib.types.raw;
        default = pkgs.fish;
        defaultText = "pkgs.fish";
        description = ''
          Login shell. Must match the shell home-manager configures, or the
          interactive config never loads.
        '';
      };

      extraGroups = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          Supplementary groups.

          NixOS silently DROPS groups that don't exist, so a typo here fails
          open and looks like it worked. Groups created by a `programs.*.enable`
          (wireshark, ydotool) only exist once that option is on.
        '';
      };

      hashedPassword = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          NOTE the difference, it is not cosmetic:
            null  -> no password login via this mechanism (correct default)
            ""    -> EMPTY PASSWORD; anyone at the console gets a shell

          Prefer `hashedPasswordFile` fed from sops — see
          modules/nixos/security/secrets.nix.
        '';
      };

      hashedPasswordFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
      };
    };

    isolated = lib.mkOption {
      default = { };
      example = {
        roblox-play.description = "Roblox Play";
      };
      description = ''
        Extra unprivileged logins that exist to keep a risky desktop app away
        from the primary user's home.

        WHAT THIS ACTUALLY BUYS, stated narrowly because the distinction
        matters: a separate uid, a separate home at mode 700, a separate
        Plasma session, and — the useful part for Flatpak — a separate
        ~/.var/app, so app credentials and app state are not the primary
        user's. Verified on arctic 2026-11-28: /home/arctic is drwx------ and
        `users.users.<name>.homeMode` defaults to "700", so the separation is
        real without setting anything extra.

        WHAT IT IS NOT, AND DO NOT CONFUSE THE TWO: this is not a sandbox and
        not a security boundary against malware. Both accounts share one
        kernel, one GPU driver, one display stack and one set of setuid
        binaries. It defends your FILES from a nosy or badly-behaved app. It
        does not contain code that is actively trying to escape, and nothing
        here helps if something runs as root. For genuinely untrusted
        binaries the answer is a disposable VM or another machine, not this.

        `extraGroups` is deliberately not an option here, and the accounts get
        NO supplementary groups at all. Each omission is load-bearing:
          - wheel        no sudo, so no path to root
          - ydotool      /run/ydotoold/socket is srw-rw---- root:ydotool
                         (measured), so input injection is unreachable
          - networkmanager  cannot rewrite this host's networking
          - libvirtd, kvm   cannot reach VMs or /dev/kvm
          - video, render, input  NOT needed for a working desktop: logind
                         hands device ACLs to the ACTIVE seat session, which
                         is why /dev/uinput shows `user:arctic:rw-` as an ACL
                         rather than a group grant. Adding these would hand
                         the account permanent device access it does not need.

        Disposable by design — see README for the quarantine and teardown
        runbook. Nothing else in this config references these names, so
        removing an entry and rebuilding is a complete removal of the
        declaration
      '';
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options.description = lib.mkOption {
              type = lib.types.str;
              default = name;
              description = "GECOS name, as the SDDM user list shows it.";
            };
          }
        )
      );
    };

    mutableUsers = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Kept TRUE deliberately, and it composes correctly with sops.

        With mutableUsers = true, a declared hash SEEDS the account when it is
        first created (i.e. on a fresh install) and `passwd` still works and
        survives rebuilds afterwards. With false, the hash is re-asserted on
        every activation and `passwd` is futile — which turns a failed secret
        decryption into a lockout.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    users.mutableUsers = cfg.mutableUsers;

    assertions = [
      {
        assertion = !(lib.hasAttr cfg.primary.name cfg.isolated);
        message =
          "arctic.core.users.isolated must not redeclare the primary user "
          + ''"${cfg.primary.name}".'';
      }
    ];

    users.users = {
      ${cfg.primary.name} = {
        isNormalUser = true;
        inherit (cfg.primary) description shell extraGroups hashedPassword hashedPasswordFile;
      };
    }
    # No shell set, so these fall to users.defaultUserShell (bash). Pointing
    # them at pkgs.fish would give a login shell whose interactive config is
    # built by home-manager for the primary user only — a shell that loads
    # nothing, which looks broken rather than minimal.
    //
      lib.mapAttrs
        (_name: u: {
          isNormalUser = true;
          inherit (u) description;
          extraGroups = [ ];
        })
        cfg.isolated;

    # On the RUNNING machine this is harmless — mutableUsers = true means the
    # password set by `passwd` is already in /etc/shadow and is left alone.
    #
    # On a FRESH INSTALL it is not harmless: the account is created with "!"
    # and there is no way in. That failure appears only after the reboot, by
    # which point fixing it means booting the ISO again.
    warnings = lib.optional
      (cfg.primary.hashedPassword == null && cfg.primary.hashedPasswordFile == null) ''
      No password source for user "${cfg.primary.name}"
      (both hashedPassword and hashedPasswordFile are null).

      Existing installs are fine — `passwd` already set one and
      users.mutableUsers = true preserves it.

      But a FRESH INSTALL from this config will create a LOCKED account.
      Before reinstalling, do one of:
        - set arctic.security.secrets.managePasswords = true, with real
          hashes in secrets/arctic.yaml (see README phase 0), or
        - run `nixos-enter --root /mnt -- passwd ${cfg.primary.name}`
          during install, BEFORE the first reboot (README phase 4).
    '';
  };
}
