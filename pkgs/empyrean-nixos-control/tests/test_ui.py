"""Every page must load without a single QML warning, with no engine at all."""

import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).parent.parent

SCRIPT = """
import sys
from PySide6.QtCore import QEventLoop, QTimer
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtWidgets import QApplication
from empyrean_control.ui.app import build
app = QApplication(sys.argv[:1]); QQuickStyle.setStyle("Basic")
window, engine, prefs, warnings = build(app)
window.show()
def spin(ms):
    loop = QEventLoop(); QTimer.singleShot(ms, loop.quit); loop.exec()
pages = [p["id"] for p in prefs._pages]
for width in (1280, 780):
    window.setProperty("width", width)
    for page in pages:
        window.setProperty("page", page); spin(60)
print(len(pages)); print("\\n".join(dict.fromkeys(warnings)))
sys.exit(1 if warnings else 0)
"""


def test_pages_load_clean():
    done = subprocess.run([sys.executable, "-c", SCRIPT], cwd=ROOT, capture_output=True, text=True, timeout=90)
    assert done.returncode == 0, done.stdout + done.stderr[-2000:]
    assert done.stdout.split()[0] == "13"


def test_plugins_are_off_until_enabled(tmp_path, monkeypatch):
    from empyrean_control.ui import pages

    monkeypatch.setenv("EMPYREAN_CONTROL_PLUGINS", str(tmp_path))
    good = tmp_path / "Notes!"
    good.mkdir()
    (good / "page.json").write_text(json.dumps({"title": "Notes", "group": "now"}))
    (good / "Page.qml").write_text("import QtQuick\nItem {}")
    for name, text in (("broken", "{"), ("untitled", "{}"), ("list", "[]")):
        (tmp_path / name).mkdir()
        (tmp_path / name / "page.json").write_text(text)
        (tmp_path / name / "Page.qml").write_text("")
    shown, plugins = pages.all_pages([])
    assert [p["id"] for p in plugins] == ["my-notes-"] and not any(p["id"].startswith("my-") for p in shown)
    assert pages.all_pages(["my-notes-"])[0][-1]["group"] == "Your pages"


def test_no_label_shadows_its_own_text():
    """`required property string text` on a Label hides the real property, and the row draws blank."""
    import re

    for file in (ROOT / "empyrean_control").rglob("*.qml"):
        for block in re.findall(r"Label \{[^{}]*", file.read_text()):
            assert not re.search(r"property \w+ text\b", block), file


def test_no_stray_files():
    assert not [p for p in (ROOT / "empyrean_control").rglob("*.orig")]
    assert os.path.exists(ROOT / "empyrean_control/data/empyrean-nixos-control.svg")


def test_an_old_engine_is_restarted_once_and_an_old_window_says_so(monkeypatch):
    from empyrean_control import paths
    from empyrean_control.ui import client

    calls = []
    monkeypatch.setattr(client.QProcess, "startDetached", lambda *a: calls.append(a))
    monkeypatch.setattr(paths, "build", lambda: "/nix/store/old")
    monkeypatch.setattr(paths, "installed_build", lambda: "/nix/store/new")
    link = client.Engine()
    link._connected, link._build = True, "/nix/store/old"
    link._jobs = {1: {"id": 1, "state": "running"}}
    link._check_builds()
    assert link._outdated and not calls  # never in the middle of a job
    link._jobs = {}
    link._check_builds()
    link._check_builds()
    assert calls == [("systemctl", ["--user", "restart", "empyrean-control-engine.service"])]
    link._build = "/nix/store/new"
    monkeypatch.setattr(paths, "build", lambda: "/nix/store/new")
    link._check_builds()
    assert not link._outdated and len(calls) == 1
