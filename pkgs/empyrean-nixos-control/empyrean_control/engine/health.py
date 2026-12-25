"""Is everything all right? Each check returns one plain sentence and, if possible, a fix.

States: ok, note (worth knowing), warn (do something soon), bad (do something
now), unknown (could not be read; never dressed up as ok).
"""

import json
import re
import shutil
import time
from collections import Counter
from pathlib import Path

from .. import paths
from . import nixos
from .shell import run, text

ORDER = {"bad": 0, "warn": 1, "unknown": 2, "note": 3, "ok": 4}
GIB = 1024**3


def item(ident, area, title, state, detail, action=None, label=None, page=None):
    return {
        "id": ident,
        "area": area,
        "title": title,
        "state": state,
        "detail": detail,
        "action": action,
        "label": label,
        "page": page,
    }


def services():
    result = []
    for scope, flags, title in (("system", [], "System services"), ("user", ["--user"], "Your services")):
        out = text("systemctl", *flags, "list-units", "--state=failed", "--no-legend", "--plain", "--no-pager")
        if out is None:
            result.append(item(f"units-{scope}", "health", title, "unknown", "Could not ask systemd."))
            continue
        failed = [line.split()[0] for line in out.splitlines() if line.strip()]
        if failed:
            result.append(
                item(f"units-{scope}", "health", title, "bad", "Failed: " + ", ".join(failed), page="health")
            )
        else:
            result.append(item(f"units-{scope}", "health", title, "ok", "None have failed."))
    return result


def disk_space():
    usage = shutil.disk_usage("/")
    free = usage.free / usage.total
    state = "bad" if free < 0.05 else "warn" if free < 0.12 else "ok"
    return item(
        "disk-space",
        "storage",
        "Disk space",
        state,
        f"{usage.free / GIB:.0f} GiB free of {usage.total / GIB:.0f} GiB.",
        page="storage",
    )


def disk_errors(root=Path("/sys/fs/btrfs")):
    files = list(root.glob("*/devinfo/*/error_stats"))
    if not files:
        return item("disk-errors", "storage", "Disk errors", "unknown", "No btrfs counters found.")
    total = sum(int(n) for f in files for n in re.findall(r"_errs (\d+)", f.read_text()))
    if total:
        return item(
            "disk-errors",
            "storage",
            "Disk errors",
            "bad",
            f"btrfs has counted {total} errors. Back up now, then run a scrub.",
            page="storage",
        )
    return item("disk-errors", "storage", "Disk errors", "ok", "btrfs has counted no read, write or checksum errors.")


def _last_run(unit):
    out = text("systemctl", "show", unit, "-p", "LastTriggerUSec", "--timestamp=unix") or ""
    match = re.search(r"@(\d+)", out)
    return int(match[1]) if match else None


def scrub():
    last = _last_run("btrfs-scrub@-.timer")
    if not last:
        return item("scrub", "storage", "Disk scrub", "note", "No scrub has run from the timer yet.", "scrub", "Scrub now")
    days = (time.time() - last) / 86400
    state = "warn" if days > 45 else "ok"
    return item("scrub", "storage", "Disk scrub", state, f"Last full check of every block: {nixos.age(last)}.")


def updates():
    lock = {row["name"]: row for row in nixos.lock_info()}
    pkgs = lock.get("nixpkgs")
    if not pkgs:
        return item("updates", "system", "Package updates", "unknown", "flake.lock could not be read.")
    days = (time.time() - pkgs["date"]) / 86400
    state = "warn" if days > 45 else "note" if days > 21 else "ok"
    return item(
        "updates", "system", "Package updates", state, f"Your packages are from {nixos.age(pkgs['date'])}.", page="system"
    )


def restart():
    reason = nixos.reboot_reason()
    if reason:
        return item("restart", "system", "Restart", "note", f"A new {reason} is installed and starts at the next boot.")
    return item("restart", "system", "Restart", "ok", "Not needed. You are running the newest installed kernel.")


def config():
    repo = nixos.repo()
    if repo is None:
        return item("config", "system", "Your config", "unknown", f"{paths.flake_dir()} is not a git repository.")
    parts = []
    if repo["changes"]:
        count = len(repo["changes"])
        parts.append(f"{count} file{'s' * (count != 1)} not committed")
    if repo["ahead"]:
        parts.append(f"{repo['ahead']} commit{'s' * (repo['ahead'] != 1)} not on GitHub")
    if repo["behind"]:
        parts.append(f"{repo['behind']} behind GitHub")
    if parts:
        return item("config", "system", "Your config", "note", ", ".join(parts).capitalize() + ".", page="system")
    return item("config", "system", "Your config", "ok", "Committed, and level with the last known state of GitHub.")


def backup_status():
    folder = Path.home() / ".local/share/empyrean-backup"
    try:
        status = json.loads((folder / "status.json").read_text())
    except (OSError, ValueError):
        status = {}
    status["installed"] = shutil.which("empyrean-backup") is not None
    status["ready"] = (folder / "repo/config").exists()
    return status


