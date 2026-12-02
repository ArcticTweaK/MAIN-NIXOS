{ config, lib, pkgs, ... }:

let
  cfg = config.arctic.gpu.nvidia;
in
{
  options.arctic.gpu.nvidia = {
    enable = lib.mkEnableOption "the NVIDIA proprietary driver stack";

    open = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Use the open-source kernel module. Correct for Turing (RTX 20xx) and
        newer — this host is an RTX 3070 Ti (Ampere). Set false for Pascal and
        older, where the open module does not support the GPU at all.
      '';
    };

    branch = lib.mkOption {
      type = lib.types.enum [ "stable" "beta" "production" "latest" ];
      default = "stable";
      description = "nixpkgs driver branch. Ignored while `pinnedDriver` is set.";
    };

    pinnedDriver = lib.mkOption {
      type = lib.types.nullOr (lib.types.attrsOf lib.types.str);
      default = null;
      example = {
        version = "595.112.07";
        sha256_64bit = "sha256-...";
        openSha256 = "sha256-...";
        settingsSha256 = "sha256-...";
        persistencedSha256 = "sha256-...";
      };
      description = ''
        Build one exact driver release with `nvidiaPackages.mkDriver` instead
        of whatever `branch` currently points at.

        Why it exists: a nixpkgs bump moves `stable` to a new driver with no
        say from this repo, and a driver regression shows up as a black screen
        with nothing to roll back except the whole nixpkgs input. This lets
        the driver stay on a release known to work while everything else
        moves forward. The hashes are copied from the nixpkgs revision that
        shipped that release (pkgs/os-specific/linux/nvidia-x11/default.nix).

        A pin is a debt: re-test the branch driver on each nixpkgs bump and
        drop the pin once it works, because an old driver eventually stops
        building against newer kernels.
      '';
    };

    vaapi = lib.mkEnableOption "nvidia-vaapi-driver for hardware video decode" // { default = true; };

    powerManagement = lib.mkEnableOption "suspend/resume power management (laptops)";
  };

  config = lib.mkIf cfg.enable {
    services.xserver.videoDrivers = [ "nvidia" ];

    hardware.graphics = {
      enable = true;
      # 32-bit userspace is non-negotiable for Steam, Proton and Wine.
      enable32Bit = true;
      extraPackages = lib.mkIf cfg.vaapi [ pkgs.nvidia-vaapi-driver ];
    };

    hardware.nvidia = {
      modesetting.enable = true;
      inherit (cfg) open;
      powerManagement.enable = cfg.powerManagement;
      nvidiaSettings = true;
      package =
        if cfg.pinnedDriver != null then
          config.boot.kernelPackages.nvidiaPackages.mkDriver cfg.pinnedDriver
        else
          config.boot.kernelPackages.nvidiaPackages.${cfg.branch};
    };
  };
}
