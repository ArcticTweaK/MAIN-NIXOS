# arctic — NixOS configuration

A single-host NixOS flake built so the machine can be destroyed and rebuilt
from this repo plus two backed-up key files.

**Host:** `arctic` — i5-12600K · RTX 3070 Ti · Samsung 980 PRO 1 TB · KDE Plasma 6
(Wayland) · Steam + Proton-GE + gamescope · Roblox via Sober.

```
nixos-rebuild switch --flake ~/nixos-config#arctic     # or: manage
```

---

## Layout

```
flake.nix              inputs, mkHost, diskoConfigurations, checks, devShell
lib/mkHost.nix         the one place a machine is assembled
hosts/arctic/
  default.nix          THE MANIFEST — the only file that flips arctic.* switches
  hardware.nix         generate-config output, minus filesystems
  disko.nix            LUKS+btrfs layout — owns the filesystems
modules/nixos/         core desktop gaming network security virt apps disk
modules/home/          shell dev terminal desktop
secrets/arctic.yaml    sops-encrypted, committed
.sops.yaml             age recipients, public
EMPYREAN.md            the manual — module system, conventions, recipes
```

This file is the **runbook**: install, recover, verify. `EMPYREAN.md` is the
**manual**: how the config is built and where to put the next thing you add.

Every feature is a typed `arctic.*` option with a default. To change what this
machine does, edit `hosts/arctic/default.nix` — nothing else. To add a second
machine, add `hosts/<name>/` and one `mkHost` call.

Discover options with:

```bash
nix eval .#nixosConfigurations.arctic.options.arctic --apply builtins.attrNames
```

---

## The two files that are not in git

If you lose these, no amount of git history brings the machine back.

| File | What it is | If lost |
|---|---|---|
| `~/.config/sops/age/keys.txt` | age private key | every value in `secrets/` is unrecoverable |
| `/var/lib/sbctl/` | Secure Boot platform keys | clear Secure Boot keys in firmware to recover |

Back both up **off this machine** — password manager and a USB stick you keep
somewhere else. Verify you can read them back before relying on them.

`.gitignore` blocks `key.txt`, `keys.txt`, `*.age` so the private key cannot be
committed next to the files it opens.

---

## Current staging state

Already done — kept here because each has a turn-on procedure below and a
reinstall walks them again in this order.

| Switch | State |
|---|---|
| `arctic.security.secrets.managePasswords` | **on** — real hashes in `secrets/arctic.yaml` |
| `arctic.disk.useDisko` | **on** — the machine runs the LUKS+btrfs layout |
| `arctic.apps.flatpak.uninstallUnmanaged` | **on** — audited 2026-08-01 |
| `arctic.security.secureboot.enable` | **on** — keys enrolled 2026-08-02, firmware policy fixed 2026-08-04 |

Still deliberately off:

| Switch | Turn on when |
|---|---|
| `arctic.disk.impermanence.enable` | once you trust the persist list |
| `arctic.security.apparmor.enable` | never, without hand-written policies — see `apparmor.nix` |

**Secure Boot on this board needs a firmware setting the repo cannot enforce.**
MSI defaults to executing on a policy violation (FQ0001), which makes enrolled
keys decorative. Set `Image Execution Policy → Fixed Media / Removable Media →
Deny Execute`. A BIOS update, CMOS clear or "load optimised defaults" silently
reverts it. Full detail in `arctic.security.secureboot.firmwareQuirk`.

---

# Bootstrap runbook

## Phase 0 — before wiping anything (on the running system)

```bash
cd ~/nixos-config && nix develop        # sops, age, sbctl, mkpasswd, nvd

# 0.1  Put real password hashes in the secrets file.
mkpasswd -m yescrypt                    # type password -> copy the $y$... hash
sops secrets/arctic.yaml                # replace both REPLACE-ME values

# 0.2  Place the age key where the system expects it.
sudo install -d -m 0755 /var/lib/sops-nix
sudo install -m 0600 -o root -g root ~/.config/sops/age/keys.txt \
     /var/lib/sops-nix/key.txt

# 0.3  Flip managePasswords in hosts/arctic/default.nix, then:
sudo nixos-rebuild switch --flake .#arctic

#      VERIFY BEFORE LOGGING OUT. Keep a root shell open on another TTY.
sudo grep '^arctic:' /etc/shadow        # $y$j9T$... = good;  ! = BAD, fix now
ls -l /run/secrets-for-users/
su - arctic                             # in a fresh TTY

# 0.4  Back up the age key off this machine. Verify you can read it back.

# 0.5  Back up what the repo cannot rebuild. Your own files first:
empyrean-backup run && empyrean-backup test   # and have the paper password ready
#      NOT in that backup, copy these yourself:
#      ~/.var/app (Sober's Roblox login lives here)
#      /etc/NetworkManager/system-connections   /var/lib/libvirt
#      ~/.local/share/Steam is ~119 GB — back up or plan to re-download.

# 0.6  Confirm the disk id is unchanged (it survives a wipe).
ls -l /dev/disk/by-id/ | grep -v part

git commit -am "..." && git push
```

