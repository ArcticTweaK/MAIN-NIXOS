"""Live hardware and per-app readings.

Per-app numbers come from cgroups: Plasma starts every app in its own systemd
unit, so one folder per app already has exact CPU and memory totals, child
processes included. That is both cheaper and more truthful than adding up /proc.
"""

import ctypes
import os
import re
import time
from pathlib import Path

SYS = Path("/sys")
PROC = Path("/proc")
CGROUP = Path("/sys/fs/cgroup")


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()
    except OSError:
        return ""


def read_int(path, default=None):
    try:
        return int(read(path).strip())
    except ValueError:
        return default


# ── GPU ──────────────────────────────────────────────────────────────────────
class _Util(ctypes.Structure):
    _fields_ = [("gpu", ctypes.c_uint), ("memory", ctypes.c_uint)]


class _Memory(ctypes.Structure):
    _fields_ = [("total", ctypes.c_ulonglong), ("free", ctypes.c_ulonglong), ("used", ctypes.c_ulonglong)]


class _Process(ctypes.Structure):
    _fields_ = [
        ("pid", ctypes.c_uint),
        ("memory", ctypes.c_ulonglong),
        ("gpu_instance", ctypes.c_uint),
        ("compute_instance", ctypes.c_uint),
    ]


class Gpu:
    """NVIDIA readings through the driver's own library (what nvidia-smi uses).

    Calling the library costs microseconds; starting nvidia-smi every few
    seconds, all day, would not.
    """

    LIBRARIES = ("/run/opengl-driver/lib/libnvidia-ml.so.1", "libnvidia-ml.so.1")

    def __init__(self):
        self.lib = self.device = None
        self.name = self.driver = ""
        for candidate in self.LIBRARIES:
            try:
                lib = ctypes.CDLL(candidate)
            except OSError:
                continue
            device = ctypes.c_void_p()
            if lib.nvmlInit_v2() == 0 and lib.nvmlDeviceGetHandleByIndex_v2(0, ctypes.byref(device)) == 0:
                self.lib, self.device = lib, device
                self.name = self._text("nvmlDeviceGetName", device)
                buffer = ctypes.create_string_buffer(96)
                if lib.nvmlSystemGetDriverVersion(buffer, 96) == 0:
                    self.driver = buffer.value.decode(errors="replace")
                break

    def _text(self, function, device):
        buffer = ctypes.create_string_buffer(96)
        return buffer.value.decode(errors="replace") if getattr(self.lib, function)(device, buffer, 96) == 0 else ""

    def _uint(self, function, *before):
        value = ctypes.c_uint()
        return value.value if getattr(self.lib, function)(self.device, *before, ctypes.byref(value)) == 0 else None

    def sample(self):
        if not self.lib:
            return None
        util, memory = _Util(), _Memory()
        if self.lib.nvmlDeviceGetUtilizationRates(self.device, ctypes.byref(util)) != 0:
            return None
        if self.lib.nvmlDeviceGetMemoryInfo(self.device, ctypes.byref(memory)) != 0:
            return None
        power = self._uint("nvmlDeviceGetPowerUsage")
        return {
            "name": self.name.replace("NVIDIA GeForce ", ""),
            "driver": self.driver,
            "pct": util.gpu,
            "temp": self._uint("nvmlDeviceGetTemperature", 0),
            "power": None if power is None else power / 1000,
            "fan": self._uint("nvmlDeviceGetFanSpeed"),
            "vram_used": memory.used,
            "vram_total": memory.total,
        }

    def processes(self):
        """{pid: bytes of video memory}"""
        found = {}
        if not self.lib:
            return found
        for name in ("nvmlDeviceGetGraphicsRunningProcesses_v3", "nvmlDeviceGetComputeRunningProcesses_v3"):
            function = getattr(self.lib, name, None)
            if function is None:
                continue
            count = ctypes.c_uint(256)
            rows = (_Process * 256)()
            if function(self.device, ctypes.byref(count), rows) != 0:
                continue
            for row in rows[: count.value]:
                if row.memory < 1 << 60:  # "not available" is all bits set
                    found[row.pid] = max(found.get(row.pid, 0), row.memory)
        return found


# ── Whole machine ────────────────────────────────────────────────────────────
def parse_cpu(text):
    """[(total, busy)] for the machine, then for each core."""
    rows = []
    for line in text.splitlines():
        if not line.startswith("cpu"):
            break
        ticks = [int(x) for x in line.split()[1:9]]
        total = sum(ticks)
        rows.append((total, total - ticks[3] - ticks[4]))
    return rows


def percentages(before, after):
    result = []
    for (t0, b0), (t1, b1) in zip(before, after, strict=False):
        result.append(max(0.0, min(100.0, 100 * (b1 - b0) / (t1 - t0))) if t1 > t0 else 0.0)
    return result


def parse_memory(text):
    kb = {k: int(v) * 1024 for k, v in re.findall(r"^(\w+):\s+(\d+) kB", text, re.M)}
    total, available = kb.get("MemTotal", 0), kb.get("MemAvailable", 0)
    return {
        "total": total,
        "available": available,
        "used": total - available,
        "swap_used": kb.get("SwapTotal", 0) - kb.get("SwapFree", 0),
        "swap_total": kb.get("SwapTotal", 0),
    }