def _when(value):
    from datetime import datetime

    try:
        return datetime.fromisoformat(value).timestamp()
    except (TypeError, ValueError):
        return None


def backups():
    status = backup_status()
    if not status["ready"]:
        if not status["installed"]:
            detail = "Your files exist only on this SSD. The backup tool comes with your next build."
            return item("backup", "backups", "Backups", "bad", detail, page="backups")
        detail = "Your files exist only on this SSD. Setup takes a few minutes in a terminal."
        return item("backup", "backups", "Backups", "bad", detail, "backup-setup", "Set up", "backups")
    snapshot, upload = _when(status.get("last_snapshot")), _when(status.get("last_upload"))
    if status.get("upload") == "signed-out":
        return item(
            "backup", "backups", "Backups", "warn", "Saved here, but Proton Drive is signed out.", "backup-login", "Sign in"
        )
    if not upload:
        return item("backup", "backups", "Backups", "warn", "Nothing has reached Proton Drive yet.", "backup-run", "Back up now")
    days = (time.time() - upload) / 86400
    if days > 3 or status.get("error"):
        detail = status.get("error") or f"The last copy reached Proton Drive {nixos.age(upload)}."
        return item("backup", "backups", "Backups", "bad" if days > 14 else "warn", detail, "backup-run", "Back up now")
    if not status.get("last_test"):
        return item(
            "backup",
            "backups",
            "Backups",
            "note",
            "Up to date, but a restore has never been tested.",
            "backup-test",
            "Test a restore",
        )
    return item("backup", "backups", "Backups", "ok", f"Copied to Proton Drive {nixos.age(max(upload, snapshot or 0))}.")


def secure_boot():
    for file in Path("/sys/firmware/efi/efivars").glob("SecureBoot-*"):
        try:
            on = file.read_bytes()[-1] == 1
        except (OSError, IndexError):
            break
        detail = "On. Only boot files signed with your keys can start." if on else "Off. Any boot file can start."
        return item("secure-boot", "security", "Secure Boot", "ok" if on else "warn", detail)
    return item("secure-boot", "security", "Secure Boot", "unknown", "The firmware setting could not be read.")


def active(ident, title, unit, good, bad, state="warn"):
    up = run("systemctl", "is-active", "--quiet", unit)[0] == 0
    return item(ident, "security", title, "ok" if up else state, good if up else bad)


def encryption():
    out = text("lsblk", "-J", "-o", "TYPE,MOUNTPOINTS")
    if out is None:
        return item("encryption", "security", "Disk encryption", "unknown", "The disk layout could not be read.")
    if '"crypt"' in out:
        return item("encryption", "security", "Disk encryption", "ok", "On. Files are unreadable without your passphrase.")
    return item("encryption", "security", "Disk encryption", "warn", "No encrypted volume is in use.")


def antivirus(folder=Path("/var/lib/clamav")):
    try:
        newest = max(f.stat().st_mtime for f in folder.iterdir() if f.suffix in (".cvd", ".cld"))
    except (OSError, ValueError):
        return item("clamav", "security", "Virus signatures", "unknown", "The signature folder could not be read.")
    days = (time.time() - newest) / 86400
    return item(
        "clamav", "security", "Virus signatures", "warn" if days > 10 else "ok", f"Last updated {nixos.age(newest)}."
    )


# Programs of other users have no readable name, so the well-known ones are named by port.
SERVICE_PORTS = {"53": "Name lookup (DNS)", "9050": "Tor", "631": "Printing", "22": "SSH", "32400": "Plex"}


def listening():
    """Programs reachable from other machines, before the firewall has its say."""
    out = text("ss", "-H", "-tlnp") or ""
    rows = []
    for line in out.splitlines():
        fields = line.split()
        if len(fields) < 4:
            continue
        address, _, port = fields[3].rpartition(":")
        address = address.strip("[]").split("%")[0]
        name = re.search(r'\(\("([^"]+)"', line)
        rows.append(
            {
                "port": int(port) if port.isdigit() else 0,
                "local": address.startswith("127.") or address == "::1",
                "address": address,
                "name": name[1] if name else SERVICE_PORTS.get(port, "A system service"),
            }
        )
    unique = {(r["port"], r["local"], r["name"]): r for r in rows}
    return sorted(unique.values(), key=lambda r: (r["local"], r["port"]))


def crashes(hours=24):
    out = text("journalctl", "--since", f"-{hours}h", "-t", "systemd-coredump", "-o", "json", "--no-pager", timeout=30)
    names = Counter()
    for line in (out or "").splitlines():
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        name = entry.get("COREDUMP_COMM") or entry.get("COREDUMP_EXE")
        if isinstance(name, str):
            names[name.rsplit("/", 1)[-1]] += 1
    return [{"name": n, "count": c} for n, c in names.most_common(12)]


