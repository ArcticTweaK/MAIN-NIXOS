"""The whole configuration as one picture, and safe edits to it.

A window never writes a file. It collects edits and sends them along; they are
tried on a copy, the whole system is evaluated there, and only a config that
still works is written back.
"""

import concurrent.futures
import difflib
import hashlib
import json
import re
import shutil
import tempfile
from functools import lru_cache
from pathlib import Path

from .. import paths
from . import nixos
from .nixfile import EditError, NixFile, attribute, check_expression, paint, to_nix
from .shell import run, text

# id, title, icon, side of the map, folders or files that belong to it
AREAS = (
    ("core", "Core", "cpu", "left", ("modules/nixos/core/",)),
    ("security", "Security", "shield-check", "left", ("modules/nixos/security/",)),
    ("network", "Network", "globe", "left", ("modules/nixos/network/",)),
    ("disk", "Disk", "hard-drive", "left", ("modules/nixos/disk/",)),
    ("virt", "Virtual machines", "box", "left", ("modules/nixos/virt/",)),
    ("base", "Foundation", "layers", "left", ("flake.nix", "lib/", "overlays/", "pkgs/", "modules/")),
    ("desktop", "Desktop", "monitor", "right", ("modules/nixos/desktop/",)),
    ("apps", "Apps", "package", "right", ("modules/nixos/apps/",)),
    ("gaming", "Gaming", "gamepad-2", "right", ("modules/nixos/gaming/",)),
    ("look", "My desktop", "palette", "right", ("modules/home/desktop/", "modules/home/discord.nix", "modules/home/packages.nix")),
    ("shell", "My terminal", "terminal", "right", ("modules/home/shell/", "modules/home/terminal/")),
    ("dev", "My tools", "wrench", "right", ("modules/home/dev/",)),
    ("host", "This computer", "house", "centre", ("hosts/",)),
)  # fmt: skip
NAMES = {
    "dns": "DNS", "gpg": "GPG", "gpu": "Graphics card", "ssh": "SSH", "tor": "Tor", "nix": "Nix", "clamav": "ClamAV", "libvirt": "libvirt",
    "apparmor": "AppArmor", "tmux": "tmux", "secureboot": "Secure Boot", "base": "Connection", "dev": "Development", "control": "This app",
    "disko": "Disk layout", "health": "Disk health", "flake": "Inputs and outputs", "mkHost": "How a computer is built",
    "reverse-engineering": "Reverse engineering", "packages": "Command line tools", "users": "Accounts", "locale": "Language and time",
}  # fmt: skip
EXACT = {
    "modules/nixos/desktop/displays.nix": "Monitors", "modules/home/desktop/displays.nix": "Monitor safety net",
    "modules/home/packages.nix": "My packages", "modules/home/discord.nix": "Discord", "modules/home/desktop/plasma.nix": "Plasma look and feel",
    "modules/nixos/desktop/plasma.nix": "Plasma", "overlays/default.nix": "Package fixes", "pkgs/default.nix": "My own packages",
    "modules/nixos/gaming/default.nix": "Gaming basics", "modules/nixos/network/default.nix": "Network basics",
    "lib/default.nix": "Library", "pkgs/empyrean-nixos-control/default.nix": "This app's recipe",
    "pkgs/simpletux-splash/default.nix": "Splash screen", "pkgs/sweet-ambar-blue/default.nix": "Sweet Ambar Blue",
}  # fmt: skip
HOST_NAMES = {"default": "All my choices", "discord": "Discord plugins", "disko": "Disk layout", "hardware": "Hardware facts"}


def host_file():
    return f"hosts/{paths.host_name()}/default.nix"


# ── files ────────────────────────────────────────────────────────────────────
def files():
    listed = text("git", "-C", paths.flake_dir(), "ls-files", "-z", "--", "*.nix")
    return [f for f in (listed or "").split("\0") if f and (paths.flake_dir() / f).is_file()]


def read(file):
    """Only Nix files that belong to the config; never a path from outside it."""
    if file not in files():
        raise EditError(f"{file} is not part of your config.")
    return (paths.flake_dir() / file).read_text()


@lru_cache(maxsize=256)
def parse(content):
    return NixFile(content)


def fingerprint(content):
    return hashlib.sha256(content.encode()).hexdigest()[:16]


def _title(file):
    stem = Path(file).stem
    if file in EXACT:
        return EXACT[file]
    if file.startswith("hosts/"):
        return HOST_NAMES.get(stem, stem.capitalize())
    if stem == "default":
        stem = Path(file).parent.name
    return NAMES.get(stem) or stem.replace("-", " ")[:1].upper() + stem.replace("-", " ")[1:]


