# Roblox play VM and disposable analysis VM

Two libvirt guests on `qemu:///system`, kept separate on purpose:

- **Play VM**: libvirt domain `ubuntu26.04`. **Built and in use.** Runs Sober
  inside the guest with VirGL on the Intel iGPU. Domain XML:
  [roblox-play.xml](roblox-play.xml).
- **Analysis VM**: domain `installer-analysis`. **Planned only.** No disk, no
  definition, no sample, and no contact with the advertised installer URL. XML:
  [installer-analysis.xml](installer-analysis.xml).

Never run the advertised installer on the host or in the play VM. The host's
own Sober, Cellar and accounts are untouched by anything here.

## Status (2026-11-29)

| Item | State | Evidence |
|---|---|---|
| `arctic.virt.libvirt.isolatedGuests` | **live** since system-46 (2026-11-28) | `id qemu-libvirtd` shows `render`; `/var/lib/libvirt/qemu.conf` has `user = "qemu-libvirtd"` |
| virbr0 DHCP/DNS firewall rule | **live** | `iifname virbr0 udp dport { 53, 67 } accept` in the running ruleset |
| `ubuntu26.04` domain + 40 GiB qcow2 | **defined**, autostart off | `virsh -c qemu:///system list --all` |
| `default` NAT network | started at boot by `arctic.virt.libvirt.defaultNetwork` | `systemctl status libvirt-default-network` |
| `installer-analysis` | **not created** | no disk, no domain |
| Sober playability in the guest | **not demonstrated** | no measured play session yet |

`isolatedGuests` changes the QEMU user for **every** guest on qemu:///system,
not only these two. Its option description in
`modules/nixos/virt/libvirt.nix` records why, and what was ruled out.

## Host facts this relies on

Measured 2026-11-28: i5-12600K (VT-x), 31 GiB RAM, `/dev/kvm` present,
QEMU 11.1.2 with SPICE, OpenGL, virglrenderer and `virtio-vga-gl`. Intel UHD
770 (i915) creates hardware EGL contexts (GL 4.6 / GLES 3.2). The Intel render
node is addressed by PCI path, `/dev/dri/by-path/pci-0000:00:02.0-render`,
never by `renderD12x` numbering (which can swap with the NVIDIA card between
boots). These prove host prerequisites, not guest frame rate.

## Play VM (`ubuntu26.04`) as built

| Setting | Value | Why |
|---|---|---|
| CPU / RAM | host-passthrough, 4 vCPU / 6 GiB | Start small, measure before raising |
| Machine / firmware | q35, BIOS | |
| Disk | 40 GiB qcow2, virtio, `discard=unmap` | Independent image under `/var/lib/libvirt/images` |
| Guest OS | Ubuntu 26.04 desktop | Installed from a checksum-verified official ISO; ISO since ejected |
| Rendering | `egl-headless` on the Intel render node, virtio-vga-gl, `accel3d=yes` | See "Display path" below |
| Display transport | local SPICE, `listen none`, **GL off** | GL off is deliberate; GL happens in egl-headless |
| Pointer | PS/2 mouse, SPICE `mouse mode='server'`, no tablet | Roblox camera rotation needs relative motion |
| Network | `default` NAT, virtio | Needed to install and play |
| Clipboard | **on** (spicevmc channel) | User-approved exception, play VM only |
| File transfer, shared folders | off / none | |
| USB | empty qemu-xhci controller; no redirdev, no hostdev | No host USB device reaches the guest |
| Sound | ICH9 over SPICE audio | |
| Autostart | off | |

### Display path

Native SPICE GL failed on this host on 2026-11-28 with
`update scanout failed: failed to create EGL image from DMA-BUF:
egl_error=0x300c` (EGL_BAD_PARAMETER) in the NVIDIA-hosted virt-manager
viewer. A separate Mesa/X11 virt-viewer failed too. The working layout splits
the two jobs: `egl-headless` renders on the Intel GPU, and plain SPICE ships
the finished frames. It may be slower than native SPICE GL, because frames are
read back to the CPU. Do not fix display problems by restoring USB or home
sharing, or by adding a SPICE TCP listener.

### What the guest can reach

NAT gives outbound access to the LAN and the internet. It is not a
containment barrier, so never use the play VM for installer analysis. On the
**host**, the NixOS firewall admits only DHCP (UDP 67) and DNS (UDP/TCP 53)
from `virbr0`. Every other host service is closed to the guest. VirGL also
exposes the host's Intel graphics stack to the guest. A VM reduces exposure;
it is not absolute protection against hypervisor bugs.

Keep host credentials out of the guest: no host browser profile, password
manager, SSH keys or Sober data. Only the Roblox account you choose to use
there belongs in it.

### Rebuilding it from scratch

Only if the domain is gone. Never recreate an existing disk.

```bash
sudo test ! -e /var/lib/libvirt/images/ubuntu26.04.qcow2
sudo qemu-img create -f qcow2 /var/lib/libvirt/images/ubuntu26.04.qcow2 40G
sudo chown qemu-libvirtd:qemu-libvirtd /var/lib/libvirt/images/ubuntu26.04.qcow2
sudo chmod 0600 /var/lib/libvirt/images/ubuntu26.04.qcow2
virsh -c qemu:///system define --validate vm/roblox/roblox-play.xml
# The default network starts at boot (arctic.virt.libvirt.defaultNetwork).
```

