{ config, lib, ... }:

let
  cfg = config.arctic.core.nix;

  # Passed to nix-collect-garbage, which only understands AGE. The COUNT limit
  # is a separate step below, because nix-collect-garbage has no flag for it —
  # `--delete-generations` is a nix-env operation, not a GC one.
  gcOptions = lib.optionalString (cfg.gc.keepDays != null) "--delete-older-than ${toString cfg.gc.keepDays}d";
in
{
  options.arctic.core.nix = {
    enable = lib.mkEnableOption "nix daemon settings and GC" // { default = true; };

    trustedUsers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "root" ];
      description = ''
        Users granted `trusted-user` status on the nix daemon.

        Be careful here: a trusted user is ROOT-EQUIVALENT. They can set
        `post-build-hook` / `builders` per invocation (which the daemon runs as
        root) and import unsigned paths into the store. Do not add your login
        user "for convenience" — if you need a third-party cache, add it to
        `trustedSubstituters` below instead, which is the narrow version of the
        same permission.
      '';
    };

    trustedSubstituters = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "https://nix-community.cachix.org" ];
      description = "Caches a non-trusted user is allowed to opt into.";
    };

    trustedPublicKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Signing keys matching `trustedSubstituters`.";
    };

    allowUnfree = lib.mkEnableOption "unfree packages" // { default = true; };

    permittedInsecurePackages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Every entry here MUST carry a comment saying what needs it and why the
        risk is accepted. Unexplained entries outlive their reason.
      '';
    };

    gc = {
      enable = lib.mkEnableOption "automatic garbage collection" // { default = true; };
      dates = lib.mkOption {
        type = lib.types.str;
        default = "weekly";
      };
      keepDays = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = 7;
        description = ''
          Age limit: generations younger than this survive GC.

          `null` disables the age rule entirely, which is what you want if
          `keepGenerations` is doing the work — two policies trimming the same
          profile is hard to reason about, and the stricter one silently wins.

          Nullable rather than "set it very high" so that turning the rule OFF
          is visible in the manifest instead of being inferred from a number.
        '';
      };

      keepGenerations = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = null;
        example = 3;
        description = ''
          Count limit: keep only this many system generations, newest first.

          `null` (the default) means no count limit — age alone decides.

          This cannot go through `nix.gc.options`. `nix-collect-garbage` accepts
          only `--delete-old` and `--delete-older-than`; deleting by COUNT is
          `nix-env --delete-generations +N`, a different command on a different
          profile. So this runs as an ExecStartPre on the existing nix-gc
          service rather than as its own timer — one schedule, one log, and the
          trim always happens before the collection that makes it effective.

          `+N` keeps the N most recent generations and never deletes the running
          one. Deleted generations also have to leave the BOOT MENU, or the
          firmware offers entries whose store paths are gone; ExecStartPost
          re-runs `switch-to-configuration boot` to rewrite (and, under Secure
          Boot, re-sign) the entries. Pair it with
          `arctic.core.boot.configurationLimit` so the menu never grows past
          this either.

          THIS IS YOUR ROLLBACK WINDOW. At 3, a bad build plus two more rebuilds
          is enough to lose the last generation you knew was good — and on this
          host "known good" includes "boots with Secure Boot". Low numbers are a
          disk-space trade, and this machine has 710 GB free.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    nixpkgs.config = {
      allowUnfree = cfg.allowUnfree;
      permittedInsecurePackages = cfg.permittedInsecurePackages;
    };

    nix.settings = {
      experimental-features = [ "nix-command" "flakes" ];
      auto-optimise-store = true;
      sandbox = true;
      max-jobs = "auto";
      cores = 0;

      # nixpkgs' own config/nix.nix already adds "root" unconditionally. Passing
      # it again made the live value [ "root" "root" ] (measured 2026-12-02).
      # It was harmless, but invariant I1 reads `[ "root" ]`.
      trusted-users = lib.subtractLists [ "root" ] cfg.trustedUsers;
      trusted-substituters = cfg.trustedSubstituters;
      trusted-public-keys = cfg.trustedPublicKeys;

      # Keep build inputs of the current system around so `nix develop` and
      # rebuilds after a GC don't re-download the world.
      keep-outputs = true;
      keep-derivations = true;
    };

    nix.gc = lib.mkIf cfg.gc.enable {
      automatic = true;
      dates = cfg.gc.dates;
      options = gcOptions;
    };

    # The count limit, bolted onto the GC service rather than given its own
    # timer. Order matters and is the reason this is not two units: trimming
    # generations only frees disk once the collection runs, and collecting
    # before trimming would keep everything the old generations still root.
    systemd.services.nix-gc = lib.mkIf (cfg.gc.enable && cfg.gc.keepGenerations != null) {
      serviceConfig = {
        ExecStartPre = [
          (
            "${config.nix.package}/bin/nix-env --profile /nix/var/nix/profiles/system "
            + "--delete-generations +${toString cfg.gc.keepGenerations}"
          )
        ];

        # Generations are gone from the profile but their boot entries are not.
        # Rewriting them here keeps the menu honest; under lanzaboote this also
        # re-signs, which is why it runs as part of the same root service and
        # not from a user's shell. `-` so a bootloader hiccup reports without
        # failing a garbage collection that already succeeded.
        ExecStartPost = [ "-/run/current-system/bin/switch-to-configuration boot" ];
      };
    };
  };
}
