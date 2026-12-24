"""Where things live. Everything can be redirected with EMPYREAN_CONTROL_* for tests."""

import os
from pathlib import Path

HOME = Path.home()


def _env(name, default):
    return Path(os.environ.get("EMPYREAN_CONTROL_" + name) or default)


def data_dir():
    path = _env("DATA", HOME / ".local/share/empyrean-control")
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def runtime_dir():
    base = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    path = _env("RUNTIME", Path(base) / "empyrean-control")
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def socket_path():
    return runtime_dir() / "engine.sock"


def flake_dir():
    return _env("FLAKE", HOME / "nixos-config")


def host_name():
    return os.environ.get("EMPYREAN_CONTROL_HOST") or os.uname().nodename


def host_file():
    return flake_dir() / "hosts" / host_name() / "default.nix"


def helper():
    """The root helper. Baked in by the Nix package; absent when run from source."""
    return os.environ.get("EMPYREAN_CONTROL_HELPER", "")


def user_plugins():
    base = os.environ.get("XDG_CONFIG_HOME") or HOME / ".config"
    return _env("PLUGINS", Path(base) / "empyrean-control" / "plugins")
