{ config, lib, ... }:

let
  cfg = config.arctic.security.kernel;
  virt = config.arctic.virt.libvirt.enable;
in
{
  # `disableRadios` was ONE switch over TWO radios, so there was no way to keep
  # the WiFi side dark while bringing Bluetooth up — which is exactly what this
  # host needed. Removed rather than aliased: an alias would have had to pick one
  # of the two meanings and would have been wrong half the time.
  imports = [
    (lib.mkRemovedOptionModule [ "arctic" "security" "kernel" "disableRadios" ] ''
      Split into arctic.security.kernel.disableWifi and
      arctic.security.kernel.disableBluetooth, because the two radios are now
      controlled independently. The old `disableRadios = true` is exactly
      `disableWifi = true; disableBluetooth = true;`.
    '')
  ];

  options.arctic.security.kernel = {
    hardenSysctl = lib.mkEnableOption "hardened sysctl values" // { default = true; };
    hardenParams = lib.mkEnableOption "hardened boot.kernelParams" // { default = true; };
    blacklistModules = lib.mkEnableOption "blacklisting rarely-used protocol/filesystem modules" // { default = true; };

    disableWifi = lib.mkEnableOption ''
      blacklisting the WiFi driver outright (iwlwifi, and iwlmvm with it).

      Off by default, unlike blacklistModules above: that list is safe
      anywhere, this one is a statement about a specific machine. Correct for
      a desktop that lives on Ethernet, wrong for anything that leaves the
      desk — so it is opted into per host, never assumed.

      This is what Plasma's airplane mode only looks like it does for WiFi:
      that toggle drives NetworkManager, which leaves the driver loaded and the
      radio present — `nmcli radio all` reads disabled while the hardware is
      still there to be re-enabled by anything that can talk to NetworkManager
    '';

    disableBluetooth = lib.mkEnableOption ''
      blacklisting the Bluetooth driver outright (btusb).

      Same reasoning as disableWifi, and the same per-host opt-in — but note
      the two are genuinely independent, which is why they are two options.
      A desktop on Ethernet that still wants a Bluetooth headset wants
      disableWifi on and this one OFF.

      Leaving this ON while arctic.desktop.bluetooth.enable is also on is the
      one combination that looks like it works and does not: bluetoothd starts
      happily, finds no adapter, and every pairing attempt fails with no useful
      error. There is an assertion against it in desktop/bluetooth.nix
    '';

    sysrq = lib.mkOption {
      type = lib.types.int;
      default = 16;
      example = 0;
      description = ''
        Value for kernel.sysrq.

        Do NOT set 0 on this machine. With an out-of-tree GPU driver and a
        Wayland compositor, Alt+SysRq is the only clean way out of a wedged
        session — and cutting power to a btrfs filesystem is a worse outcome
        than the local-attacker scenario sysrq=0 defends against.

          0   disabled
          16  sync only (default here)
          176 sync + remount-ro + reboot
          1   everything
      '';
    };

    initOnFree = lib.mkEnableOption ''
      init_on_free=1, which zeroes pages as they are freed.

      Off by default: of every hardening parameter here this is the one that
      shows up in frametime graphs, because games are allocation-heavy. Turn
      it on and A/B the 1% lows in MangoHud before keeping it
    '';

    crashBacktraces = lib.mkEnableOption ''
      systemd-coredump in backtrace-only mode: every crash is logged to the
      journal with a stack trace, and the core itself is thrown away.

      `coredumpctl list` then shows what crashed and when, and `coredumpctl
      info <pid>` shows the backtrace. `coredumpctl debug` does NOT work,
      because no core is kept (Storage=none).

      Why this and not plain "off". "Off" (systemd.coredump.enable = false)
      does not stop core dumps. It sets kernel.core_pattern = "core", so any
      SERVICE (which never passes through PAM, and inherits pid 1's unlimited
      core limit) still writes a raw `core` file into its working directory,
      unmanaged and never cleaned up. And it leaves no record at all. Found
      2026-12-01: the Switch User greeter's kwin crashed twice and the only
      trace was one "KCrash: ... crashing" line.

      What stays protected. Login sessions keep the hard core limit of 0 from
      security/sudo.nix, and systemd-coredump honours it: it logs "Resource
      limits disable core dumping" and never reads that process's memory. So
      Firefox, the password manager, gpg-agent and the rest of your session
      only ever get a one-line crash record. Services and the SDDM greeter
      (whose PAM stack has no pam_limits) get the full backtrace.

      The cost. The core is spooled to an already-deleted file under
      /var/lib/systemd/coredump on the encrypted root while it is being read,
      then freed. The journal entry keeps the crashed process's command line
      and environment (COREDUMP_ENVIRON) until the journal rotates, so a
      secret passed through an environment variable to a crashing service
      would persist there
    '';

    ipv6PrivacyExtensions = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        IPv6 privacy extensions (RFC 4941), via networking.tempAddresses.

        Without these the IPv6 address embeds a stable interface identifier
        that follows you across every network and site — a supercookie no
        browser setting can clear.

        Note this is already NixOS's default whenever IPv6 is enabled; it is
        set explicitly here so the property is visible rather than inherited.
        Do NOT implement it as a raw net.ipv6.conf.*.use_tempaddr sysctl —
        network-interfaces.nix already defines those and you get a
        "defined multiple times" eval error.
      '';
    };
  };

  config = lib.mkMerge [

    # ── sysctl ─────────────────────────────────────────────────────────────
    (lib.mkIf cfg.hardenSysctl {
      boot.kernel.sysctl = {
        # ── network ────────────────────────────────────────────────────────
        # rp_filter stays at 2 (loose). Strict (1) breaks WireGuard's fwmark
        # policy routing and LAN discovery (LocalSend, Steam Remote Play).
        "net.ipv4.conf.all.rp_filter" = 2;
        "net.ipv4.conf.default.rp_filter" = 2;

        "net.ipv4.conf.all.accept_redirects" = 0;
        "net.ipv4.conf.default.accept_redirects" = 0;
        "net.ipv4.conf.all.secure_redirects" = 0;
        "net.ipv4.conf.default.secure_redirects" = 0;
        "net.ipv4.conf.all.send_redirects" = 0;
        "net.ipv4.conf.default.send_redirects" = 0;
        "net.ipv4.conf.all.accept_source_route" = 0;
        "net.ipv4.conf.default.accept_source_route" = 0;
        "net.ipv6.conf.all.accept_redirects" = 0;
        "net.ipv6.conf.default.accept_redirects" = 0;
        "net.ipv6.conf.all.accept_source_route" = 0;

        # Deliberately NOT setting net.ipv6.conf.all.accept_ra = 0. It appears
        # in most hardening lists, but on a machine that gets IPv6 by SLAAC
        # from the router it means no IPv6 address at all — and it would
        # contradict the privacy extensions below, which only apply to
        # addresses RA gives you in the first place.

        "net.ipv4.tcp_syncookies" = 1;
        "net.ipv4.tcp_rfc1337" = 1; # drop RFC1337 TIME-WAIT assassination
        "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
        "net.ipv4.icmp_ignore_bogus_error_responses" = 1;
        "net.ipv4.conf.all.log_martians" = 1;

        # Bigger socket buffers: helps Steam download throughput and
        # WireGuard, costs nothing.
        "net.core.rmem_max" = 7500000;
        "net.core.wmem_max" = 7500000;

        # ── kernel ─────────────────────────────────────────────────────────
        "kernel.kptr_restrict" = 2; # hide kernel pointers, even from root
        "kernel.dmesg_restrict" = 1; # `sudo dmesg` still works
        "kernel.kexec_load_disabled" = 1; # no live kernel replacement
        "kernel.randomize_va_space" = 2;
        "kernel.sysrq" = cfg.sysrq;

        # 1 (restricted) not 2/3: 2 and 3 break gdb, RenderDoc and Nsight.
        "kernel.yama.ptrace_scope" = 1;

        "kernel.unprivileged_bpf_disabled" = 1;
        "net.core.bpf_jit_harden" = 2;
        "dev.tty.ldisc_autoload" = 0;

        # ── filesystem ─────────────────────────────────────────────────────
        "fs.protected_hardlinks" = 1;
        "fs.protected_symlinks" = 1;
        "fs.protected_fifos" = 2;
        "fs.protected_regular" = 2;
        "fs.suid_dumpable" = 0;

        # ── memory ─────────────────────────────────────────────────────────
        # Low swappiness suits a 31 GiB desktop: keep pages resident rather
        # than paging out under game load.
        "vm.swappiness" = 10;
      };

      # "default" == prefer temporary addresses for outgoing connections.
      # Goes through the NixOS option, not a raw sysctl — see the option docs.
      networking.tempAddresses = lib.mkIf cfg.ipv6PrivacyExtensions "default";

      # NOT set, each for a specific reason. Please don't helpfully add them:
      #
      #   kernel.unprivileged_userns_clone
      #       A Debian/hardened-kernel patch that does not exist on nixpkgs'
      #       kernel. It was set here for a long time and every boot logged
      #       "Couldn't write '1' to 'kernel/unprivileged_userns_clone'".
      #       Use security.unprivilegedUsernsClone on a patched kernel.
      #
      #   user.max_user_namespaces = 0 / security.allowUserNamespaces = false
      #       Breaks Steam's pressure-vessel runtime (most Proton titles),
      #       flatpak/bwrap (i.e. Sober, i.e. Roblox), and nix's build sandbox
      #       (nixpkgs has an explicit assertion for that last one).
      #
      #   vm.max_map_count
      #       nixpkgs already sets 1048576 via mkDefault. Never lower it:
      #       several DX12/Proton titles hard-fail below ~262144.
      #
      #   kernel.perf_event_paranoid = 3
      #       Breaks perf, intel_gpu_top and GPU profilers. MangoHud is
      #       unaffected (Vulkan layer + NVML), but it is a bad trade on a
      #       single-user desktop.

      # The default systemd-coredump STORES full cores (Storage=external), and
      # those contain decrypted secrets and session keys. So it is either off
      # or in backtrace-only mode, never the default. See crashBacktraces for
      # why "off" is not as off as it sounds.
      #
      # (This comment used to say PAM's core limit does not bind
      # systemd-coredump. Wrong, checked 2026-12-01: systemd-coredump reads the
      # crashing process's RLIMIT_CORE and skips the dump when it is 0. What
      # PAM does not reach is services, which never open a PAM session.)
      systemd.coredump.enable = cfg.crashBacktraces;
    })

    # ── crash backtraces ───────────────────────────────────────────────────
    (lib.mkIf cfg.crashBacktraces {
      systemd.coredump.enable = true;
      systemd.coredump.settings.Coredump = {
        # Log the crash and its stack trace, keep no core.
        Storage = "none";
        # Cap on how much of a core gets read to build the trace. The thing
        # this was enabled to catch, the greeter's kwin_wayland, is ~0.3 GiB
        # anonymous memory (arctic's own kwin measured 2026-12-01: 280 MB
        # RssAnon). The default is 32G on 64-bit, which would let one huge
        # crashing service spool tens of GB to disk.
        ProcessSizeMax = "4G";
      };
      # Masked: Plasma's DrKonqi hook (WantedBy=systemd-coredump@.service).
      # It exists to open a crash dialog from the stored core, and with
      # Storage=none there is never one. Measured 2026-12-01, the first day
      # this was on: one test crash started a loop. The launcher found no
      # display from the user manager and aborted, that abort was itself a
      # crash, which launched it again, 196 times in ~1 min until systemd's
      # start limit stopped it. Masking a unit that does not exist (no
      # Plasma) is harmless.
      systemd.services."drkonqi-coredump-processor@".enable = false;
      # Same hook, user side: at every login it replays past crashes from the
      # journal looking for cores. Measured 2026-12-23: it found none, ran into
      # its own 30 min RuntimeMaxSec (900 MB peak) and left a failed user unit.
      systemd.user.services.drkonqi-coredump-pickup.enable = false;
      # systemd ships sysctl.d/50-coredump.conf with fs.suid_dumpable = 2.
      # NixOS's own 60-nixos.conf sorts later and keeps it at 0 (set above
      # when hardenSysctl), so setuid and file-capability programs (sudo,
      # the kwin_wayland cap wrapper) still never dump.
    })

    # ── kernel command line ────────────────────────────────────────────────
    (lib.mkIf cfg.hardenParams {
      boot.kernelParams = [
        "slab_nomerge" # blocks cross-cache heap-spray techniques
        "init_on_alloc=1" # kills a large class of uninit-memory bugs
        "page_alloc.shuffle=1" # freelist randomisation
        "randomize_kstack_offset=on" # per-syscall kernel stack offset
        "vsyscall=none" # only affects pre-2013 static 64-bit binaries
      ]
      ++ lib.optional cfg.initOnFree "init_on_free=1"
      ++ lib.optional virt "iommu=pt";

      # NOT set:
      #   lockdown=confidentiality  CONFIG_SECURITY_LOCKDOWN_LSM is not set in
      #                             nixpkgs' kernel — the parameter is inert.
      #   module.sig_enforce=1      CONFIG_MODULE_SIG is not set — inert, and
      #                             logs "Unknown kernel command line parameters".
      #   debugfs=off               breaks ftrace/perf/bpftrace for negligible
      #                             gain against a threat model with no local
      #                             attacker.
      #   nosmt                     halves throughput on a 12600K to defend
      #                             against cross-HT side channels that need a
      #                             hostile co-tenant, which a desktop has not.
      #   mitigations=off           the opposite of hardening. Listed only
      #                             because gaming guides push it.
    })

    # ── module blacklist ───────────────────────────────────────────────────
    (lib.mkIf cfg.blacklistModules {
      boot.blacklistedKernelModules = [
        # uncommon network protocols, all with a history of CVEs
        "dccp"
        "sctp"
        "rds"
        "tipc"
        # uncommon filesystems — auto-mount of a crafted image is the risk
        "cramfs"
        "freevxfs"
        "jffs2"
        "hfs"
        "hfsplus"
        # DMA attack surface
        "firewire-core"
      ];

      # Deliberately NOT blacklisted, both of which used to be:
      #   udf          needed to mount UDF optical media and some game ISOs
      #   thunderbolt  this Z690 board exposes USB4/TB4 headers; blacklisting
      #                the module silently kills those ports
    })

    # ── radios ─────────────────────────────────────────────────────────────
    (lib.mkIf cfg.disableWifi {
      boot.blacklistedKernelModules = [
        "iwlwifi" # CNVi WiFi; iwlmvm is loaded by it and dies with it
      ];

      # Recovery does NOT need a rebuild. NixOS writes a plain `blacklist` line
      # into /etc/modprobe.d/nixos.conf, which only stops udev autoloading — an
      # explicit modprobe still works, so a phone hotspot is two commands away
      # even from a TTY with no network:
      #     sudo modprobe iwlwifi && nmcli radio wifi on
      #
      # USB tethering is unaffected either way. That is a cdc_ncm/rndis gadget,
      # not a radio, and it never touches rfkill — so the common "I need mobile
      # data" case does not require undoing any of this.
    })

    (lib.mkIf cfg.disableBluetooth {
      boot.blacklistedKernelModules = [
        "btusb" # the AX201's Bluetooth side, which sits on USB 8087:0026
      ];

      # Same escape hatch as the WiFi side — `sudo modprobe btusb` brings the
      # adapter back without a rebuild. That is a way to TEST the radio, not a
      # way to use it: with no bluetoothd there is still nothing to pair with.
      # Pairing needs arctic.desktop.bluetooth.enable, which cannot be on at
      # the same time as this (asserted in desktop/bluetooth.nix).
    })

    # NOT blacklisted by either of the two above, because neither is a radio:
    #   hid-logitech-hidpp  the Unifying/Lightspeed receiver is proprietary
    #                       2.4 GHz over its own dongle, not Bluetooth
    #   snd-usb-audio       likewise for the Arctis Pro Wireless base station
    # Both keep working with every radio blacklisted.

    # ── assertions ─────────────────────────────────────────────────────────
    {
      assertions = [
        {
          assertion = (config.boot.kernel.sysctl."vm.max_map_count" or 1048576) >= 262144;
          message = "vm.max_map_count below 262144 breaks several Proton titles.";
        }
      ];

      warnings = lib.optional (cfg.hardenSysctl && cfg.sysrq == 0) ''
        arctic.security.kernel.sysrq = 0 disables the Alt+SysRq escape hatch.
        On NVIDIA + Wayland that is the only clean recovery from a wedged
        compositor. Consider 16 (sync) or 176 (sync+remount-ro+reboot).
      '';
    }
  ];
}