def crash_check():
    rows = crashes()
    if rows:
        total = sum(r["count"] for r in rows)
        listing = ", ".join(f"{r['name']} ({r['count']})" if r["count"] > 1 else r["name"] for r in rows[:4])
        return item("crashes", "health", "Crashes today", "note", f"{total} in 24 hours: {listing}.", page="health")
    return item("crashes", "health", "Crashes today", "ok", "No program has crashed in the last 24 hours.")


def errors(hours=24, limit=40):
    """Journal errors, grouped, so one noisy service is one row."""
    out = text(
        "journalctl", "--since", f"-{hours}h", "-p", "err", "-o", "json", "--no-pager", "-n", "3000", timeout=30
    )
    groups = {}
    for line in (out or "").splitlines():
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        message = entry.get("MESSAGE")
        if not isinstance(message, str):
            continue
        source = entry.get("SYSLOG_IDENTIFIER") or entry.get("_COMM") or "kernel"
        first = message.strip().splitlines()[0][:300] if message.strip() else ""
        key = (source, re.sub(r"[0-9a-f]{6,}|\d+", "#", first))
        row = groups.setdefault(key, {"source": source, "message": first, "count": 0, "last": 0})
        row["count"] += 1
        row["last"] = max(row["last"], int(entry.get("__REALTIME_TIMESTAMP", 0)) / 1e6)
    return sorted(groups.values(), key=lambda r: -r["count"])[:limit]


def timers():
    out = text("systemctl", "list-timers", "--all", "--output=json", "--no-pager")
    rows = []
    for row in json.loads(out) if out else []:
        rows.append(
            {
                "unit": re.sub(r"\.timer$", "", row.get("unit") or ""),
                "next": (row.get("next") or 0) / 1e6,
                "last": (row.get("last") or 0) / 1e6,
            }
        )
    return sorted(rows, key=lambda r: r["next"] or 1e12)


def live(sample):
    """Checks on the reading of the moment, cheap enough for every sample."""
    rows = []
    memory = sample["mem"]
    if memory["total"] and memory["available"] < 0.06 * memory["total"]:
        rows.append(
            item("memory", "health", "Memory", "warn", "Less than 6% is free. Close something big.", page="performance")
        )
    if (sample["cpu"]["temp"] or 0) >= 95:
        rows.append(item("cpu-hot", "health", "CPU heat", "warn", f"{sample['cpu']['temp']:.0f} °C.", page="performance"))
    gpu = sample.get("gpu")
    if gpu and (gpu["temp"] or 0) >= 88:
        rows.append(item("gpu-hot", "health", "GPU heat", "warn", f"{gpu['temp']} °C.", page="performance"))
    return rows


def _guard(check):
    try:
        found = check()
        return found if isinstance(found, list) else [found]
    except Exception as error:  # one broken check must not hide the others
        name = getattr(check, "__name__", "check")
        return [item(name, "health", name.replace("_", " ").capitalize(), "unknown", f"This check failed: {error}")]


def firewall():
    return active(
        "firewall", "Firewall", "nftables.service", "On. Other machines reach only the ports you opened.", "Off.", "bad"
    )


def dns():
    return active(
        "dns", "Private DNS", "systemd-resolved.service", "The resolver is running.", "The resolver is not running."
    )


def audit():
    return active("audit", "Audit log", "auditd.service", "Recording security events.", "Not running.")


CHECKS = (
    services,
    backups,
    disk_space,
    disk_errors,
    scrub,
    updates,
    config,
    restart,
    crash_check,
    secure_boot,
    encryption,
    firewall,
    antivirus,
    audit,
    dns,
)


def everything():
    rows = [row for check in CHECKS for row in _guard(check)]
    return sorted(rows, key=lambda r: ORDER[r["state"]])


# ── starting up ──────────────────────────────────────────────────────────────
STAGES = (
    ("firmware", "Motherboard"), ("loader", "Boot menu"), ("kernel", "Kernel"),
    ("initrd", "Unlocking the disk"), ("userspace", "Services"),
)  # fmt: skip


def seconds(words):
    """systemd writes `1min 21.378s` and `717ms`."""
    units = {"h": 3600, "min": 60, "s": 1, "ms": 0.001, "us": 0.000001}
    return sum(float(n) * units[u] for n, u in re.findall(r"([\d.]+)(min|ms|us|h|s)\b", words))


def startup():
    """How long the last start took, stage by stage, and the slowest services."""
    said = text("systemd-analyze", "time") or ""
    first = said.splitlines()[0] if said else ""
    stages = []
    for name, title in STAGES:
        found = re.search(rf"((?:[\d.]+\w+ ?)+) \({name}\)", first)
        if found:
            stages.append({"id": name, "title": title, "seconds": seconds(found[1])})
    slow = []
    for line in (text("systemd-analyze", "blame", "--no-pager") or "").splitlines():
        took, _, unit = line.strip().rpartition(" ")
        if unit.endswith(".service") and len(slow) < 8:
            slow.append({"name": unit.removesuffix(".service"), "seconds": seconds(took)})
    return {"stages": stages, "slow": slow}
