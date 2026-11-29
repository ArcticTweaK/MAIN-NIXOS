{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.core.boot;
in
{
  options.arctic.core.boot = {
    enable = lib.mkEnableOption "core boot configuration" // { default = true; };

    kernelPackage = lib.mkOption {
      type = lib.types.raw;
      default = pkgs.linuxPackages_6_12;
      defaultText = "pkgs.linuxPackages_6_12";
      description = ''
        Kernel package set. Pinned rather than `linuxPackages_latest` because the
        NVIDIA out-of-tree module regularly lags the newest kernel by a release
        or two, and a kernel the driver won't build against is an unbootable GPU.
      '';
    };

    configurationLimit = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      example = 3;
      description = ''
        How many generations the boot menu may list. `null` means all of them.

        This trims the MENU, not the generations: entries beyond the limit stop
        being offered at boot while the generations themselves stay on disk and
        remain rollback targets from a running system. To limit the generations
        as well, set `arctic.core.nix.gc.keepGenerations` — the two are separate
        knobs on purpose, and are usually set to the same number.

        Relevant here because the ESP is 1 GB and every entry carries a kernel
        and an initrd. Under Secure Boot each is also a signed bundle, so the
        limit is applied by the lanzaboote module rather than systemd-boot —
        see security/secureboot.nix, which reads this value.
      '';
    };

    tmpfsSize = lib.mkOption {
      type = lib.types.str;
      default = "50%";
      description = ''
        Size of the /tmp tmpfs.

        Percentages, not absolutes: the nix daemon builds in /tmp, and a fixed
        size at or near total RAM lets one large Chromium/Electron build OOM the
        whole machine.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.loader.systemd-boot.enable = lib.mkDefault true;
    boot.loader.efi.canTouchEfiVariables = true;

    # Set even though secureboot.nix force-disables systemd-boot: this is the
    # value that applies whenever Secure Boot is OFF, and leaving it unset would
    # make the menu depth quietly depend on which bootloader is in use.
    boot.loader.systemd-boot.configurationLimit = cfg.configurationLimit;

    boot.kernelPackages = cfg.kernelPackage;

    # NO boot.initrd.systemd.enable here, and its absence is the setting.
    #
    # This host has always used the systemd initrd — better LUKS handling,
    # proper unit ordering, and the prerequisite for TPM/FIDO2 unlock should we
    # ever want it. As of the 2026-10-24 nixpkgs bump that is no longer a
    # choice: scripted initrd was deleted upstream and
    # `boot.initrd.systemd.enable` became a mkRemovedOptionModule, so DEFINING
    # it — even as true — is now a build error.
    #
    # Nothing about this machine's boot changed when the line went away; the
    # behaviour it asked for is simply the only behaviour there is. Do not
    # "restore" it. The LUKS unlock in disko.nix (crypttabExtraOpts
    # x-initrd.attach) and lanzaboote signing the initrd both depend on the
    # systemd initrd and both still hold.

    boot.tmp = {
      useTmpfs = true;
      tmpfsSize = cfg.tmpfsSize;
      cleanOnBoot = true;
    };
  };
}