def find_sensors():
    """Resolve sensor files once: hwmon numbering is stable until the next boot."""
    sensors = {"cpu": [], "nvme": []}
    for item in sorted((SYS / "class/hwmon").glob("hwmon*")):
        name = read(item / "name").strip()
        if name in ("coretemp", "k10temp"):
            sensors["cpu"] = sorted(item.glob("temp*_input"))
        elif name == "nvme" and (item / "temp1_input").exists():
            sensors["nvme"].append(item / "temp1_input")
    return sensors


def hottest(files):
    values = [v / 1000 for v in (read_int(f) for f in files) if v and 0 < v < 150000]
    return max(values, default=None)


def parse_net(text):
    """(received, sent) bytes over real interfaces. Tunnels and bridges would count traffic twice."""
    down = up = 0
    for line in text.splitlines()[2:]:
        name, _, rest = line.partition(":")
        name = name.strip()
        if re.match(r"(lo|virbr|veth|podman|br-|docker|tun|tap|wg|proton|pvpn|ipv6leak)", name):
            continue
        fields = rest.split()
        if len(fields) >= 9:
            down += int(fields[0])
            up += int(fields[8])
    return down, up


def parse_disk(text):
    """(read, written) bytes over whole physical disks."""
    got = put = 0
    for line in text.splitlines():
        fields = line.split()
        if len(fields) > 9 and re.fullmatch(r"nvme\d+n\d+|sd[a-z]+|vd[a-z]+", fields[2]):
            got += int(fields[5]) * 512
            put += int(fields[9]) * 512
    return got, put


# ── Per app ──────────────────────────────────────────────────────────────────
def unescape(name):
    return re.sub(r"\\x([0-9a-f]{2})", lambda m: chr(int(m[1], 16)), name)


def app_id(unit):
    """'app-brave\\x2dbrowser@c802.service' -> 'brave-browser'"""
    name = re.sub(r"\.(service|scope|slice)$", "", unit)
    if not name.startswith("app-"):
        return None
    name = re.sub(r"^app-(flatpak-|launcher-|gnome-)?", "", name)
    name = unescape(re.sub(r"(@[^@]*|-\d+)$", "", name))
    return re.sub(r"^dbus-:[\d.]+-", "", name) or None


class Desktop:
    """Friendly names and icons from .desktop files."""

    def __init__(self):
        self.entries = {}
        home = Path.home()
        for folder in (
            Path("/run/current-system/sw/share/applications"),
            Path(f"/etc/profiles/per-user/{os.environ.get('USER', '')}/share/applications"),
            Path("/var/lib/flatpak/exports/share/applications"),
            home / ".local/share/flatpak/exports/share/applications",
            home / ".local/share/applications",
        ):
            try:
                files = list(folder.glob("*.desktop"))
            except OSError:
                continue
            for file in files:
                head = read(file).split("\n[Desktop Action", 1)[0]
                name = re.search(r"^Name=(.+)$", head, re.M)
                icon = re.search(r"^Icon=(.+)$", head, re.M)
                wm = re.search(r"^StartupWMClass=(.+)$", head, re.M)
                if name:
                    entry = (name[1].strip(), icon[1].strip() if icon else "")
                    self.entries[file.stem.lower()] = entry
                    if wm:
                        self.entries.setdefault(wm[1].strip().lower(), entry)

    def lookup(self, ident):
        entry = self.entries.get(ident.lower())
        if entry:
            return entry
        tail = ident.rsplit(".", 1)[-1]
        return self.entries.get(tail.lower()) or (tail[:1].upper() + tail[1:], ident)


GROUPS = {
    "desktop": ("Plasma desktop", "plasma"),
    "system": ("System services", "preferences-system"),
    "nix": ("Nix builds", "nix-snowflake"),
    "self": ("Empyrean Control Center", "empyrean-nixos-control"),
}


