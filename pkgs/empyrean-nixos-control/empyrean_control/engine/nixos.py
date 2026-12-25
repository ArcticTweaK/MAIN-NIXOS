"""Generations, the config repository, and the arctic.* options."""

import json
import re
import threading
import time
from pathlib import Path

from .. import paths
from .shell import run, text

PROFILES = Path("/nix/var/nix/profiles")
SYSTEM = re.compile(r"/nix/store/[0-9a-z]{32}-nixos-system-[A-Za-z0-9_.+-]+")


def resolve(path):
    try:
        return str(Path(path).resolve(strict=True))
    except (OSError, RuntimeError):
        return None


def generations(root=PROFILES):
    current, booted = resolve("/run/current-system"), resolve("/run/booted-system")
    default = resolve(root / "system")
    rows = []
    for link in root.glob("system-*-link"):
        match = re.fullmatch(r"system-(\d+)-link", link.name)
        target = resolve(link)
        if not match or not target:
            continue
        version = re.search(r"-nixos-system-[^-]+-(.+)$", target)
        kernel = resolve(target + "/kernel")
        kernel = re.search(r"-linux-([0-9.]+)", kernel or "")
        rows.append(
            {
                "number": int(match[1]),
                "created": link.lstat().st_mtime,
                "path": target,
                "version": version[1] if version else "",
                "kernel": kernel[1] if kernel else "",
                "current": target == current,
                "booted": target == booted,
                "default": target == default,
            }
        )
    # Two generations can hold the same system; only the newest of them is "current".
    rows.sort(key=lambda r: -r["number"])
    for flag in ("current", "booted", "default"):
        seen = False
        for row in rows:
            row[flag], seen = row[flag] and not seen, seen or row[flag]
    return rows


def reboot_reason():
    """Why a restart would matter, or None. Most switches need none: only the kernel side does."""
    changed = []
    for part, label in (("kernel", "kernel"), ("initrd", None), ("kernel-modules", "drivers")):
        a, b = resolve(f"/run/booted-system/{part}"), resolve(f"/run/current-system/{part}")
        if a and b and a != b and label:
            changed.append(label)
    return " and ".join(changed) or None


def lock_info(flake=None):
    try:
        lock = json.loads(((flake or paths.flake_dir()) / "flake.lock").read_text())
    except (OSError, ValueError):
        return []
    nodes = lock.get("nodes", {})
    rows = []
    for name, node in nodes.get(lock.get("root", "root"), {}).get("inputs", {}).items():
        locked = nodes.get(node if isinstance(node, str) else "", {}).get("locked", {})
        if locked:
            rows.append({"name": name, "date": locked.get("lastModified", 0), "rev": (locked.get("rev") or "")[:7]})
    return sorted(rows, key=lambda r: r["name"] != "nixpkgs")


def repo():
    flake = paths.flake_dir()
    status = text("git", "-C", flake, "status", "--porcelain=v1", "--branch")
    if status is None:
        return None
    lines = status.splitlines()
    head = lines[0] if lines else ""
    ahead, behind = re.search(r"ahead (\d+)", head), re.search(r"behind (\d+)", head)
    log = text("git", "-C", flake, "log", "-12", "--format=%h%x1f%ct%x1f%s") or ""
    return {
        "path": str(flake),
        "branch": re.sub(r"^## (No commits yet on )?", "", head).split("...")[0].split(" ")[0],
        "remote": "..." in head,
        "ahead": int(ahead[1]) if ahead else 0,
        "behind": int(behind[1]) if behind else 0,
        "changes": [{"state": line[:2].strip() or "?", "file": line[3:].strip('"')} for line in lines[1:]],
        "log": [
            dict(zip(("rev", "time", "subject"), row.split("\x1f", 2), strict=True))
            for row in log.splitlines()
            if row.count("\x1f") >= 2
        ],
    }


def diff_text():
    flake = paths.flake_dir()
    return text("git", "-C", flake, "diff", "HEAD", "--stat", "--patch", "--no-color") or ""


