"""What is using the disk, and safe ways to get space back."""

import json
import os
import shutil
import time
from pathlib import Path

from .. import paths
from .shell import run, text

HOME = Path.home()

# Rebuilt by the program that made them. Nothing here is a document or a setting.
CACHES = {
    "thumbnails": (".cache/thumbnails", "Picture previews", "Dolphin draws them again as you browse."),
    "nix": (".cache/nix", "Nix downloads and evaluations", "The next rebuild takes a little longer."),
    "pip": (".cache/pip", "Python packages", "Downloaded again when needed."),
    "npm": (".npm/_cacache", "npm packages", "Downloaded again when needed."),
    "jetbrains": (".cache/JetBrains", "JetBrains indexes", "The editor re-indexes your projects."),
    "go": (".cache/go-build", "Go builds", "Rebuilt when needed."),
    "unity": (".cache/unity3d", "Unity cache", "Unity rebuilds it."),
}


def size_of(path, timeout=60):
    out = text("du", "-sxB1", path, timeout=timeout)
    return int(out.split()[0]) if out else 0


def scan():
    """Folder sizes under home (three levels) plus the biggest files. Runs at idle priority."""
    idle = ("nice", "-n", "19", "ionice", "-c", "3")
    # du exits 1 when it cannot read some folder; the rest of its output is still right.
    code, out, err = run(*idle, "du", "-xB1", "--max-depth=3", HOME, timeout=900)
    if code not in (0, 1):
        raise RuntimeError(err.strip()[-200:] or "du failed")
    sizes = {}
    for line in out.splitlines():
        size, _, path = line.partition("\t")
        if size.isdigit() and int(size) >= 50 * 1024**2:
            sizes[path] = int(size)
    code, out, _ = run(
        *idle, "find", HOME, "-xdev", "-type", "f", "-size", "+400M", "-printf", "%b\t%T@\t%p\\0", timeout=900
    )
    files = []
    for row in out.split("\0"):
        fields = row.split("\t", 2)
        if len(fields) == 3:
            files.append({"size": int(fields[0]) * 512, "time": float(fields[1]), "path": fields[2]})
    files.sort(key=lambda f: -f["size"])
    store = size_of("/nix/store", timeout=600)
    result = {"when": time.time(), "home": str(HOME), "sizes": sizes, "files": files[:200], "store": store}
    target = paths.data_dir() / "storage.json"
    target.with_suffix(".new").write_text(json.dumps(result))
    target.with_suffix(".new").replace(target)
    return result


def last_scan():
    try:
        return json.loads((paths.data_dir() / "storage.json").read_text())
    except (OSError, ValueError):
        return None


def folder(path=None):
    """Children of one folder from the last scan, biggest first."""
    data = last_scan()
    if not data:
        return None
    path = path or data["home"]
    parent = path.rstrip("/")
    rows = [
        {"path": p, "name": p[len(parent) + 1 :], "size": s}
        for p, s in data["sizes"].items()
        if p.startswith(parent + "/") and "/" not in p[len(parent) + 1 :]
    ]
    for row in rows:
        row["open"] = any(p.startswith(row["path"] + "/") for p in data["sizes"])
    rows.sort(key=lambda r: -r["size"])
    total = data["sizes"].get(parent, 0)
    rest = total - sum(r["size"] for r in rows)
    if rest > 0 and rows:
        rows.append({"path": "", "name": "Everything smaller", "size": rest, "open": False})
    return {"path": parent, "home": data["home"], "total": total, "when": data["when"], "rows": rows}


def big_files(limit=60):
    data = last_scan()
    return [f for f in (data or {}).get("files", []) if os.path.lexists(f["path"])][:limit]


def caches():
    rows = []
    for ident, (relative, name, effect) in CACHES.items():
        path = HOME / relative
        if path.is_dir() and not path.is_symlink():
            rows.append({"id": ident, "name": name, "effect": effect, "path": str(path), "size": size_of(path)})
    return sorted((r for r in rows if r["size"] > 1024**2), key=lambda r: -r["size"])


def clear_cache(ident):
    if ident not in CACHES:
        raise ValueError("Unknown cache.")
    path = HOME / CACHES[ident][0]
    if path.is_symlink() or not path.is_dir():
        raise ValueError("That cache is not there any more.")
    before = size_of(path)
    for child in path.iterdir():
        if child.is_dir() and not child.is_symlink():
            shutil.rmtree(child, ignore_errors=True)
        else:
            child.unlink(missing_ok=True)
    return before - size_of(path)


def trash_info():
    folder = HOME / ".local/share/Trash/files"
    try:
        count = len(os.listdir(folder))
    except OSError:
        return {"count": 0, "size": 0}
    return {"count": count, "size": size_of(folder)}


def check_trashable(path):
    """Only things strictly inside home, and never a folder the desktop or this app lives in."""
    given = Path(path)
    if not given.is_absolute() or ".." in given.parts or not os.path.lexists(given):
        raise ValueError("That file is not there any more.")
    real = given.parent.resolve() / given.name
    home = HOME.resolve()
    if home not in real.parents:
        raise ValueError("Only things in your home folder can be moved to the Trash from here.")
    first = real.relative_to(home).parts
    keep = {".config", ".local", ".ssh", ".gnupg", ".cache", ".claude", "nixos-config", "Documents", "Pictures"}
    if len(first) == 1 and first[0] in keep:
        raise ValueError(f"{first[0]} is a folder your system depends on.")
    if first[:2] == (".local", "share") and len(first) == 2 or first[:3] == (".local", "share", "Trash"):
        raise ValueError("That folder cannot be moved to the Trash.")
    return str(real)


def overview():
    usage = shutil.disk_usage("/")
    data = last_scan()
    return {
        "total": usage.total,
        "free": usage.free,
        "used": usage.total - usage.free,
        "store": (data or {}).get("store", 0),
        "home": (data or {}).get("sizes", {}).get(str(HOME), 0),
        "when": (data or {}).get("when"),
        "trash": trash_info(),
        "caches": caches(),
    }