## Phase 1 — flip the disko boolean

```diff
  # hosts/arctic/default.nix
- useDisko = false;
+ useDisko = true;
```

```bash
git commit -am "arctic: switch to disko layout" && git push
```

**Do not `nixos-rebuild switch` after this.** The running system would point at
partitions that do not exist yet. This commit is only ever consumed from the
installer.

## Phase 2 — firmware

1. Secure Boot → **Disabled** (or Custom → Reset to Setup Mode). It must not be
   enforcing during the install.
2. CSM off, UEFI-only boot.
3. Boot the NixOS minimal ISO.

## Phase 3 — install

```bash
sudo -i
# network first: plug in ethernet, or `systemctl start wpa_supplicant`

# Restore the age key to the ISO's tmpfs (NOT the target disk yet).
mkdir -p /tmp/keys && chmod 700 /tmp/keys
cp /run/media/<usb>/keys.txt /tmp/keys/key.txt && chmod 600 /tmp/keys/key.txt
nix-shell -p age --run 'age-keygen -y /tmp/keys/key.txt'   # must match .sops.yaml

# Identify the target disk. hosts/arctic/disko.nix deliberately contains a
# placeholder, NOT a real path — the serial is a hardware identifier and this
# repo is public. --disk overrides it, which also means the one destructive
# operation here requires naming the target explicitly.
ls -l /dev/disk/by-id/ | grep -v part

nix --experimental-features "nix-command flakes" \
  run 'github:nix-community/disko/latest#disko-install' -- \
  --flake 'github:<you>/nixos-config#arctic' \
  --disk main /dev/disk/by-id/nvme-Samsung_SSD_980_PRO_1TB_XXXXXXXXXXX \
  --extra-files /tmp/keys/key.txt /var/lib/sops-nix/key.txt \
  --write-efi-boot-entries
```

You will be prompted for the LUKS passphrase during formatting.

`disko-install` copies `--extra-files` into the target *between* mount and
`nixos-install`, so the age key is in place before activation runs. Activation
happens inside `nixos-enter` during `nixos-install`, which is what lets sops
decrypt and `/etc/shadow` get a real hash before you ever reboot.

<details>
<summary>Manual alternative, if you want to inspect between steps</summary>

```bash
nix run 'github:nix-community/disko/latest' -- \
  --mode destroy,format,mount --flake 'github:<you>/nixos-config#arctic'

findmnt -R /mnt && btrfs subvolume list /mnt

install -d -m 0755 /mnt/var/lib/sops-nix
install -m 0600 -o root -g root /tmp/keys/key.txt /mnt/var/lib/sops-nix/key.txt

nixos-install --flake 'github:<you>/nixos-config#arctic' --no-root-password
```
</details>

## Phase 4 — verify BEFORE rebooting

`nixos-enter` ends its activation call with `|| true`, so activation failures
are **swallowed**. Check explicitly.

```bash
grep '^arctic:' /mnt/etc/shadow
#   arctic:$y$j9T$...   GOOD
#   arctic:!            BAD — sops did not decrypt. Diagnose before rebooting:
      ls -l /mnt/var/lib/sops-nix/key.txt
      nixos-enter --root /mnt -- journalctl -b | grep -i sops

# MANDATORY if you skipped managePasswords in phase 0. With no password
# source the account is created "!" (locked) and there is no way in after
# the reboot except booting the ISO again. Harmless to run either way —
# mutableUsers = true means it survives every future rebuild.
nixos-enter --root /mnt -- passwd arctic
nixos-enter --root /mnt -- passwd root

ls /mnt/boot/EFI/Linux/ /mnt/boot/EFI/systemd/
umount -R /mnt && cryptsetup close cryptroot && reboot
```

## Phase 5 — first boot (Secure Boot still off)

```bash
findmnt -t btrfs && sudo btrfs subvolume list / && swapon --show
ls -l /run/secrets-for-users/
journalctl -fu flatpak-managed-install    # Sober et al. install themselves
```

(The pre-disko `filesystems.nix` is already gone from the repo — disko owns the
filesystems.)

## Phase 6 — enroll Secure Boot