def _headline(file):
    """The first sentence of a file's banner comment."""
    for line in file.lines[:40]:
        match = re.match(r"#  (\S.*)", line)
        if match:
            return match[1].strip().rstrip(".")
    return ""


def _area(file):
    """The area with the most specific matching folder."""
    fits = [(len(p), n) for n, a in enumerate(AREAS) for p in a[4] if file.startswith(p)]
    return max(fits, default=(0, 5))[1]


def overview():
    """Every file, sorted into areas. Pure parsing, so it is ready at once."""
    areas = [{"id": a, "title": t, "icon": i, "side": s, "modules": []} for a, t, i, s, _ in AREAS]
    stats = {"files": 0, "lines": 0, "packages": 0, "values": 0}
    packages = []
    for name in files():
        file = parse(read(name))
        area = _area(name)
        stats["files"] += 1
        stats["lines"] += len(file.lines)
        declares = "mkOption" in file.text or "mkEnableOption" in file.text
        # Files that only list other files have nothing to show.
        if not file.entries and not declares and not file.broken_line() and Path(name).name == "default.nix":
            if not name.startswith("pkgs/"):
                continue
        rows = []
        for entry in file.entries:
            if entry["kind"] != "packages":
                continue
            for number, group in enumerate(entry["groups"]):
                for item in group["items"]:
                    if item["simple"]:
                        rows.append(
                            {"name": item["name"], "about": item["about"], "file": name, "line": item["line"],
                             "key": entry["key"], "group": number, "option": group["option"], "cond": group["cond"]}
                        )  # fmt: skip
        packages += rows
        stats["packages"] += len(rows)
        stats["values"] += len(file.entries)
        areas[area]["modules"].append(
            {
                "file": name, "title": _title(name), "about": _headline(file), "lines": len(file.lines), "gate": file.gate or "",
                "packages": len(rows), "values": len(file.entries), "broken": file.broken_line() or 0,
            }
        )  # fmt: skip
    return {
        "host": paths.host_name(), "hostFile": host_file(), "areas": [a for a in areas if a["modules"]],
        "stats": stats, "packages": sorted(packages, key=lambda p: p["name"].lower()), "canUndo": bool(_undo_state()),
    }  # fmt: skip


# ── options, joined with where and why they are set ──────────────────────────
def option_path(option):
    return [*option["base"], *option["name"].split(".")]


def options():
    rows = nixos.options()
    host = parse(read(host_file()))
    out = []
    for row in rows:
        here, below = host.find(option_path(row))
        whole = [n for p, n in host.sets if list(p) == option_path(row)]
        entry = here[0] if here else below[0] if below else None
        line = entry["line"] if here else whole[0].start_point[0] + 1 if whole else entry["line"] if entry else 0
        out.append(
            {
                **row, "here": bool(entry or whole), "line": line,
                "note": here[0]["about"] if here else "", "code": here[0]["code"] if here else host.code(whole[0]) if whole else "",
                "key": here[0]["key"] if len(here) == 1 else "",
                "editable": not row["secret"] and len(here) < 2,
            }
        )  # fmt: skip
    return out


# ── edits ────────────────────────────────────────────────────────────────────
def _one(edit, known, current):
    """(file, new text) for one edit, applied to what earlier edits left behind."""
    kind = edit.get("op")
    if kind in ("option", "reset"):
        option = known.get(edit.get("name"))
        if not option:
            raise EditError(f"There is no setting called {edit.get('name')}.")
        if option["secret"]:
            raise EditError("Settings that hold secrets are not changed here.")
        file = host_file()
        doc = parse(current(file))
        if kind == "reset":
            return file, doc.remove_path(option_path(option))
        if "code" in edit:
            check_expression(edit["code"])
            return file, doc.set_path(option_path(option), edit["code"].strip())
        return file, doc.set_path(option_path(option), to_nix(_like(edit.get("value"), option["kind"] == "number"), "  "))
    file = edit.get("file")
    old = current(file)
    if kind == "text":
        if edit.get("base") != fingerprint(old):
            raise EditError(f"{file} changed since you started editing it.")
        if not isinstance(edit.get("text"), str):
            raise EditError("There is no text to save.")
        return file, edit["text"]
    doc = parse(old)
    if kind == "set":
        before = next((e["value"] for e in doc.entries if e["key"] == edit["key"]), None)
        return file, doc.set_value(edit["key"], _like(edit.get("value"), isinstance(before, float)))
    if kind == "code":
        return file, doc.set_code(edit["key"], edit["code"])
    if kind == "add":
        return file, doc.add_item(edit["key"], edit.get("group", 0), edit["item"])
    if kind == "remove":
        return file, doc.remove_item(edit["key"], edit.get("group", 0), edit["item"])
    raise EditError("That kind of change is not known.")


