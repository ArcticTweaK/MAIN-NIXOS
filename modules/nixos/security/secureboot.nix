{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.security.secureboot;
in
{
  options.arctic.security.secureboot = {
    enable = lib.mkEnableOption ''
      UEFI Secure Boot via lanzaboote.

      Replaces systemd-boot with a bootloader that signs the kernel, initrd
      and stub with YOUR keys, so firmware refuses to boot anything you did
      not build. This is the control that closes the evil-maid gap left open
      by full-disk encryption: LUKS protects data at rest, but /boot is
      unencrypted and an attacker with physical access can otherwise swap in
      a kernel that captures your passphrase.

      ON THIS BOARD THAT GUARANTEE IS CONDITIONAL. See `firmwareQuirk` below —
      enrolling keys is necessary but NOT sufficient on MSI.

      SAFE WITH NVIDIA ON THIS SYSTEM. The usual worry — Secure Boot engaging
      kernel lockdown and refusing the unsigned out-of-tree NVIDIA module —
      cannot happen here: nixpkgs' kernel is built with
      CONFIG_SECURITY_LOCKDOWN_LSM unset (and CONFIG_MODULE_SIG unset), so
      there is no lockdown LSM for Secure Boot to trigger.

      Confirmed empirically on 2026-08-02 with enforcement active:
          lsm: capability,landlock,yama,bpf,ima     (no lockdown)
          nvidia-smi -> RTX 3070 Ti, driver 595.84, 7 modules loaded

      Requires a one-time firmware step. See README.md phase 6
    '';

    firmwareQuirk = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Documentation only — this option sets nothing. It exists so the
        firmware-side half of Secure Boot cannot be forgotten, because NOTHING
        in this repo can enforce or even observe it.

        ── FQ0001, and why enrolled keys are not enough here ──────────────────
        MSI desktop boards — hundreds of them, this MPG Z690 EDGE WIFI DDR4
        (MS-7D31) included — ship an image execution policy that DEFAULTS TO
        EXECUTING on a Secure Boot policy violation. The firmware performs no
        verification at all and will run any OS or option ROM, signed or not.

        With that default, everything this module does is decorative: keys
        enrol, UKIs get signed, `bootctl` reports "Secure Boot: enabled (user)",
        and firmware boots a tampered binary anyway.

        ── The fix, which lives ONLY in firmware ─────────────────────────────
            Settings -> Advanced -> Windows OS Configuration -> Secure Boot
              Secure Boot Mode ........... Custom
              Image Execution Policy
                Fixed Media .............. Deny Execute
                Removable Media .......... Deny Execute
        Applied on this machine 2026-08-04.

        Leave the Option ROM entries alone unless you mean it: the GPU's option
        ROM must validate or the board will not POST to a display. It is signed
        by the Microsoft UEFI CA, which is exactly why includeMicrosoftKeys
        below stays true.

        ── RE-APPLY AFTER ANY OF THESE ──────────────────────────────────────
        All three reset firmware settings, silently reverting the above while
        leaving Secure Boot looking enabled:
            - a BIOS update            - a CMOS clear
            - "load optimised defaults"

        ── You cannot verify this from the OS ────────────────────────────────
        There is no UEFI variable exposing the execution policy. `sbctl status`
        reports FQ0001 from a STATIC DMI match (board + firmware version/date,
        see quirks/fq0001.go) and keeps reporting it whether or not you have
        applied the fix — so its output is not a signal either way. The only
        real test is empirical: boot a USB stick carrying an unsigned
        EFI/BOOT/BOOTX64.EFI and confirm firmware refuses it.

        A BIOS newer than this board's 1.90 (2022-11-08) may fix the default,
        but clears NVRAM and therefore the enrolled keys. Not worth doing for
        this alone.
      '';
    };

    pkiBundle = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/sbctl";
      description = ''
        Where sbctl keeps the platform keys.

        NOT in git, and not recoverable — if you lose these with Secure Boot
        enforcing, recovery means clearing the keys in firmware. Back the
        directory up alongside the sops age key, and note it is on the
        impermanence persist list.
      '';
    };

    autoProvision = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Let lanzaboote generate and stage the keys itself on first boot,
        instead of running `sbctl create-keys && sbctl enroll-keys` by hand.

        This also flips `allowUnsigned`, which is what makes a fresh install
        possible at all: the very first nixos-install has to write bootloader
        artifacts to the ESP before any keys exist.
      '';
    };

    includeMicrosoftKeys = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Also enroll Microsoft's certificates.

        Keep this true. Many boards ship option ROMs (notably on discrete
        GPUs) signed only by Microsoft's UEFI CA; excluding them can leave you
        with a machine that will not POST to a display. lanzaboote asserts
        this unless you explicitly acknowledge the brick risk.

        Verified enrolled: `sbctl status` reports `Vendor Keys: microsoft`.
      '';
    };

    measureUserRecords = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Let systemd measure user records into a TPM NvPCR at login
        (systemd-pcrlogin@.service).

        Turn this OFF on hardware whose TPM has no free NV index. The unit is
        gated on `ConditionSecurity=measured-os`, which is FALSE under plain
        systemd-boot and TRUE under lanzaboote — so enabling Secure Boot is
        what makes a latent TPM limitation start showing up as a failed unit:

            Esys_NV_DefineSpace() ErrorCode (0x0000014b)
            Failed to extend NvPCR index 'login': No space left on device

        Nothing here consumes those measurements — no systemd-homed, no
        TPM-sealed secrets — so suppressing it loses nothing real and keeps
        `systemctl --failed` meaningful. Note this does NOT preclude
        TPM-backed LUKS later: systemd-cryptenroll seals into the LUKS2
        header, not into TPM NV space.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # lanzaboote replaces systemd-boot rather than sitting alongside it.
    boot.loader.systemd-boot.enable = lib.mkForce false;

    # The tool you need when the machine will not boot should not require
    # remembering a store path. `sbctl verify` and `sbctl enroll-keys` are both
    # in the README recovery path; the devshell alone does not cover it,
    # because sudo resets PATH.
    environment.systemPackages = [ pkgs.sbctl ];

    systemd.suppressedSystemUnits =
      lib.optional (!cfg.measureUserRecords) "systemd-pcrlogin@.service";

    boot.lanzaboote = {
      enable = true;
      inherit (cfg) pkiBundle;

      # Read from the boot module rather than declared again here. lanzaboote
      # replaces systemd-boot outright, so its own configurationLimit is the
      # only one that takes effect once Secure Boot is on — the number belongs
      # to the bootloader question, not the Secure Boot question, and stating
      # it twice is how the two drift apart.
      inherit (config.arctic.core.boot) configurationLimit;

      autoGenerateKeys.enable = cfg.autoProvision;

      autoEnrollKeys = lib.mkIf cfg.autoProvision {
        enable = true;
        inherit (cfg) includeMicrosoftKeys;
        # Requires a manual reboot into firmware to complete enrollment, which
        # is the point at which you get to change your mind.
        autoReboot = false;
      };
    };
  };
}