Two halves. The repo owns the first; **only you can do the second**, and the
second is what makes it real on this board.

### 6a — the repo half

Set `arctic.security.secureboot.enable = true`, then use `boot`, not `switch` —
this is a bootloader change:

```bash
sudo nixos-rebuild boot --flake ~/nixos-config#arctic

systemctl status generate-sb-keys prepare-sb-auto-enroll
sudo ls -l /var/lib/sbctl/keys        # PK/ KEK/ db/
sudo ls -l /boot/loader/keys/auto/    # PK.auth KEK.auth db.auth
sudo sbctl verify                     # EVERY EFI binary must be signed
```

`sbctl` is installed by the module itself, so it is on PATH from this point.
(The devshell copy does not help under `sudo`, which resets PATH.)

`sbctl verify` is the gate: an unsigned binary **in the boot path** is a machine
that will not boot once enforcement is on. What must be signed is
`EFI/BOOT/BOOTX64.EFI`, `EFI/systemd/systemd-bootx64.efi`, and every
`EFI/Linux/nixos-generation-*.efi`.

**`EFI/nixos/kernel-*.efi` and `initrd-*.efi` are SUPPOSED to be unsigned. Do
not delete them and do not try to sign them — they are load-bearing.**
Lanzaboote's generation files are ~191 KB signed *stubs*, far too small to
contain a 13 MB kernel and a 44 MB initrd; the stub embeds their **hashes** and
loads them from `EFI/nixos/` at boot, so tampering shows up as a hash mismatch
rather than a signature failure. Expect one kernel + one initrd per distinct
version still referenced by a generation. They are cleaned up automatically when
old generations are garbage-collected.

`EFI/systemd/systemd-boot-fallbackx64.efi` also shows unsigned and is not in
either path firmware loads.

**Back up `/var/lib/sbctl/` now, off this machine.** It is not in git and not
recoverable.

Reboot once with Secure Boot still disabled, to prove lanzaboote boots the
machine before adding firmware enforcement as a second variable.

### 6b — the firmware half

In firmware: Secure Boot → **Custom** → **Reset to Setup Mode** → **Enabled**.
Save and exit. systemd-boot enrols the three `.auth` files and the firmware
transitions to User Mode. (The `.auth` files are not deleted afterwards; that
is normal and they are public.) Reboot, then:

```bash
sudo bootctl status | head -12        # Secure Boot: enabled (user)
sudo sbctl status                     # Setup Mode: Disabled, Vendor Keys: microsoft
nvidia-smi && lsmod | grep nvidia     # GPU still works
```

If enrollment does not happen automatically, `sudo sbctl enroll-keys --microsoft`
while firmware is in Setup Mode does it by hand.

**Then, still in firmware — this board needs one more thing:**

```
Settings → Advanced → Windows OS Configuration → Secure Boot
  Image Execution Policy
    Fixed Media ......... Deny Execute
    Removable Media ..... Deny Execute
```

MSI defaults these to *Always Execute*, meaning firmware performs no Secure
Boot verification at all (FQ0001) — enrolled keys and signed UKIs
notwithstanding. Without this step everything above is decorative.

Leave the Option ROM entries alone unless you mean it; the GPU option ROM must
validate or the board will not POST to a display.

**`sbctl status` will keep reporting FQ0001 either way** — it matches on board
model and firmware date, not on your live setting, so it is not a signal. Re-apply
this after any BIOS update, CMOS clear, or "load optimised defaults".

## Phase 7 — after

Your own files, from Proton Drive:

```
empyrean-backup setup                # sign in, then type the password from paper
empyrean-backup restore ~/Restored   # then move what you want into place
```

That holds `~/.ssh`, `~/.gnupg`, `~/.config`, Documents, EMPYREAN, Pictures and
the rest of `arctic.disk.backup.paths`. Restore separately: `~/.var/app`,
NetworkManager connections, Steam.

**Things this config deliberately does not reproduce.** All are a login, not a
restore — which is why they are not worth the complexity of declaring:

| | |
|---|---|
| Proton VPN | open the app, sign in. It recreates its own NetworkManager connections (a wireguard interface plus killswitch and IPv6-leak dummies) |
| WiFi | two networks, `Gaige-Network` and `iPhone`. Retype the PSKs |
| Steam library | sign in, re-download what you still play |
| Roblox | Sober installs declaratively; the login is a login |
| Brave profile | sign in to Brave Sync |

`system.stateVersion` stays `"24.11"`. Never bump it — it is a compatibility
marker for stateful defaults, not a version number.

---

## Verifying the security posture

