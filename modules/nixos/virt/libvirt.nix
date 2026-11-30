{ config, lib, ... }:

let
  cfg = config.arctic.virt.libvirt;
in
{
  options.arctic.virt.libvirt = {
    enable = lib.mkEnableOption ''
      libvirt/QEMU virtual machines.

      Note that the `libvirtd` group is effectively root-equivalent: a member
      can define a VM with arbitrary host device passthrough and disk access.

      Also opens DHCP (UDP 67) and DNS (UDP/TCP 53) on `virbr0` in the host
      firewall, and nothing else. libvirt's default NAT network runs dnsmasq
      on that bridge, and libvirt's own nftables table does NOT exempt it from
      the NixOS INPUT chain: an accept in one nftables table does not override
      a drop in another table at the same hook. Without these ports a guest on
      `default` gets no address. Ports rather than `trustedInterfaces`, so a
      guest still cannot reach any other host service. The rule is inert
      until the network is started, since virbr0 does not exist before that
    '';

    isolatedGuests = lib.mkEnableOption ''
      unprivileged QEMU, for the Roblox play VM and the planned disposable
      analysis VM (procedure and domain XML in vm/roblox/).

      Sets `qemu.runAsRoot = false`, so every guest runs as `qemu-libvirtd`
      rather than root, and adds that account to `render` so VirGL can open
      the Intel render node. Never a whole GPU passed through. This applies to
      ALL guests on qemu:///system, not just these two. Only ubuntu26.04 was
      defined when it went live (2026-11-28, system-46), so no disks needed
      re-owning. A disk created by a root QEMU before this was enabled would
      need `chown qemu-libvirtd` to boot.

      Measured 2026-11-28: SPICE GL in the NVIDIA-hosted virt-manager viewer
      fails with `egl_error=0x300c` (EGL_BAD_PARAMETER importing the DMA-BUF).
      What works is egl-headless rendering on the Intel node, with plain SPICE
      carrying the frames. That lives in the guest XML, not here.

      Ruled out: running guests as root to avoid the render-group permission
      (it hides a permission error behind full host privilege), and world-
      writable /dev/dri nodes
    '';

    defaultNetwork = lib.mkEnableOption ''
      starting libvirt's `default` NAT network (virbr0 + dnsmasq) at boot.

      Without it the network comes up inactive after every reboot, and any
      guest attached to it refuses to start: "Requested operation is not
      valid: network 'default' is not active". Hit on arctic 2026-11-29 on
      two consecutive boots. The network is DEFINED by libvirt itself on
      first run; only its running state is missing.

      A oneshot unit rather than `virsh net-autostart default`: autostart is
      a flag kept in /var/lib/libvirt, invisible to this flake and lost on a
      reinstall. The unit only STARTS the network if it is inactive; it never
      defines, edits or undefines it, so it cannot clobber a hand-tuned
      network XML. Cost: one idle bridge and one dnsmasq on every boot, even
      when no VM runs. Leave it off on a host that uses only
      bridged/macvtap guests or none
    '';
  };

  config = lib.mkIf cfg.enable {
    virtualisation.libvirtd.enable = true;
    programs.virt-manager.enable = true;

    # DHCP + DNS for the default NAT network only. Why this is needed at all
    # is in the `enable` description.
    networking.firewall.interfaces.virbr0 = {
      allowedUDPPorts = [ 53 67 ];
      allowedTCPPorts = [ 53 ];
    };

    systemd.services.libvirt-default-network = lib.mkIf cfg.defaultNetwork {
      description = "Start libvirt's default NAT network";
      after = [ "libvirtd.service" ];
      requires = [ "libvirtd.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [ config.virtualisation.libvirtd.package ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      # net-start fails on an already-active network, so check first; that
      # keeps the unit idempotent across `systemctl restart` and switches.
      script = ''
        if virsh -c qemu:///system net-info default | grep -Eq '^Active:[[:space:]]+yes'; then
          echo "network 'default' already active"
        else
          virsh -c qemu:///system net-start default
        fi
      '';
    };

    virtualisation.libvirtd.qemu.runAsRoot = lib.mkIf cfg.isolatedGuests false;
    # VirGL needs the Intel render device, never a whole GPU passed through.
    users.users.qemu-libvirtd.extraGroups = lib.mkIf cfg.isolatedGuests [ "render" ];
  };
}
