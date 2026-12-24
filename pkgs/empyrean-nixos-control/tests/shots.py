"""Open every page against a running engine, off screen, and save pictures. Fails on any QML warning.

usage: shots.py OUTDIR [WIDTHxHEIGHT] [page ...]
"""

import os
import sys
import time
from pathlib import Path

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")

from PySide6.QtCore import QEventLoop, QTimer  # noqa: E402
from PySide6.QtGui import QIcon  # noqa: E402
from PySide6.QtQuickControls2 import QQuickStyle  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

from empyrean_control.ui.app import build  # noqa: E402


def spin(ms):
    loop = QEventLoop()
    QTimer.singleShot(ms, loop.quit)
    loop.exec()


out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
size = next((a for a in sys.argv[2:] if "x" in a and a[0].isdigit()), "1280x840")
only = [a for a in sys.argv[2:] if a != size]
app = QApplication(sys.argv[:1])
QIcon.setFallbackSearchPaths(["/run/current-system/sw/share/icons"])
QIcon.setThemeName(os.environ.get("SHOT_ICONS", "Papirus"))
QQuickStyle.setStyle("Basic")
window, engine, prefs, warnings = build(app)
width, height = map(int, size.split("x"))
window.setProperty("width", width)
window.setProperty("height", height)
window.show()
deadline = time.time() + 10
while not engine._connected and time.time() < deadline:
    spin(100)
if not engine._connected:
    raise SystemExit("no engine")
bad = 0
for page in [p["id"] for p in prefs._pages if not only or p["id"] in only]:
    before = len(warnings)
    window.setProperty("page", page)
    spin(2600 if page in ("home", "performance", "config", "storage") else 1100)
    window.grabWindow().save(str(out / f"{page}-{width}.png"))
    fresh = warnings[before:]
    bad += len(fresh)
    print(page, "ok" if not fresh else "WARNINGS")
    for line in dict.fromkeys(fresh):
        print("   ", line.replace(str(Path(__file__).parent.parent), "")[:260])
for line in dict.fromkeys(warnings[:0] if bad else warnings):
    print("startup:", line[:260])
sys.exit(1 if warnings else 0)