def plan(edits):
    """({file: new text}, [error or "" per edit], [edits that change nothing]). Writes nothing."""
    texts, errors, idle = {}, [], []
    listed = nixos.options() if any(e.get("op") in ("option", "reset") for e in edits) else []
    known = {o["name"]: o for o in listed}

    def current(file):
        return texts[file] if file in texts else read(file)

    for number, edit in enumerate(edits):
        try:
            file, new = _one(edit, known, current)
            broken = parse(new).broken_line()
            if broken:
                raise EditError(f"{file} has a mistake near line {broken}.")
            if new == current(file):
                idle.append(number)
            texts[file] = new
            errors.append("")
        except KeyError as error:
            errors.append(f"The change is missing its {error}.")
        except EditError as error:
            errors.append(str(error))
    return {f: t for f, t in texts.items() if t != read(f)}, errors, idle


def _changed_lines(old, new):
    """Line numbers in the new text that are new or different."""
    rows = set()
    for tag, _, _, start, stop in difflib.SequenceMatcher(None, old.split("\n"), new.split("\n"), autojunk=False).get_opcodes():
        if tag in ("replace", "insert"):
            rows.update(range(start + 1, stop + 1))
        elif tag == "delete":
            rows.add(max(1, start))
    return sorted(rows)


def view(file, edits=()):
    """One file as the window shows it, with the unsaved edits already in it."""
    old = read(file)
    texts, _, _ = plan(edits)
    new = texts.get(file, old)
    doc = parse(new)
    return {
        "file": file, "title": _title(file), "text": new, "base": fingerprint(new), "lines": paint(doc),
        "marks": _changed_lines(old, new) if new != old else [], "values": doc.public(), "gate": doc.gate or "",
        "sections": {e["key"]: doc.section(e["line"] - 1) for e in doc.entries} if file.startswith("hosts/") else {},
    }  # fmt: skip


def preview(edits):
    texts, errors, idle = plan(edits)
    out = []
    for file, new in texts.items():
        rows = list(difflib.unified_diff(read(file).split("\n"), new.split("\n"), lineterm="", n=2))[2:]
        out.append(
            {
                "file": file, "title": _title(file),
                "added": sum(r.startswith("+") for r in rows), "removed": sum(r.startswith("-") for r in rows),
                "rows": [{"sign": r[:1], "text": r[1:]} if not r.startswith("@@") else {"sign": "@", "text": ""} for r in rows],
            }
        )  # fmt: skip
    return {"files": out, "errors": errors, "idle": idle}


# ── checking and saving ──────────────────────────────────────────────────────
def _copy_with(texts, target):
    """The files git knows about, as they are on disk now, plus the edits."""
    flake = paths.flake_dir()
    listed = text("git", "-C", flake, "ls-files", "-z") or ""
    for name in filter(None, listed.split("\0")):
        source, copy = flake / name, target / name
        if not source.is_symlink() and not source.is_file():
            continue
        copy.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, copy, follow_symlinks=False)
    for name, content in texts.items():
        (target / name).write_text(content)


def _same(a, b):
    return a == b and isinstance(a, bool) == isinstance(b, bool)


def save(edits, say=lambda line: None):
    """Try the edits on a copy, and write them only when the whole config still evaluates."""
    texts, errors, _ = plan(edits)
    wrong = next((e for e in errors if e), None)
    if wrong:
        raise EditError(wrong)
    if not texts:
        return {"files": [], "side_effects": []}
    originals = {f: read(f) for f in texts}
    before = {o["name"]: o["value"] for o in nixos.options()}
    with tempfile.TemporaryDirectory(prefix="empyrean-check-") as folder:
        copy = Path(folder) / "config"
        copy.mkdir()
        _copy_with(texts, copy)
        say("Checking a copy of your config. Your files are untouched until it passes.")
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            whole = pool.submit(nixos.run_check, f"path:{copy}")
            after_rows = pool.submit(nixos.read_options, f"path:{copy}")
            whole.result()
            after = {o["name"]: o["value"] for o in after_rows.result()}
    wanted = {e["name"]: e.get("value") for e in edits if e.get("op") == "option" and "code" not in e}
    for name, value in wanted.items():
        if isinstance(value, (bool, int, float)) and not _same(after.get(name), value):
            raise EditError(f"{name} would still be {after.get(name)!r}, because something else sets it too. Nothing was saved.")
    flake = paths.flake_dir()
    if any((flake / f).read_text() != content for f, content in originals.items()):
        raise EditError("A file changed while this was being checked. Nothing was saved; try again.")
    done = []
    try:
        for name, content in texts.items():
            nixos.write(flake / name, content)
            done.append(name)
    except OSError:
        for name in done:
            nixos.write(flake / name, originals[name])
        raise
    state = {f: {"before": originals[f], "after": fingerprint(texts[f])} for f in texts}
    _undo_file().write_text(json.dumps(state))
    touched = {e.get("name") for e in edits}
    return {"files": sorted(texts), "side_effects": [k for k in after if k not in touched and after[k] != before.get(k)]}


