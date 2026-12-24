import os
import tempfile

# Before any import of the app: never touch the real data, socket or config.
_box = tempfile.mkdtemp(prefix="empyrean-test-")
os.environ["EMPYREAN_CONTROL_DATA"] = _box + "/data"
os.environ["EMPYREAN_CONTROL_RUNTIME"] = _box + "/run"
os.environ["EMPYREAN_CONTROL_PLUGINS"] = _box + "/config/plugins"
os.environ["EMPYREAN_CONTROL_FLAKE"] = _box + "/flake"
os.environ["EMPYREAN_CONTROL_HOST"] = "testhost"
os.environ.pop("EMPYREAN_CONTROL_HELPER", None)
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
os.environ.setdefault("QT_QUICK_BACKEND", "software")
