{ config, lib, ... }:

let
  cfg = config.arctic.virt.libvirt;
in
{
  options.arctic.virt.libvirt = {
    enable = lib.mkEnableOption ''
      libvirt/QEMU virtual machines.

      Note that the `libvirtd` group is effectively root-equivalent: a member
      can define a VM with arbitrary host device passthrough and disk access
    '';

    isolatedGuests = lib.mkEnableOption ''
      unprivileged QEMU for the isolated play and disposable analysis guests.
      Device sharing and networking are specified per guest in vm/roblox/*.xml.
      Changing the QEMU user can require ownership fixes for existing VM disks.
    '';
  };

  config = lib.mkIf cfg.enable {
    virtualisation.libvirtd.enable = true;
    programs.virt-manager.enable = true;

    virtualisation.libvirtd.qemu.runAsRoot = lib.mkIf cfg.isolatedGuests false;
    # VirGL needs the Intel render device, never a whole GPU passed through.
    users.users.qemu-libvirtd.extraGroups = lib.mkIf cfg.isolatedGuests [ "render" ];
  };
}
