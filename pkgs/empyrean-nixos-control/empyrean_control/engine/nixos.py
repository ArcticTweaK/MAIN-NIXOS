"""Generations, the config repository, and the arctic.* options."""

import json
import re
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
    else if builtins.isString v then (if builtins.stringLength v > 200 then builtins.substring 0 200 v + "..." else v)
    else if builtins.isList v then (if builtins.all (x: builtins.isString x || builtins.isInt x) v then v else "list of ${toString (builtins.length v)}")
    else if builtins.isFunction v then "computed"
    else if !(builtins.isAttrs v) then toString v
    else if v ? type && v.type == "derivation" then v.name or "package"
    else "set of ${toString (builtins.length (builtins.attrNames v))}";
  safe = v: let r = builtins.tryEval (let s = simple v; in builtins.deepSeq s s); in if r.success then r.value else null;
  hidden = name: builtins.match ".*([Pp]assword|[Tt]oken|[Hh]ash|[Kk]eyFile)[^.]*" name != null && builtins.match ".*managePasswords" name == null;
  walk = path: node:
    if (node._type or "") == "option" then
      (if !(node.visible or true == true) || (node.internal or false) then [ ] else [ {
        name = builtins.concatStringsSep "." path;
        type = node.type.name or "";
        about = if builtins.isString (node.description or "") then node.description or "" else node.description.text or "";
        value = if hidden (builtins.concatStringsSep "." path) then null else safe node.value;
        secret = hidden (builtins.concatStringsSep "." path);
        default = safe (node.default or null);
        choices = if (node.type.name or "") == "enum" then map toString (node.type.functor.payload.values or [ ]) else [ ];
        files = map toString (node.files or [ ]);
        declared = map toString (node.declarations or [ ]);
      } ])
    else if builtins.isAttrs node then builtins.concatMap (n: walk (path ++ [ n ]) node.${n}) (builtins.attrNames node)
    else [ ];
in walk [ "arctic" ] top
"""


def options(timeout=120):
    """Every arctic.* system option with its live value. Takes a few seconds."""
    flake = paths.flake_dir()
    attribute = f"{flake}#nixosConfigurations.{paths.host_name()}.options.arctic"
    code, out, err = run("nix", "eval", "--json", attribute, "--apply", OPTIONS, timeout=timeout)
    if code != 0:
        raise RuntimeError((err.strip().splitlines() or ["nix eval failed"])[-1])
    # Files of this repository show up under a store path that changes with every
    # edit. Shown relative, so an unrelated edit does not look like a new value.
    strip = re.compile(r"^/nix/store/[^/]+-source/")
    rows = json.loads(out)
    host = f"hosts/{paths.host_name()}"
    literals = booleans(read_host())
    for row in rows:
        row["files"] = [strip.sub("", f) for f in row["files"]]
        row["declared"] = [strip.sub("", f) for f in row["declared"]]
        for key in ("value", "default"):
            if isinstance(row[key], str):
                row[key] = strip.sub("", row[key])
        row["about"] = row["about"].strip()
        row["here"] = any(f.startswith(host) for f in row["files"])
        # Only a plain `true` / `false` written once in the host file can be flipped safely.
        row["editable"] = row["type"] == "bool" and len(literals.get(row["name"], [])) == 1
    return rows


def read_host():
    try:
        return paths.host_file().read_text()
    except OSError:
        return ""


TOKEN = re.compile(
    r"""(?P<space>\s+|\#[^\n]*|/\*.*?\*/)
      | (?P<string>"(?:[^"\\]|\\.)*")
      | (?P<block>''(?:[^']|'(?!')|''(?:[$']|\\.))*'')
      | (?P<word>[A-Za-z_][A-Za-z0-9_'-]*)
      | (?P<mark>\$\{|[{}()\[\];=.]|.)""",
    re.X | re.S,
)


def booleans(source):
    """{option path: [(start, end, value)]} for every literal `path = true;` in a Nix file.

    This is a reader for one well-behaved file, not a Nix parser. It follows
    nested sets and ignores comments, strings, lists and anything computed. If
    it is unsure it leaves the option out, and the app then offers no switch.
    """
    found = {}
    scopes = [[]]  # path of each open brace; None marks one we do not follow
    path, pending, value, depth = [], [], None, 0
    after_equals = False
    for match in TOKEN.finditer(source):
        kind, token = match.lastgroup, match[0]
        if kind == "space":
            continue
        if token in ("(", "[", "${"):
            depth += 1
            value = None
            continue
        if token in (")", "]") or (token == "}" and depth):
            depth = max(0, depth - 1)
            continue
        if depth:
            continue
        if token == "{":
            base = scopes[-1]
            if after_equals and pending and base is not None and value is None:
                scopes.append(base + pending)
            elif not after_equals and not path and len(scopes) == 1:
                scopes.append([])  # the module's own body (or its argument list)
            else:
                scopes.append(None)
            path, pending, value, after_equals = [], [], None, False
        elif token == "}":
            if len(scopes) > 1:
                scopes.pop()
            path, pending, value, after_equals = [], [], "closed", True
        elif token == ":":
            # End of a function's argument list; what follows is its body.
            if len(scopes) == 1:
                path, pending, value, after_equals = [], [], None, False
            else:
                value = "computed"
        elif token == "=" and not after_equals:
            pending, path, value, after_equals = path, [], None, True
        elif token == ";":
            if after_equals and isinstance(value, tuple) and scopes[-1] is not None and pending:
                found.setdefault(".".join(scopes[-1] + pending), []).append(value)
            path, pending, value, after_equals = [], [], None, False
        elif after_equals:
            if value is None and token in ("true", "false"):
                value = (match.start(), match.end(), token == "true")
            else:
                value = "computed"
        elif kind == "word":
            path.append(token)
        elif kind == "string":
            path.append(token[1:-1])
        elif token != ".":
            path = []
    return found


def with_boolean(source, name, wanted):
    places = booleans(source).get(name, [])
    if len(places) != 1:
        raise ValueError(f"{name} is not written as a plain true/false in the host file.")
    start, end, _ = places[0]
    return source[:start] + ("true" if wanted else "false") + source[end:]


def set_boolean(name, wanted):
    """Edit the host file, prove the edit did exactly what was asked, or put it back."""
    file = paths.host_file()
    before_text = file.read_text()
    after_text = with_boolean(before_text, name, wanted)
    if after_text == before_text:
        return {"changed": False, "side_effects": []}
    before = {o["name"]: o["value"] for o in options()}
    _write(file, after_text)
    try:
        after = {o["name"]: o["value"] for o in options()}
        if after.get(name) is not wanted:
            raise RuntimeError(f"After the edit {name} is {after.get(name)!r}, so something else sets it too.")
        run_check()
    except Exception:
        _write(file, before_text)
        raise
    effects = [k for k in after if k != name and after[k] != before.get(k)]
    return {"changed": True, "side_effects": effects}


def run_check():
    """Assertions only fire when the whole system is evaluated. Does not build anything."""
    attribute = f"{paths.flake_dir()}#nixosConfigurations.{paths.host_name()}.config.system.build.toplevel.drvPath"
    code, _, err = run("nix", "eval", "--raw", attribute, timeout=300)
    if code != 0:
        lines = [x.strip() for x in err.splitlines() if x.strip()]
        raise RuntimeError("The config no longer evaluates: " + " ".join(lines[-3:])[:400])


def _write(file, content):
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
