{ config, lib, pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Empyrean NixOS Control: this repository's own control center.
#  Source: pkgs/empyrean-nixos-control (README.md there explains the design).
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.apps.control;
  user = config.arctic.core.users.primary.name;
in
{
  options.arctic.apps.control = {
    enable = lib.mkEnableOption ''
      Empyrean NixOS Control, the desktop app that shows and runs this
      computer: live stats and history, health checks, build / review / apply,
      generations, the arctic.* switches, storage and backups.

      Two parts. A small background engine (user service, no Qt) samples and
      remembers; the window talks to it over a socket only this user can open.

      Neither runs as root. Admin actions go through one helper with a fixed
      list of verbs, and polkit asks for the password every time
      (auth_admin, never auth_admin_keep). Isolated accounts do not get the
      app, and core/users.nix already sends their admin prompts to nobody.

      nix-manage.sh stays as the way in when the desktop does not start
    '';
  };

  config = lib.mkIf cfg.enable {
    # Per user on purpose: the sandbox account has no business with it.
    users.users.${user}.packages = [ pkgs.empyrean-nixos-control ];

    # polkit reads actions only from the system path.
    environment.systemPackages = [ pkgs.empyrean-nixos-control.polkitPolicy ];

    systemd.user.services.empyrean-control-engine = {
      description = "Empyrean NixOS Control engine";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      # User units are global; this keeps it out of the isolated accounts.
      unitConfig.ConditionUser = user;
      # A switch started from the app must not kill the app's own engine
      # halfway. The new version starts at the next login.
      restartIfChanged = false;
      path = [
        "/run/wrappers" # pkexec
        "/etc/profiles/per-user/${user}"
        "/run/current-system/sw"
      ];
      serviceConfig = {
        ExecStart = "${lib.getExe pkgs.empyrean-nixos-control} engine";
        Restart = "on-failure";
        RestartSec = 5;
        Nice = 5;
        # Builds run as children of nix-daemon, not here, so this only has to
        # hold the engine and what it starts (nix eval peaks near 1 GB).
        MemoryHigh = "3G";
      };
    };
  };
}
