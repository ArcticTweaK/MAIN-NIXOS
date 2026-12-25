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


def project_dir():
    """The EMPYREAN folder: the study pages."""
    return _env("PROJECT", HOME / "EMPYREAN")


def project_port():
    """Five Server's port. The pages keep your marks in the browser per address, so it must stay the same."""
    return int(os.environ.get("EMPYREAN_CONTROL_PORT") or 5500)


def host_name():
    return os.environ.get("EMPYREAN_CONTROL_HOST") or os.uname().nodename


def host_file():
    return flake_dir() / "hosts" / host_name() / "default.nix"


def build():
    """The store path this code runs from; empty when run from source."""
    root = next((p for p in Path(__file__).resolve().parents if p.parent == Path("/nix/store")), None)
    return str(root or "")


def installed_build():
    """The store path of the app the system has now. Differs from build() after an update."""
    program = Path("/etc/profiles/per-user") / HOME.name / "bin/empyrean-control"
    return str(program.resolve().parents[1]) if program.exists() else ""


def helper():
    """The root helper. Baked in by the Nix package; absent when run from source."""
    return os.environ.get("EMPYREAN_CONTROL_HELPER", "")


def grammar():
    """The compiled Nix grammar. Baked in by the Nix package; set it yourself when running from source."""
    return os.environ["EMPYREAN_CONTROL_GRAMMAR"]


def user_plugins():
    base = os.environ.get("XDG_CONFIG_HOME") or HOME / ".config"
    return _env("PLUGINS", Path(base) / "empyrean-control" / "plugins")