# ── Comparing two systems ────────────────────────────────────────────────────
def compare(old, new):
    """What `nvd` says, as data: upgrades, additions, removals and the size change."""
    code, out, err = run("nvd", "--color", "never", "diff", old, new, timeout=90)
    if code != 0:
        return {"error": (err or "nvd failed").strip()[-300:], "changed": [], "added": [], "removed": [], "size": ""}
    result = {"changed": [], "added": [], "removed": [], "size": "", "error": ""}
    section = None
    for line in out.splitlines():
        if line.startswith(("Version changes", "Selection state")):
            section = "changed"
        elif line.startswith("Added packages"):
            section = "added"
        elif line.startswith("Removed packages"):
            section = "removed"
        elif line.startswith("Closure size"):
            size = re.search(r"disk usage ([^)]+?)\)?\.?$", line)
            result["size"] = size[1] if size else line.partition(":")[2].strip()
            section = None
        else:
            match = re.match(r"\[([A-Z.*+-]+)\]\s+#\d+\s+(\S+)\s*(.*)$", line)
            if match and section:
                name, rest = match[2], match[3].strip()
                rest = rest.replace("<none>", "")
                before, arrow, after = rest.partition(" -> ")
                result[section].append(
                    {"name": name, "from": before if arrow else "", "to": after if arrow else rest, "kind": match[1]}
                )
    return result


# ── Options ──────────────────────────────────────────────────────────────────
# Values are only shown for simple types, and never for anything that sounds secret.
OPTIONS = r"""
top: let
  simple = v: if builtins.isBool v || builtins.isInt v || builtins.isFloat v || v == null then v
    else if builtins.isString v then (if builtins.stringLength v > 2000 then builtins.substring 0 2000 v + "..." else v)
    else if builtins.isList v then (if builtins.all (x: builtins.isString x || builtins.isInt x) v then v else "list of ${toString (builtins.length v)}")
    else if builtins.isFunction v then "computed"
    else if !(builtins.isAttrs v) then toString v
    else if v ? type && v.type == "derivation" then v.name or "package"
    else "set of ${toString (builtins.length (builtins.attrNames v))}";
  safe = v: let r = builtins.tryEval (let s = simple v; in builtins.deepSeq s s); in if r.success then r.value else null;
  hidden = name: builtins.match ".*([Pp]assword|[Tt]oken|[Hh]ash|[Kk]eyFile)[^.]*" name != null && builtins.match ".*managePasswords" name == null;
  text = d: if builtins.isString d then d else d.text or "";
  choices = t: if (t.name or "") == "enum" then t.functor.payload.values or [ ] else [ ];
  walk = base: value: path: node:
    if (node._type or "") == "option" then
      (if !(node.visible or true == true) || (node.internal or false) then [ ] else [ (let
        name = builtins.concatStringsSep "." path;
        inner = node.type.nestedTypes.elemType or { };
      in {
        inherit name base;
        type = node.type.name or "";
        inner = inner.name or "";
        what = node.type.description or "";
        about = text (node.description or "");
        value = if hidden name then null else safe (value node path);
        secret = hidden name;
        default = safe (node.default or null);
        example = safe (let e = node.example or null; in if builtins.isAttrs e && e ? text then e.text else e);
        choices = builtins.filter (c: builtins.isString c || builtins.isInt c) (choices node.type ++ choices inner);
        files = map toString (node.files or [ ]);
        declared = map toString (node.declarations or [ ]);
      }) ])
    else if builtins.isAttrs node then builtins.concatMap (n: walk base value (path ++ [ n ]) node.${n}) (builtins.attrNames node)
    else [ ];
  # home-manager's options live inside a submodule: names and types come from
  # the type, values from the finished configuration.
  people = top.config.home-manager.users or { };
  person = user: let
    base = [ "home-manager" "users" user ];
    tree = top.options.home-manager.users.type.getSubOptions base;
    dig = builtins.foldl' (set: key: set.${key}) people.${user};
  in walk base (_: path: dig path) [ "arctic" ] (tree.arctic or { });
in walk [ ] (node: _: node.value) [ "arctic" ] top.options.arctic
  ++ builtins.concatMap person (builtins.attrNames people)
"""

NUMBER_TYPES = {"int", "float", "number", "positiveInt", "unsignedInt", "intBetween", "numberBetween", "numberNonnegative"}