def _undo_file():
    return paths.data_dir() / "last-save.json"


def _undo_state():
    """What the last save replaced, as long as nobody changed those files since."""
    try:
        state = json.loads(_undo_file().read_text())
        fresh = all(fingerprint(read(f)) == row["after"] for f, row in state.items())
    except (OSError, ValueError, KeyError, AttributeError):
        return None
    return state if fresh else None


def undo():
    state = _undo_state()
    if not state:
        raise EditError("Nothing to undo: those files have changed since.")
    for name, row in state.items():
        nixos.write(paths.flake_dir() / name, row["before"])
    _undo_file().unlink(missing_ok=True)
    return sorted(state)


# ── finding packages ─────────────────────────────────────────────────────────
_names = (None, [])


def package_names():
    global _names
    key = (paths.flake_dir() / "flake.lock").stat().st_mtime_ns
    if _names[0] != key:
        attribute_ = f"{paths.flake_dir()}#nixosConfigurations.{paths.host_name()}.pkgs"
        code, out, err = run("nix", "eval", "--json", attribute_, "--apply", "builtins.attrNames", timeout=120)
        if code != 0:
            raise RuntimeError(nixos.nix_error(err))
        _names = (key, [n for n in json.loads(out) if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_+-]*", n)])
    return _names[1]


DESCRIBE = r"""
pkgs: map (name: let
  p = pkgs.${name};
  get = f: let r = builtins.tryEval (let v = f; in builtins.deepSeq v v); in if r.success then r.value else "";
in if get (p.type or "") != "derivation" then null else {
  inherit name;
  about = get (toString (p.meta.description or ""));
  version = get (toString (p.version or ""));
  free = get (p.meta.license.free or true) != false;
  ok = get (p.meta.available or true) == true;
}) (builtins.fromJSON ''@names@'')
"""


def find_packages(words):
    words = str(words).strip().lower().replace(" ", "-")
    if len(words) < 2:
        return []
    hits = [n for n in package_names() if words in n.lower()]
    hits.sort(key=lambda n: (n.lower() != words, not n.lower().startswith(words), len(n), n))
    hits = [h for h in hits[:30] if attribute(h) == h]
    if not hits:
        return []
    where = f"{paths.flake_dir()}#nixosConfigurations.{paths.host_name()}.pkgs"
    code, out, err = run("nix", "eval", "--json", where, "--apply", DESCRIBE.replace("@names@", json.dumps(hits)), timeout=90)
    if code != 0:
        # One package that cannot even be looked at must not hide the others.
        return [{"name": h, "about": "", "version": "", "free": True, "ok": True} for h in hits]
    return [r for r in json.loads(out) if r]


def _whole(value):
    """The window has one kind of number, so 81 arrives as 81.0."""
    if isinstance(value, float) and value.is_integer():
        return int(value)
    if isinstance(value, list):
        return [_whole(v) for v in value]
    if isinstance(value, dict):
        return {k: _whole(v) for k, v in value.items()}
    return value


def _like(value, fractional):
    """...but a setting that holds fractions keeps its 1.0: Nix tells the two apart."""
    return float(value) if fractional and isinstance(value, int) and not isinstance(value, bool) else value


def edits_from(raw):
    """The edits as sent by the window."""
    try:
        rows = json.loads(raw) if isinstance(raw, str) else raw
    except ValueError:
        rows = None
    if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows) or len(rows) > 500:
        raise EditError("That is not a list of changes.")
    return _whole(rows)


__all__ = ["overview", "options", "view", "preview", "save", "undo", "find_packages", "edits_from"]