class Apps:
    def __init__(self, uid=None, root=CGROUP):
        self.uid = os.getuid() if uid is None else uid
        self.root = root
        self.desktop = None
        self.real = {}
        self.last = {}
        self.last_time = None

    def units(self):
        """Yield (group id, folder) for everything worth naming."""
        manager = self.root / f"user.slice/user-{self.uid}.slice/user@{self.uid}.service"
        for area in ("app.slice", "session.slice", "background.slice"):
            for unit in self._children(manager / area):
                ident = app_id(unit.name)
                if unit.name.startswith("empyrean-control"):
                    ident = "self"
                elif ident == "org.chromium.Chromium":
                    ident = self._real_app(unit)
                yield ident or "desktop", unit
        for unit in self._children(self.root / "system.slice"):
            yield ("nix" if unit.name.startswith("nix-") else "system"), unit
        for unit in self._children(self.root / "user.slice"):
            match = re.fullmatch(r"user-(\d+)\.slice", unit.name)
            if match and int(match[1]) not in (self.uid, 0) and int(match[1]) >= 1000:
                yield "user:" + match[1], unit

    @staticmethod
    def _children(folder):
        try:
            with os.scandir(folder) as entries:
                return [Path(e.path) for e in entries if e.is_dir(follow_symlinks=False)]
        except OSError:
            return []

    def _real_app(self, folder):
        """Every Electron and Chromium program calls its scope "Chromium". Ask the process instead."""
        key = str(folder)
        if key not in self.real:
            pid = read(folder / "cgroup.procs").split("\n", 1)[0]
            comm = read(PROC / pid / "comm").strip().lower() if pid else ""
            if self.desktop is None:
                self.desktop = Desktop()
            known = [c for c in (comm, comm + "-browser") if c in self.desktop.entries]
            self.real[key] = known[0] if known else comm or "org.chromium.Chromium"
        return self.real[key]

    def names(self, ident):
        if ident in GROUPS:
            return GROUPS[ident]
        if ident.startswith("user:"):
            import pwd

            try:
                return "User: " + pwd.getpwuid(int(ident[5:])).pw_name, "user-identity"
            except KeyError:
                return "User " + ident[5:], "user-identity"
        if self.desktop is None:
            self.desktop = Desktop()
        return self.desktop.lookup(ident)

    def sample(self, now=None, vram=None):
        now = time.monotonic() if now is None else now
        groups, usage = {}, {}
        for ident, folder in self.units():
            used = re.search(r"^usage_usec (\d+)", read(folder / "cpu.stat"), re.M)
            stat = read(folder / "memory.stat")
            anon = re.search(r"^anon (\d+)", stat, re.M)
            shmem = re.search(r"^shmem (\d+)", stat, re.M)
            row = groups.setdefault(ident, {"id": ident, "cpu": 0.0, "mem": 0, "vram": 0, "units": 0})
            row["units"] += 1
            row["mem"] += (int(anon[1]) if anon else 0) + (int(shmem[1]) if shmem else 0)
            if used:
                key = str(folder)
                usage[key] = int(used[1])
                if key in self.last and self.last_time is not None and now > self.last_time:
                    delta = max(0, usage[key] - self.last[key]) / 1e6
                    row["cpu"] += 100 * delta / (now - self.last_time) / (os.cpu_count() or 1)
        self.last, self.last_time = usage, now
        for pid, amount in (vram or {}).items():
            ident = self._owner(pid)
            if ident in groups:
                groups[ident]["vram"] += amount
        result = []
        # Two ids can be one app (a launcher scope and its service): merge on the visible name.
        merged = {}
        for ident, row in groups.items():
            name, icon = self.names(ident)
            row.update(name=name, icon=icon)
            if name in merged:
                for field in ("cpu", "mem", "vram", "units"):
                    merged[name][field] += row[field]
            else:
                merged[name] = row
                result.append(row)
        return sorted((r for r in result if r["mem"] or r["cpu"]), key=lambda r: -r["mem"])

    def _owner(self, pid):
        path = read(PROC / str(pid) / "cgroup").strip().rpartition("::")[2]
        parts = path.split("/")
        for part in parts:
            ident = app_id(part)
            if ident and part != "app.slice":
                return ident
        return "desktop" if "session.slice" in parts else "system" if "system.slice" in parts else None


class Sampler:
    """Holds the previous counters, so each call reports what happened since the last one."""

    def __init__(self):
        self.gpu = Gpu()
        self.sensors = find_sensors()
        self.apps = Apps()
        self.cpu = parse_cpu(read(PROC / "stat"))
        self.net = parse_net(read(PROC / "net/dev"))
        self.disk = parse_disk(read(PROC / "diskstats"))
        self.time = time.monotonic()

    def sample(self):
        now = time.monotonic()
        elapsed = max(0.001, now - self.time)
        cpu = parse_cpu(read(PROC / "stat"))
        net = parse_net(read(PROC / "net/dev"))
        disk = parse_disk(read(PROC / "diskstats"))
        load = percentages(self.cpu, cpu)
        space = os.statvfs("/")
        result = {
            "t": time.time(),
            "cpu": {
                "pct": load[0] if load else 0.0,
                "cores": [round(x, 1) for x in load[1:]],
                "temp": hottest(self.sensors["cpu"]),
            },
            "mem": parse_memory(read(PROC / "meminfo")),
            "gpu": self.gpu.sample(),
            "disk": {
                "total": space.f_blocks * space.f_frsize,
                "free": space.f_bavail * space.f_frsize,
                "read": max(0, disk[0] - self.disk[0]) / elapsed,
                "write": max(0, disk[1] - self.disk[1]) / elapsed,
                "temp": hottest(self.sensors["nvme"]),
            },
            "net": {
                "down": max(0, net[0] - self.net[0]) / elapsed,
                "up": max(0, net[1] - self.net[1]) / elapsed,
            },
            "uptime": float((read(PROC / "uptime") or "0").split()[0]),
        }
        self.cpu, self.net, self.disk, self.time = cpu, net, disk, now
        return result

    def sample_apps(self):
        return self.apps.sample(vram=self.gpu.processes())
