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
        sandbox.description = "Sandbox";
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

        Disposable by design. Each entry gets a `reset-<name>` command (run
        with sudo) that wipes the account back to an empty home; see README
        for that and for the quarantine and teardown runbook. Nothing else in this config references these names, so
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
            options.packages = lib.mkOption {
              type = lib.types.listOf lib.types.package;
              default = [ ];
              description = "Packages added to this account's user profile.";
            };
            options.uid = lib.mkOption {
              type = lib.types.nullOr lib.types.int;
              default = null;
              description = ''
                Fixed uid. Required while `isolation.blockLoopback` is on,
                because the nftables rules match the NUMBER. A name would
                have to be resolved when the ruleset is checked, and the
                build sandbox's /etc/passwd has no such user. Set it to the
                uid the account already has (`id -u <name>`). A different
                number re-owns nothing and leaves the old home unreadable.
              '';
            };
          }
        )
      );
    };

    isolation = {
      blockLoopback = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Stop isolated accounts from getting answers from the primary
          user's localhost servers.

          WHY: home mode 700 separates FILES, but a TCP listener on
          127.0.0.1 answers every local uid. Measured 2026-12-02: VSCodium's
          Five Server on 127.0.0.1:5500 served a directory listing of a
          workspace under /home/arctic to any account, while `sandbox` was
          logged in. Equibop's arRPC (:6463) and VSCodium's internal ports
          were reachable the same way. Any dev server, Jupyter, or app
          "local API" you start is in the same position.

          HOW: nftables cannot see who owns the RECEIVING socket of a new
          connection, but it can see who sends each packet. Connections an
          isolated uid opens over `lo` get a conntrack mark. Reply packets on
          a marked connection are dropped when they come from a socket
          owned by a normal user (uid 1000-29999) other than the isolated
          accounts. The TCP handshake never completes, so no data comes back.
          Not affected:
            - the isolated account's own localhost servers
            - system services: systemd-resolved's stub, Tor's SOCKS port,
              anything run by root or a system uid
            - traffic the primary user starts

          LIMITS:
            - UDP datagrams still ARRIVE at your sockets (replies are
              dropped), so the sandbox can push data in but not get any out.
            - Unix sockets are out of nftables' reach entirely. They stay
              protected by their own permissions (/run/user/1000 is 0700,
              and X11/Xwayland needs the cookie in your home).
            - Isolated accounts can still reach EACH OTHER.

          Test after switching (both from your own account):
            sudo -u <isolated> curl -m 3 http://127.0.0.1:<your port>/   -> timeout
            curl -m 3 http://127.0.0.1:<your port>/                      -> works
        '';
      };

      blockAdminPrompts = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Make every polkit admin prompt raised from an isolated account
          authenticate as `nobody`, an account with no password, instead of
          a wheel user.

          WHY: Seen 2026-12-01: a Flatpak install started inside the
          sandbox session raised a real polkit prompt for arctic's
          password, the password was typed, and it worked. That password is
          the sudo password. Code running in that session could fake the
          same dialog and capture the password, and the user would have no
          way to tell it from the real one. With this on, no real prompt in
          an isolated session ever asks for a wheel user's password. So the
          rule for the user is simple: a sandbox prompt asking for arctic's
          password is FAKE, always.

          It changes only actions that already require ADMIN
          authentication. Things polkit allows an active session outright
          (rtkit realtime audio, mounting your own USB stick, suspend and
          shutdown) are untouched. Install software from the primary
          account instead. System Flatpaks are visible to every account.

          Mechanism: a polkit admin rule in /etc/polkit-1/rules.d/05-*.
          It sorts before 10-nixos.rules, whose rule names wheel as the
          admin group. Polkit stops at the first admin rule that answers
        '';
      };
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
      {
        assertion =
          cfg.isolation.blockLoopback
          -> lib.all (u: u.uid != null) (lib.attrValues cfg.isolated);
        message = ''
          arctic.core.users.isolation.blockLoopback needs a fixed uid on every
          isolated account (arctic.core.users.isolated.<name>.uid). Use the
          uid it already has: `id -u <name>`.
        '';
      }
      {
        assertion = cfg.isolation.blockLoopback -> config.networking.nftables.enable;
        message = "arctic.core.users.isolation.blockLoopback requires the nftables firewall backend.";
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
          inherit (u) description packages;
          extraGroups = [ ];
        } // lib.optionalAttrs (u.uid != null) { inherit (u) uid; })
        cfg.isolated;

    # isolation.blockLoopback — see the option for the reasoning. Its own
    # table, so the NixOS firewall's `iifname "lo" accept` is untouched and
    # this can be read (and removed) on its own: `sudo nft list table inet
    # arctic-isolation`. The mark is one bit, ORed in, so any other user of
    # conntrack marks keeps its bits.
    networking.nftables.tables.arctic-isolation =
      lib.mkIf (cfg.isolation.blockLoopback && cfg.isolated != { })
        (
          let
            uids = lib.concatMapStringsSep ", " (u: toString u.uid) (lib.attrValues cfg.isolated);
            bit = "0x00100000";
          in
          {
            family = "inet";
            content = ''
              chain output {
                type filter hook output priority filter; policy accept;

                # A new connection opened by an isolated account over loopback.
                oifname "lo" ct state new meta skuid { ${uids} } ct mark set ct mark | ${bit}

                # A normal user's socket answering one of those: drop it.
                oifname "lo" ct direction reply ct mark & ${bit} == ${bit} meta skuid 1000-29999 meta skuid != { ${uids} } counter drop
              }
            '';
          }
        );

    # isolation.blockAdminPrompts — see the option for the reasoning.
    environment.etc."polkit-1/rules.d/05-arctic-isolated.rules" =
      lib.mkIf (cfg.isolation.blockAdminPrompts && cfg.isolated != { })
        {
          text = ''
            // Generated by arctic.core.users.isolation.blockAdminPrompts.
            // Admin prompts from isolated accounts authenticate as `nobody`
            // (no password), never as a wheel user.
            polkit.addAdminRule(function(action, subject) {
              var isolated = ${builtins.toJSON (lib.attrNames cfg.isolated)};
              if (isolated.indexOf(subject.user) >= 0) {
                return ["unix-user:nobody"];
              }
              return null;
            });
          '';
        };

    # Isolated accounts are never in `i2c`, so Plasma's powerdevil fails on
    # every /dev/i2c-* when it probes monitors over DDC/CI for brightness
    # control. Measured 2026-12-01: 472 EACCES lines in one boot, all from the
    # sandbox session. POWERDEVIL_NO_DDCUTIL=1 skips the probe.
    #
    # A user-environment generator runs once per user manager, AS that user,
    # so it can set the variable for isolated accounts only. The primary user
    # keeps DDC brightness. Adding the account to `i2c` instead would let
    # untrusted code write to the monitors' control bus.
    environment.etc."systemd/user-environment-generators/60-arctic-isolated-no-ddc" =
      lib.mkIf (cfg.isolated != { }) {
        mode = "0755";
        text = ''
          #!${pkgs.runtimeShell}
          # Generated by arctic.core.users (isolated accounts).
          case "$(${pkgs.coreutils}/bin/id -un)" in
            ${lib.concatStringsSep "|" (lib.attrNames cfg.isolated)}) echo POWERDEVIL_NO_DDCUTIL=1 ;;
          esac
        '';
      };

    # `sudo reset-<name>`: routine wipe of an isolated account, for when it
    # is used to try things you would not run as yourself. It logs the
    # account out, deletes its home, deletes what it left in the shared temp
    # directories, and recreates an empty home. The account, its uid and its
    # password stay. For a SUSPECTED compromise use the README runbook
    # instead: that one keeps the evidence, this one destroys it.
    #
    # Why those places and no others. A process with no groups and no sudo
    # can only leave something behind where its uid can write, and on this
    # host that is the home (shell rc files, ~/.config/autostart,
    # ~/.config/systemd/user, ~/.local/share/flatpak, ~/.var/app), plus /tmp,
    # /var/tmp and /dev/shm. Also linger, which lets its user services start
    # at boot with nobody logged in. Checked 2026-12-01: cron and atd are both
    # off, and /run/user/<uid> plus SysV IPC are removed by logind's
    # RemoveIPC once the user is logged out. Anything that got ROOT survives
    # all of this. See the option docs and the README.
    environment.systemPackages = lib.mapAttrsToList
      (name: _u:
        let
          u = config.users.users.${name};
        in
        pkgs.writeShellApplication {
          name = "reset-${name}";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.findutils
            pkgs.procps
            config.systemd.package
          ];
          text = ''
            user=${lib.escapeShellArg name}
            home=${lib.escapeShellArg u.home}
            mode=${lib.escapeShellArg u.homeMode}

            if [ "$(id -u)" -ne 0 ]; then
              echo "reset-$user: needs root. Run: sudo reset-$user" >&2
              exit 1
            fi
            uid=$(id -u "$user")
            group=$(id -gn "$user")
            # Belt and braces: the name is fixed at build time and the module
            # asserts it is not the primary user, but never rm -rf anything
            # that is not a normal user's home under /home.
            if [ "$uid" -lt 1000 ]; then
              echo "reset-$user: uid $uid is a system account, refusing" >&2
              exit 1
            fi
            case "$home" in
              /home/?*) ;;
              *) echo "reset-$user: home $home is not under /home, refusing" >&2; exit 1 ;;
            esac

            if [ "''${1-}" != "--yes" ]; then
              echo "This deletes EVERYTHING in $home (Roblox login, downloads, settings)"
              echo "and logs $user out, killing anything it is running."
              printf 'Type %s to continue: ' "$user"
              read -r answer
              if [ "$answer" != "$user" ]; then
                echo "Cancelled, nothing changed."
                exit 1
              fi
            fi

            echo "1/4 Logging $user out and stopping its processes"
            loginctl disable-linger "$user" 2>/dev/null || true
            loginctl terminate-user "$user" 2>/dev/null || true
            systemctl stop "user@$uid.service" 2>/dev/null || true
            pkill -KILL -U "$uid" || true
            for _ in $(seq 20); do
              pgrep -U "$uid" >/dev/null || break
              sleep 0.5
            done
            if pgrep -U "$uid" >/dev/null; then
              echo "reset-$user: these refuse to die, nothing deleted:" >&2
              ps -U "$uid" -o pid,cmd >&2
              exit 1
            fi

            echo "2/4 Deleting $home ($(du -sh -- "$home" 2>/dev/null | cut -f1 || echo empty))"
            # --one-file-system: never follow into another mount.
            rm -rf --one-file-system -- "$home"
            if [ -e "$home" ]; then
              echo "reset-$user: $home could not be fully deleted (a btrfs subvolume or mount inside it?)" >&2
              exit 1
            fi

            echo "3/4 Deleting $user's files in /tmp, /var/tmp and /dev/shm"
            for d in /tmp /var/tmp /dev/shm; do
              n=$({ find "$d" -xdev -depth -user "$uid" -print -delete 2>/dev/null || true; } | wc -l)
              echo "    $d: $n removed"
            done

            echo "4/4 Creating a fresh, empty $home"
            install -d -m "$mode" -o "$user" -g "$group" -- "$home"

            echo "Done. $user is clean; its password is unchanged."
            echo "Sober will need a fresh Roblox login on that account."
          '';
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