Then attach a checksum-verified Ubuntu ISO (from ubuntu.com only) to the empty
CD-ROM in virt-manager and install with a fresh local account. Install
`spice-vdagent` in the guest for the clipboard. Eject the ISO afterwards.

## Verify acceleration inside the guest

In a terminal **inside the guest**:

```bash
sudo apt update && sudo apt install mesa-utils
lspci -k | grep -A2 VGA   # expect the virtio_gpu kernel driver
glxinfo -B                # expect a renderer containing "virgl"
```

`direct rendering: Yes` alone proves nothing: llvmpipe, softpipe and
"Software Rasterizer" are CPU rendering. Sober needs GLES 3.0 or better.
`glxgears` is a smoke test, not a benchmark. Never install NVIDIA drivers in
this guest; the host's NVIDIA version is irrelevant to the guest's Mesa.

## Sober inside the guest

```bash
flatpak remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
flatpak install --user flathub org.vinegarhq.Sober
flatpak run org.vinegarhq.Sober
```

In Sober's settings choose OpenGL and the Performance graphics mode (config
keys `"use_opengl": true`, `"graphics_optimization_mode": "performance"` in
`~/.var/app/org.vinegarhq.Sober/config/sober/config.json` inside the guest;
prefer the settings UI so other keys survive). Start with a light experience
at Roblox graphics level 1 and 1280x720. Measure CPU load and responsiveness
over 10 minutes before raising anything.

Upstream advises against VMs without GPU passthrough. This is an experimental
VirGL setup, not a supported configuration and not a way around Roblox
integrity checks. Separately, on 2026-11-29 Sober's "Gameplay Unavailable"
error was an upstream fault (issue #2567, no local fix). Do not blame the VM
for it.

## If the guest falls back to llvmpipe, or Sober fails

Keep clipboard scope, USB and analysis networking unchanged while diagnosing.

1. **Domain:** power off, then check `virsh -c qemu:///system dumpxml
   ubuntu26.04` still has virtio `accel3d='yes'`, the egl-headless entry with
   the by-path render node, and SPICE `listen type='none'`.
2. **Host:** confirm i915 is loaded and the by-path node exists, and that
   `id qemu-libvirtd` lists `render`. Read
   `sudo tail -n 100 /var/log/libvirt/qemu/ubuntu26.04.log` and
   `sudo journalctl -b -u libvirtd -u virtqemud --no-pager`. Do not chmod
   device nodes or switch QEMU back to root to hide a permission error.
3. **Guest:** `journalctl -b -k`, virtio_gpu binding, `glxinfo -B`. Remove any
   `LIBGL_ALWAYS_SOFTWARE` or `MESA_LOADER_DRIVER_OVERRIDE`. Update the guest's
   Mesa and kernel. Recheck after a full guest power cycle, not a reboot.
4. **Sober:** logs are in `~/.var/app/org.vinegarhq.Sober/data/sober/sober_logs/`
   inside the guest. Run `flatpak update` in the guest so its Mesa runtime
   matches. Do not disable Flatpak confinement or grant all-device access as
   a shortcut.
5. **Performance:** tell version-gate, server and Device Trust errors apart from
   graphics failure; more RAM does not fix integrity checks. If acceleration
   works but frame rate is short, measure first, then try 960x540. Raise RAM to
   8 GiB only on evidence of memory pressure. GPU passthrough or reduced
   isolation would be a separate decision.

## Analysis VM (`installer-analysis`): plan, not built

[installer-analysis.xml](installer-analysis.xml): 2 vCPU / 4 GiB, 30 GiB
qcow2, **no network interface**, GL and 3D off, no clipboard, no file transfer,
no USB controller, no channels. It must never share anything with the play VM:
not its disk, accounts, browser sessions or Flatpak data.

If and when it is built (a separate decision):

1. Create a 30 GiB qcow2 at `/var/lib/libvirt/images/installer-analysis.qcow2`
   (owner `qemu-libvirtd`, mode 0600) and define the XML.
2. Install Ubuntu from a verified ISO **offline**. Bring extra tools in on a
   separately verified read-only ISO, never by adding a NIC.
3. Shut down, then snapshot a clean baseline:
   ```bash
   sudo test ! -e /var/lib/libvirt/images/installer-analysis.clean.qcow2
   sudo cp --reflink=auto /var/lib/libvirt/images/installer-analysis.qcow2 \
     /var/lib/libvirt/images/installer-analysis.clean.qcow2
   sudo chmod 0400 /var/lib/libvirt/images/installer-analysis.clean.qcow2
   ```
4. Before every run, `virsh -c qemu:///system domiflist installer-analysis`
   must print no rows, and `dumpxml` must have no interface, filesystem,
   hostdev, redirdev or channel.
5. After every run, confirm `domstate` is `shut off`, then replace only
   `installer-analysis.qcow2` from the baseline (owner `qemu-libvirtd`, mode
   0600). Discarding that disk discards the experiment.

Fetching a sample, transferring it in, and executing it are outside this setup
and need their own authorisation.

## Sources

- https://vinegarhq.org/Sober/Installation.html
- https://vinegarhq.org/Sober/Configuration/index.html
- https://vinegarhq.org/Sober/Troubleshooting.html
- https://libvirt.org/formatdomain.html