```bash
# DNS: must show +DNSOverTLS and DNSSEC=yes, no fallback servers
resolvectl status
# and this must stay SILENT while browsing (all queries on :853, not :53)
sudo tcpdump -ni any port 53
# The Ethernet link must list NO DNS servers of its own, and a bare name must
# fail instantly. A 20 s hang means DHCP DNS is back (see dns.nix ignoreDhcpDns).
resolvectl status | grep -A3 'Link .*enp'
time resolvectl query nas             # expect: fast failure, not a timeout

# Disk health (monthly scrub + smartd, disk/health.nix)
sudo btrfs scrub status /
sudo smartctl -H /dev/nvme0n1

# Firewall
sudo nft list ruleset | head -40      # input policy drop, only 53317 open

# Audit trail
sudo ausearch -k privesc | tail
sudo ls -lh /var/log/audit/

# Containers run as you, not root
podman info | grep -i rootless
docker run --rm alpine id             # docker -> podman

# Boot chain
bootctl status
```

**Gaming smoke test — the one that actually matters.** Kernel hardening breaks
games by disabling user namespaces, which Steam's pressure-vessel and
flatpak/bwrap both need:

```
Steam -> launch a Proton title        (proves pressure-vessel works)
Steam -> gamescope session starts
Sober -> Roblox launches and logs in  (proves bwrap works)
MangoHud -> 1% lows unchanged
```

---

## The disposable play account

`arctic.core.users.isolated` declares extra unprivileged logins — currently
`sandbox` (named `roblox-play` until 2026-12-01), which keeps Sober's
credentials and app state out of
`/home/arctic/.var/app`. Read the option docs before trusting it with
anything: it separates **files**, not processes. Same kernel, same GPU driver,
no sudo. Despite its name it is not a security sandbox, and it does not
contain hostile code.

### Daily use

Nothing to install. Sober is a **system** Flatpak (`flatpak list --system`
shows it), so every account on the host can already run it:

```bash
flatpak run org.vinegarhq.Sober
```

Do not `flatpak install --user` it in that account — that duplicates ~2 GiB
for no benefit and puts an undeclared install on a host where
`arctic.apps.flatpak.uninstallUnmanaged = true`. Do not install SYSTEM
flatpaks from that account either. It needs an admin password, and since
2026-12-02 that prompt names `nobody` and cannot succeed (see below).

Switch accounts at the SDDM greeter, not with `su`: the point is a separate
Plasma session with its own `/run/user/<uid>`.

### Prove the isolation actually holds

Run from your own shell. `$HOME` expands before `sudo` does, which is the
point — it passes *your* path to the other account:

```bash
sudo -u sandbox -- ls -a -- "$HOME"      # expect: Permission denied
```

`Permission denied` is the pass condition. If it lists your files, stop and
fix `/home/arctic` (it should be `drwx------`; `homeMode` defaults to `700`).

