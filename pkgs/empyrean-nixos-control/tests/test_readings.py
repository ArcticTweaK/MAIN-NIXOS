import pytest

from empyrean_control.engine import readings
from empyrean_control.engine.history import History, flatten


@pytest.mark.parametrize(
    "unit, expected",
    [
        (r"app-brave\x2dbrowser@c802a3e0.service", "brave-browser"),
        ("app-flatpak-org.vinegarhq.Sober-123.scope", "org.vinegarhq.Sober"),
        ("app-code-21788.scope", "code"),
        (r"app-dbus\x2d:1.2\x2dorg.kde.kmtpd5@0.service", "org.kde.kmtpd5"),
        ("plasma-kwin_wayland.service", None),
        ("pipewire.service", None),
    ],
)
def test_app_id(unit, expected):
    assert readings.app_id(unit) == expected


def test_cpu_percentages():
    a = readings.parse_cpu("cpu  100 0 100 800 0 0 0 0 0 0\ncpu0 100 0 100 800 0 0 0 0 0 0\nintr 5\n")
    b = readings.parse_cpu("cpu  150 0 150 900 0 0 0 0 0 0\ncpu0 200 0 100 900 0 0 0 0 0 0\nintr 6\n")
    assert readings.percentages(a, b) == [50.0, 50.0]
    assert readings.percentages(a, a) == [0.0, 0.0]  # no time passed is not a crash


def test_memory():
    text = "MemTotal: 1000 kB\nMemAvailable: 400 kB\nSwapTotal: 100 kB\nSwapFree: 25 kB\n"
    result = readings.parse_memory(text)
    assert result["used"] == 600 * 1024 and result["swap_used"] == 75 * 1024


def test_network_skips_virtual_interfaces():
    head = "Inter-|\n face |\n"
    row = "{}: 100 0 0 0 0 0 0 0 7 0 0 0 0 0 0 0\n"
    names = ("lo", "enp4s0", "virbr0", "proton0", "wlan0")
    assert readings.parse_net(head + "".join(row.format(n) for n in names)) == (200, 14)


def test_disk_counts_whole_disks_once():
    text = (
        "259 0 nvme0n1 1 0 10 0 1 0 20 0 0 0 0\n259 1 nvme0n1p1 1 0 10 0 1 0 20 0 0 0 0\n254 0 dm-0 1 0 10 0 1 0 20 0 0 0 0\n"
    )
    assert readings.parse_disk(text) == (5120, 10240)


def cgroup(root, path, usec, anon):
    folder = root / path
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "cpu.stat").write_text(f"usage_usec {usec}\n")
    (folder / "memory.stat").write_text(f"anon {anon}\nshmem 0\nfile 999999\n")


def test_apps_merge_and_measure(tmp_path, monkeypatch):
    monkeypatch.setattr(readings.os, "cpu_count", lambda: 4)
    base = "user.slice/user-1000.slice/user@1000.service/app.slice/"
    apps = readings.Apps(uid=1000, root=tmp_path)
    cgroup(tmp_path, base + "app-code-1.scope", 0, 100)
    cgroup(tmp_path, base + "app-code@ab.service", 0, 50)
    cgroup(tmp_path, "system.slice/nix-daemon.service", 0, 10)
    apps.sample(now=10)
    cgroup(tmp_path, base + "app-code-1.scope", 2_000_000, 100)
    rows = {r["id"]: r for r in apps.sample(now=12)}
    assert rows["code"]["mem"] == 150 and rows["code"]["units"] == 2
    assert rows["code"]["cpu"] == pytest.approx(25)  # one of four cores, fully busy
    assert rows["nix"]["name"] == "Nix builds"


def sample(t, cpu=10.0, gpu=True):
    return {
        "t": t,
        "cpu": {"pct": cpu, "cores": [], "temp": 40},
        "mem": {"used": 5, "total": 10, "available": 5},
        "gpu": {"pct": 3, "temp": 30, "vram_used": 1, "vram_total": 2} if gpu else None,
        "net": {"down": 1, "up": 2},
    }


def test_history_averages_by_minute(tmp_path):
    history = History(tmp_path / "h.sqlite3")
    start = 1_800_000_000 // 60 * 60
    for t, cpu in ((0, 10), (10, 20), (60, 90), (120, 1)):
        history.add(sample(start + t, cpu))
    series = history.series(3600, now=start + 130)
    assert series["cpu"][:2] == [15, 90]
    assert history.series(3600, now=start + 10**7)["t"] == []


def test_history_without_a_gpu(tmp_path):
    assert flatten(sample(1, gpu=False))["gpu"] is None
    history = History(tmp_path / "h.sqlite3")
    history.add(sample(60, gpu=False))
    history.flush_minute()
    assert history.series(600, now=100)["gpu"] == [None]


def test_history_apps_and_tidy(tmp_path):
    history = History(tmp_path / "h.sqlite3")
    app = {"name": "Code", "icon": "code", "cpu": 4.0, "mem": 100, "vram": 0}
    history.add_apps([app], 150, now=300)
    history.add_apps([{**app, "mem": 300}], 150, now=450)
    history.flush_apps()
    row = history.top_apps(600, now=700)[0]
    assert row["mem"] == 200 and row["seconds"] == 300
    history.tidy(now=300 + 31 * 86400)
    assert history.top_apps(10**9, now=10**9) == []