def control(row):
    """Which control fits an option: (kind, may be unset, lowest, highest)."""
    optional = row["type"] == "nullOr"
    name = row["inner"] if optional else row["type"]
    low = high = None
    between = re.search(r"between (-?[\d.]+) and (-?[\d.]+)", row["what"])
    if between:
        low, high = float(between[1]), float(between[2])
    elif re.search(r"meaning >=?\s*0", row["what"]):
        low = 1.0 if re.search(r"meaning >0", row["what"]) else 0.0
    if name == "bool":
        kind = "bool"
    elif name == "enum":
        kind = "enum"
    elif name in NUMBER_TYPES or re.fullmatch(r"(un)?signedInt\d+", name):
        kind = "number" if name in ("float", "number", "numberBetween", "numberNonnegative") else "int"
    elif name in ("str", "nonEmptyStr", "singleLineStr", "passwdEntry") or name.startswith("strMatching"):
        kind = "string"
    elif name in ("separatedString", "lines"):
        kind = "text"
    elif name == "listOf" and not optional and isinstance(row["value"], list) and row["inner"] in ("str", "enum", "nonEmptyStr"):
        kind = "list"
    elif name == "listOf" and not optional and isinstance(row["value"], list) and re.search(r"[iI]nt", row["inner"]):
        kind = "numbers"
    else:
        kind = "code"
    return kind, optional, low, high


def nix_error(err):
    """The sentence that matters from a Nix error, without the store path of a copy."""
    lines = [re.sub(r"\x1b\[[0-9;]*m", "", x).strip() for x in err.splitlines()]
    lines = [re.sub(r"(/nix/store/[^/\s]+-source|/tmp/empyrean-check-[^/\s]+/config)/", "", x) for x in lines if x]
    if "Failed assertions:" in lines:
        return " ".join(lines[lines.index("Failed assertions:") + 1 :])[:600]
    starts = [n for n, x in enumerate(lines) if x.startswith("error:")]
    if starts:
        tail = [x for x in lines[starts[-1] :] if not re.match(r"warning:|…|\d*\s*\|", x)]
        return re.sub(r"\bat (\S+?):(\d+):\d+:?", r"in \1, line \2", " ".join(tail))[:600]
    return " ".join(lines[-3:])[:600] or "nix gave no reason"


def read_options(flake=None, timeout=120):
    """Every arctic.* option, the system's and your own, with its live value."""
    attribute = f"{flake or paths.flake_dir()}#nixosConfigurations.{paths.host_name()}"
    code, out, err = run("nix", "eval", "--json", "--no-write-lock-file", attribute, "--apply", OPTIONS, timeout=timeout)
    if code != 0:
        raise RuntimeError(nix_error(err))
    # Files of this repository show up under a store path that changes with every
    # edit. Shown relative, so an unrelated edit does not look like a new value.
    strip = re.compile(r"/nix/store/[^/\s]+-source/")
    rows = json.loads(out)
    for row in rows:
        row["files"] = [strip.sub("", f) for f in row["files"]]
        row["declared"] = [strip.sub("", f) for f in row["declared"]]
        for key in ("value", "default", "example"):
            if isinstance(row[key], str):
                row[key] = strip.sub("", row[key])
        row["about"] = row["about"].strip()
        row["kind"], row["optional"], row["low"], row["high"] = control(row)
    return rows


_cache = (None, None)
_cache_lock = threading.Lock()


def _stamp():
    flake = paths.flake_dir()
    newest = [(flake / "flake.lock").stat().st_mtime_ns, (flake / "flake.nix").stat().st_mtime_ns]
    for folder in ("hosts", "modules", "lib", "pkgs", "overlays"):
        stamps = [file.stat().st_mtime_ns for file in (flake / folder).rglob("*.nix")]
        newest += [len(stamps), max(stamps, default=0)]
    return newest


def options():
    """read_options(), remembered until a Nix file changes. It takes a few seconds."""
    global _cache
    with _cache_lock:
        key = _stamp()
        if _cache[0] != key:
            _cache = (key, read_options())
        return _cache[1]


def run_check(flake=None):
    """Assertions only fire when the whole system is evaluated. Does not build anything."""
    attribute = f"{flake or paths.flake_dir()}#nixosConfigurations.{paths.host_name()}.config.system.build.toplevel.drvPath"
    code, _, err = run("nix", "eval", "--raw", "--no-write-lock-file", attribute, timeout=300)
    if code != 0:
        raise RuntimeError("The config would no longer work, so nothing was saved. " + nix_error(err))


def write(file, content):
    temporary = file.with_name(file.name + ".empyrean-new")
    temporary.write_text(content)
    temporary.chmod(file.stat().st_mode & 0o777)
    temporary.replace(file)


def gc_policy():
    show = text("systemctl", "show", "nix-gc.service", "-p", "ExecStartPre") or ""
    keep = re.search(r"--delete-generations \+(\d+)", show)
    return int(keep[1]) if keep else None


def age(stamp):
    days = int((time.time() - stamp) // 86400)
    return "today" if days < 1 else "yesterday" if days == 1 else f"{days} days ago"