Files are only half of it. **Localhost servers you run** (a VSCodium Five
Server, a dev server, Jupyter, an app's local API) answer every account on the
machine, whatever your home's mode. On 2026-12-02 a Five Server on
`127.0.0.1:5500` was serving a workspace listing to `sandbox`.
`arctic.core.users.isolation.blockLoopback` stops that. Prove it with any
server of yours that is running:

```bash
python3 -m http.server 8765 --bind 127.0.0.1 &   # or your real server
curl -m 3 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8765/                  # expect: 200
sudo -u sandbox curl -m 3 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8765/  # expect: 000 after 3 s (blocked)
sudo nft list table inet arctic-isolation | grep counter                            # drop counter goes up
kill %1
```

**Never type arctic's password inside the sandbox session.** It is your sudo
password. With `isolation.blockAdminPrompts` on, no genuine prompt in that
session ever asks for it: polkit prompts there name `nobody` and cannot
succeed. So **a sandbox prompt asking for arctic's password is fake, always.**
To install something, do it from your own account. System Flatpaks are visible
to every account. Check the rule from a terminal in the sandbox session:
`pkexec true` should say it is authenticating as `nobody`.

This matters more than usual here. The sandbox runs closed-source third-party
binaries (Sober, and `mk` via `mk-install-both`). Those are exactly the
"actively hostile code" case the `isolated` option says it cannot contain.
These two settings close the two holes found so far. They do not make the
account a sandbox. For a binary you actually distrust, use a VM.

### Routine wipe

Every few days, or whenever you have run something you would not trust in
your own account:

```bash
sudo reset-sandbox
```

It asks you to type the account name, then logs the account out (killing
Sober and anything else it runs), deletes `/home/sandbox`, deletes the
account's files in `/tmp`, `/var/tmp` and `/dev/shm`, turns off linger, and
recreates an empty home. The account and its password stay. You lose the
Roblox login in Sober on that account, and nothing else. Run it from your own
account, not from inside the sandbox session.

That covers every place an account with no groups and no sudo can leave
something behind on this host (cron and atd are off). It does not help if
something got root. For a *suspected* compromise, use the next section
instead: `reset-sandbox` destroys the evidence the runbook below keeps.

### If that account is compromised

Order matters. Containment first, then credentials, then recovery.

```bash
# 1. Cut the network at the machine — unplug Ethernet, kill Wi-Fi.
#    Use a different device for anything sensitive from here on.

# 2. Stop its sessions and keep them from coming back at boot.
sudo loginctl disable-linger sandbox
sudo loginctl terminate-user sandbox

# 3. See what it was doing before you destroy the evidence.
ps -u sandbox -o pid,etime,cmd
sudo journalctl _UID="$(id -u sandbox)" --since "-3 days" --no-pager | tail -100

# 4. Scan the home before deleting it. clamav is already enabled here.
sudo freshclam
sudo clamscan -ri /home/sandbox
```

Then rotate credentials **from a clean device** — Roblox first, then any
email or other account that was signed into inside that session. Changing a
password on the possibly-compromised machine defeats the purpose.

**Quarantine and rebuild the account** (keeps the evidence, gives a fresh
home). `mktemp -d` here creates a root-owned `0700` directory, so the
quarantined files stop being reachable by that uid:

```bash
quarantine=$(sudo mktemp -d /home/.sandbox-quarantine.XXXXXX) \
  && sudo mv -- /home/sandbox "$quarantine/" \
  && sudo nixos-rebuild switch --flake .#arctic
```

The rebuild recreates `/home/sandbox` empty, because the declaration is
still in `hosts/arctic/default.nix`. Set a new password with
`sudo passwd sandbox`.

**Delete it permanently** — remove the `sandbox` entry from
`users.isolated` in `hosts/arctic/default.nix`, then:

```bash
sudo nixos-rebuild switch --flake .#arctic   # drops the account
sudo rm -rf /home/sandbox                # NixOS does not remove homes
```

Deleting the declaration does **not** delete the home directory; that second
command is the part people forget. Check for leftovers afterwards with
`ls -la /home` and `getent passwd sandbox` (expect no output).

### When deleting the account is NOT enough

If anything ran with `sudo`, reached `/home/arctic`, or you cannot establish
where it ran, treat the whole machine as compromised. A generation rollback
will **not** help: it swaps `/nix/store` paths and `/etc`, and leaves every
writable location — `/home` included — exactly as it was. `/.snapshots` is
empty on this host, so there is no btrfs snapshot to fall back to either.
Reinstall from trusted media (Phase 0 onward) and restore from a known-good
backup.

---

## Notes on deliberate choices

Things that look like omissions but are not. Each is explained where it lives.

- **AppArmor is off.** It only loads profiles from `security.apparmor.policies`;
  `packages` adds an include path and loads nothing, and upstream profiles are
  keyed on FHS paths that do not exist on NixOS. Enabled-with-no-policies
  confines nothing while looking like coverage. Landlock stays active either
  way (`lsm=landlock,yama,bpf`).
- **No `lockdown=` or `module.sig_enforce`.** Both are inert on nixpkgs' kernel
  — `CONFIG_SECURITY_LOCKDOWN_LSM` and `CONFIG_MODULE_SIG` are unset. This is
  also why Secure Boot is safe with the NVIDIA module here.
- **`kernel.sysrq = 16`, not 0.** Alt+SysRq is the only clean recovery from a
  wedged NVIDIA/Wayland session; cutting power to btrfs is worse.
- **`rp_filter = 2` (loose), not 1.** Strict breaks WireGuard fwmark routing and
  LAN discovery.
- **No `accept_ra = 0`.** It is in every hardening list, but on a machine using
  SLAAC it means no IPv6 address at all.
- **No fail2ban, no usbguard, no sshd.** Nothing listens, so there is nothing to
  jail; usbguard on a desktop with a Wooting, a Pico and controllers is friction
  without a matching threat.
- **`init_on_free` is off.** The one hardening parameter that shows up in
  frametime graphs. Toggle is `arctic.security.kernel.initOnFree`.
- **Roblox is a Flatpak.** Sober is not in nixpkgs, and `vinegar` is the Roblox
  *Studio* wrapper, not this.
- **No Brave managed policies.** Brave Origin installs from inside Brave now.
  Managed policy silently overrides the in-browser UI and drifts from upstream.
