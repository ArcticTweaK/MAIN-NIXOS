{ config, lib, pkgs, ... }:

# ─────────────────────────────────────────────────────────────────────────────
#  Empyrean Control Center: this repository's own control center.
#  Source: pkgs/empyrean-nixos-control (README.md there explains the design).
# ─────────────────────────────────────────────────────────────────────────────

let
  cfg = config.arctic.apps.control;
  user = config.arctic.core.users.primary.name;
in
{
  options.arctic.apps.control = {
    enable = lib.mkEnableOption ''
      Empyrean Control Center, the desktop app that shows and runs this
      computer: live stats and history, health checks, build / review / apply,
      generations, the arctic.* switches, storage and backups.

      Two parts. A small background engine (user service, no Qt) samples and
      remembers; the window talks to it over a socket only this user can open.

      Neither runs as root. Admin actions go through one helper with a fixed
      list of verbs, and polkit asks for the password every time
      (auth_admin, never auth_admin_keep) unless passwordlessCleanup is on. Isolated accounts do not get the
      app, and core/users.nix already sends their admin prompts to nobody.

      nix-manage.sh stays as the way in when the desktop does not start
    '';

    passwordlessCleanup = lib.mkEnableOption ''
      cleaning up without the password: delete a generation, clean old ones,
      check the disk, clear failed markers.

      Only for the primary user in their own active session. Applying a build,
      going back and the emergency clean still ask, because a program running
      as you could use those to take over the computer
    '';
  };

  config = lib.mkIf cfg.enable {
    # Per user on purpose: the sandbox account has no business with it.
    users.users.${user}.packages = [ pkgs.empyrean-nixos-control ];

    # polkit reads actions only from the system path.
    environment.systemPackages = [ pkgs.empyrean-nixos-control.polkitPolicy ];

    # None of these verbs can put new code on the system.
    security.polkit.extraConfig = lib.mkIf cfg.passwordlessCleanup ''
      polkit.addRule(function(action, subject) {
        var easy = [
          "org.empyrean.control.delete-generation",
          "org.empyrean.control.service",
          "org.empyrean.control.reset-failed"
        ];
        if (easy.indexOf(action.id) >= 0 && subject.user == ${builtins.toJSON user} && subject.local && subject.active)
          return polkit.Result.YES;
      });
    '';

    systemd.user.services.empyrean-control-engine = {
      description = "Empyrean Control Center engine";
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      # User units are global; this keeps it out of the isolated accounts.
      unitConfig.ConditionUser = user;
      # A switch started from the app must not kill the app's own engine
      # halfway. The window restarts it once the switch is done.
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
