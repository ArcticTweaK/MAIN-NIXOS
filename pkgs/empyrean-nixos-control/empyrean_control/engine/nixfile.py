"""Reads a Nix file as things a person can change, and edits exactly those bytes.

Built on tree-sitter's Nix grammar, so comments, strings and layout are never
guessed at. Everything not touched by an edit stays byte for byte the same.
"""

import ctypes
import re
import textwrap
import warnings

import tree_sitter

from empyrean_control import paths


def _grammar():
    """The address of the Nix grammar in its compiled library, which stays loaded."""
    language = ctypes.CDLL(paths.grammar()).tree_sitter_nix
    language.restype = ctypes.c_void_p
    return language()


with warnings.catch_warnings():
    warnings.simplefilter("ignore", DeprecationWarning)  # the binding still hands over an int
    _PARSER = tree_sitter.Parser(tree_sitter.Language(_grammar()))

KEYWORDS = {"let", "in", "with", "rec", "inherit", "if", "then", "else", "assert", "or"}
PLAIN_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_'-]*")
PACKAGE = re.compile(r"[A-Za-z_][A-Za-z0-9_'+-]*(\.[A-Za-z_][A-Za-z0-9_'+-]*)*")
WRAPPERS = {"mkForce", "mkDefault", "mkBefore", "mkAfter"}
STRINGS = ("string_expression", "indented_string_expression")
NUMBERS = {"integer_expression": int, "float_expression": float}


class EditError(ValueError):
    """An edit that cannot be made; the message is for the person using the app."""


# ── values to Nix and back ───────────────────────────────────────────────────
def quote(text):
    for raw, safe in (("\\", "\\\\"), ('"', '\\"'), ("${", "\\${"), ("\n", "\\n"), ("\t", "\\t"), ("\r", "\\r")):
        text = text.replace(raw, safe)
    return f'"{text}"'


def attribute(name):
    return name if PLAIN_NAME.fullmatch(name) and name not in KEYWORDS else quote(name)


def to_nix(value, indent=""):
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, float):
        text = format(value, "f").rstrip("0")
        return text + "0" if text.endswith(".") else text
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        # '' strings lose shared indentation and cannot hold \r or tabs safely; use them only when they fit.
        if "\n" in value and not re.search(r"[\r\t]|''|'\$|'\n|'$", value) and textwrap.dedent(value) == value:
            body = value.replace("''", "'''").replace("${", "''${")
            lines = [f"{indent}  {line}" if line.strip() else line.strip() for line in body.split("\n")]
            if lines[-1] == "" and all(x == "" or x.strip() for x in value.split("\n")):
                return "''\n" + "\n".join(lines[:-1]) + f"\n{indent}''"
        return quote(value)
    if isinstance(value, list):
        items = [to_nix(v, indent + "  ") for v in value]
        if sum(map(len, items)) + len(items) < 60 and not any("\n" in i for i in items):
            return "[ " + "".join(i + " " for i in items) + "]"
        return "[\n" + "".join(f"{indent}  {i}\n" for i in items) + f"{indent}]"
    raise EditError("That kind of value has to be written as Nix code.")


ESCAPES = {"n": "\n", "t": "\t", "r": "\r"}


def _string_value(node, src):
    """The text of a string without ${...}, or None when it is computed."""
    if any(c.type == "interpolation" for c in node.children):
        return None
    raw = src[node.start_byte : node.end_byte].decode()
    if node.type == "string_expression":
        return re.sub(r"\\(.)", lambda m: ESCAPES.get(m[1], m[1]), raw[1:-1], flags=re.S)
    body = raw[2:-2]
    lines = body.split("\n")
    if len(lines) > 1 and not lines[0].strip(" "):
        lines = lines[1:]
    if lines and not lines[-1].strip(" "):
        last = [""]
        lines = lines[:-1]
    else:
        last = []
    margins = [len(x) - len(x.lstrip(" ")) for x in lines if x.strip(" ")]
    cut = min(margins, default=0)
    text = "\n".join([x[cut:] for x in lines] + last)
    return re.sub(
        r"'''|''\$|''\\(.)|\$\$", lambda m: ESCAPES.get(m[1], m[1]) if m[1] else {"'''": "''", "''$": "$"}.get(m[0], m[0]),
        text, flags=re.S,
    )  # fmt: skip


# ── one file ─────────────────────────────────────────────────────────────────
class NixFile:
    def __init__(self, text):
        self.text = text
        self.src = text.encode()
        self.root = _PARSER.parse(self.src).root_node
        self.lines = text.split("\n")
        self.entries = []  # what can be shown, in file order
        self.sets = []  # (path, attrset node) where a new line may go
        self.aliases = {}  # cfg -> arctic.apps.browsers
        self.gate = None  # the option that turns this whole file on
        self._comments = {}
        self._seen = {}
        self._collect_comments(self.root)
        if not self.root.has_error and self.root.named_child_count:
            top = [c for c in self.root.named_children if c.type != "comment"]
            if top:
                self._value(top[0], [], {"cond": [], "pkgs": False, "editable": True})

    def broken_line(self):
        """The first line the grammar cannot read, or None."""
        if not self.root.has_error:
            return None
        node = self.root
        while True:
            worse = next((c for c in node.children if c.has_error or c.is_missing or c.type == "ERROR"), None)
            if worse is None:
                return node.start_point[0] + 1
            node = worse

    def code(self, node):
        return self.src[node.start_byte : node.end_byte].decode()

    # ── comments ─────────────────────────────────────────────────────────────
    def _collect_comments(self, node):
        stack = [node]
        while stack:
            here = stack.pop()
            if here.type == "comment":
                self._comments.setdefault(here.start_point[0], here)
            stack.extend(here.children)

    def _full_line(self, row):
        node = self._comments.get(row)
        return node is not None and not self.lines[row][: len(self.lines[row]) - len(self.lines[row].lstrip())].strip() and (
            self.lines[row].lstrip().startswith("#")
        )  # fmt: skip

    @staticmethod
    def _words(raw):
        text = re.sub(r"^#+ ?|^/\*+|\*+/$", "", raw.strip())
        return "" if re.fullmatch(r"[\s─━=\-*#]*", text) else re.sub(r"^\s*[─━]{2,}\s*|\s*[─━]{2,}\s*$", "", text).rstrip()

    def about(self, node):
        """The comment that belongs to a node: the block right above it, then the one behind it."""
        above, row = [], node.start_point[0] - 1
        while row >= 0 and self._full_line(row):
            if re.search(r"[─━]{4,}", self.lines[row]):
                break  # a section heading belongs to the section
            above.append(self._words(self.lines[row]))
            row -= 1
        parts = ["\n".join(reversed(above)).strip()]
        behind = self._trailing(node)
        if behind:
            parts.append(self._words(self.code(behind)))
        return self._flow("\n\n".join(p for p in parts if p))

    @staticmethod
    def _flow(text):
        """Joins hard-wrapped prose, keeps lists and indented lines as they are."""
        out = []
        for block in re.split(r"\n\s*\n", text):
            rows = block.split("\n")
            out.append("\n".join(rows) if any(re.match(r"\s{2,}|\s*[-*•] ", r) for r in rows) else " ".join(rows))
        return "\n\n".join(out)

    def _trailing(self, node):
        for row in (node.end_point[0], node.start_point[0]):
            comment = self._comments.get(row)
            if comment and not self._full_line(row) and comment.start_byte >= node.start_byte:
                between = self.src[node.end_byte : comment.start_byte]
                if row == node.start_point[0] != node.end_point[0]:
                    # `x = { # note`: only when the note follows the opening bracket directly.
                    between = b"" if self.src[node.start_byte : comment.start_byte].rstrip()[-1:] in (b"{", b"[") else b"x"
                if between.strip(b" \t;") == b"":
                    return comment
        return None

    def section(self, row):
        """The nearest heading comment above a line, such as `# ── Core ───`."""
        for number in range(row, -1, -1):
            found = re.search(r"#\s*[─━]{2,}\s*([^─━]+?)\s*[─━]{2,}", self.lines[number])
            if found:
                return found[1]
        return ""

    # ── reading ──────────────────────────────────────────────────────────────
    def _call(self, node):
        """`lib.f a b` as ("f", [a, b]), or (None, [])."""
        arguments = []
        while node.type == "apply_expression":
            arguments.insert(0, node.child_by_field_name("argument"))
            node = node.child_by_field_name("function")
        if node.type == "parenthesized_expression" or not arguments:
            return None, []
        name = self.code(node)
        return (name.rpartition(".")[2], arguments) if re.fullmatch(r"(lib\.)?[A-Za-z]+", name) else (None, [])

    def resolve(self, text):
        """`cfg.audit` becomes `arctic.security.tools.audit`."""
        for short, full in self.aliases.items():
            text = re.sub(rf"(?<![\w.'-]){re.escape(short)}\.", full + ".", text)
        return re.sub(r"(?<![\w.'-])(osConfig|config)\.(?=arctic\.)", "", text)

    def _segments(self, node):
        names = []
        for child in node.named_children:
            if child.type == "identifier":
                names.append(self.code(child))
            elif child.type == "string_expression":
                value = _string_value(child, self.src)
                names.append(value if value is not None else self.code(child))
            elif child.type != "comment":
                names.append(self.code(child))
        return names

    def _bindings(self, node):
        for child in node.children:
            if child.type == "binding_set":
                yield from (c for c in child.children if c.type == "binding")

    def _value(self, node, path, state):
        """Follow an expression down to the things worth showing."""
        kind = node.type
        if kind == "function_expression" and not path:
            return self._value(node.child_by_field_name("body"), path, state)
        if kind == "let_expression":
            if not path:
                for binding in self._bindings(node):
                    value = self.code(binding.child_by_field_name("expression"))
                    found = re.fullmatch(r"(?:osConfig|config)\.(arctic(?:\.[\w'-]+)+)", value)
                    if found:
                        self.aliases[self.code(binding.child_by_field_name("attrpath"))] = found[1]
            return self._value(node.child_by_field_name("body"), path, state)
        if kind == "with_expression":
            inside = state["pkgs"] or self.code(node.child_by_field_name("environment")) == "pkgs"
            return self._value(node.child_by_field_name("body"), path, {**state, "pkgs": inside})
        if kind == "parenthesized_expression":
            return self._value(node.child_by_field_name("expression"), path, state)
        if kind == "attrset_expression" or kind == "rec_attrset_expression":
            if path[-1:] != ["options"] and path[:1] != ["options"]:
                rows = list(self._bindings(node))
                if state["editable"] and not state["cond"]:
                    self.sets.append((tuple(path), node))
                for binding in rows:
                    names = self._segments(binding.child_by_field_name("attrpath"))
                    self._binding(binding, path + names, state)
                if not rows and path:
                    self._add(node, path, state, "code")
            return None
        name, arguments = self._call(node)
        if name == "mkIf" and len(arguments) == 2:
            condition = self.resolve(self.code(arguments[0]))
            if path == ["config"] and state["editable"] and self.gate is None and re.fullmatch(r"arctic(\.[\w'-]+)+", condition):
                self.gate = condition
                return self._value(arguments[1], path, state)
            return self._value(arguments[1], path, {**state, "cond": [*state["cond"], condition]})
        if name in WRAPPERS and len(arguments) == 1:
            return self._value(arguments[0], path, state)
        if name == "mkMerge" and len(arguments) == 1 and arguments[0].type == "list_expression":
            for child in arguments[0].named_children:
                if child.type != "comment":
                    self._value(child, path, {**state, "editable": False})
            return None
        return self._leaf(node, path, state) if path else None

    def _binding(self, binding, path, state):
        if path[0] in ("options", "imports", "meta"):
            return
        value = binding.child_by_field_name("expression")
        first = len(self.entries)
        self._value(value, path, state)
        for entry in self.entries[first:]:
            if entry["path"] == path and entry["_binding"] is None:
                entry["_binding"] = binding
                entry["about"] = self.about(binding)

    def _leaf(self, node, path, state):
        kind = node.type
        if kind == "variable_expression" and self.code(node) in ("true", "false", "null"):
            word = self.code(node)
            return self._add(node, path, state, "null" if word == "null" else "bool", None if word == "null" else word == "true")
        if kind in NUMBERS:
            return self._add(node, path, state, "number", NUMBERS[kind](self.code(node)))
        if kind == "unary_expression" and re.fullmatch(r"-\s*[\d.]+", self.code(node)):
            text = self.code(node).replace(" ", "")
            return self._add(node, path, state, "number", float(text) if "." in text else int(text))
        if kind in STRINGS:
            value = _string_value(node, self.src)
            if value is not None:
                return self._add(node, path, state, "text" if "\n" in value else "string", value)
        groups = self._groups(node, state, [])
        if groups:
            items = [i for g in groups for i in g["items"]]
            texts = [i for i in items if i["literal"]]
            if kind == "list_expression" and any(c.type.endswith("attrset_expression") for c in node.named_children):
                for number, child in enumerate(c for c in node.named_children if c.type != "comment"):
                    self._value(child, [*path, f"[{number}]"], {**state, "editable": False})
                return None
            # `cfg.paths ++ [ "a" ]` can gain and lose items, but is not replaced as a whole.
            whole = kind == "list_expression"
            if items and len(texts) == len(items):
                return self._add(node, path, state, "list", [i["value"] for i in items] if whole else None, groups)
            if path[-1].lower().endswith("packages") or (state["pkgs"] or groups[0]["pkgs"]):
                return self._add(node, path, state, "packages", None, groups)
            if not items and whole:
                return self._add(node, path, state, "list", [], groups)
        return self._add(node, path, state, "code")

    def _groups(self, node, state, conditions):
        """Every list in `[ a ] ++ lib.optionals cfg.x [ b ]`, with what switches it on."""
        kind = node.type
        if kind == "parenthesized_expression":
            return self._groups(node.child_by_field_name("expression"), state, conditions)
        if kind == "with_expression":
            inside = state["pkgs"] or self.code(node.child_by_field_name("environment")) == "pkgs"
            return self._groups(node.child_by_field_name("body"), {**state, "pkgs": inside}, conditions)
        if kind == "binary_expression" and self.code(node.child_by_field_name("operator")) == "++":
            return [
                g for side in ("left", "right") for g in self._groups(node.child_by_field_name(side), state, conditions)
            ]
        name, arguments = self._call(node)
        if name in ("optionals", "mkIf") and len(arguments) == 2:
            text = " ".join(self.resolve(self.code(arguments[0])).split())
            text = text[1:-1] if text.startswith("(") and text.endswith(")") else text
            return self._groups(arguments[1], state, [*conditions, text])
        if kind != "list_expression":
            return []
        items = []
        for child in node.named_children:
            if child.type == "comment":
                continue
            text = self.code(child)
            value = _string_value(child, self.src) if child.type in STRINGS else None
            if child.type in NUMBERS:
                value = NUMBERS[child.type](text)
            simple = child.type in ("variable_expression", "select_expression")
            items.append(
                {
                    "text": text, "name": str(value) if value is not None else re.sub(r"^pkgs\.", "", " ".join(text.split())),
                    "value": value, "literal": value is not None, "simple": simple or value is not None,
                    "about": self.about(child), "line": child.start_point[0] + 1, "_node": child,
                }
            )  # fmt: skip
        condition = " && ".join(conditions)
        single = re.fullmatch(r"arctic(\.[\w'-]+)+", condition)
        return [{"cond": condition, "option": condition if single else "", "items": items, "pkgs": state["pkgs"], "_node": node}]

    def _add(self, node, path, state, kind, value=None, groups=None):
        base = ".".join(attribute(p) if not p.startswith("[") else p for p in path)
        self._seen[base] = count = self._seen.get(base, 0) + 1
        self.entries.append(
            {
                "key": base if count == 1 else f"{base}#{count}", "path": path, "kind": kind, "value": value,
                "code": self.code(node), "line": node.start_point[0] + 1, "end": node.end_point[0] + 1,
                "about": "", "cond": " && ".join(state["cond"]), "groups": groups, "_node": node, "_binding": None,
            }
        )  # fmt: skip

    def public(self):
        """The entries as plain data."""

        def clean(row):
            row = {k: v for k, v in row.items() if not k.startswith("_")}
            if row.get("groups"):
                row["groups"] = [
                    {**{k: v for k, v in g.items() if not k.startswith("_")},
                     "items": [{k: v for k, v in i.items() if not k.startswith("_")} for i in g["items"]]}
                    for g in row["groups"]
                ]  # fmt: skip
            return row

        return [clean(e) for e in self.entries]

    # ── writing: every method returns the whole new text ─────────────────────
    def _swap(self, start, stop, new):
        return (self.src[:start] + new.encode() + self.src[stop:]).decode()

    def _entry(self, key):
        found = next((e for e in self.entries if e["key"] == key), None)
        if not found:
            raise EditError(f"{key} is no longer in this file.")
        return found

    def _margin(self, row):
        line = self.lines[row]
        return line[: len(line) - len(line.lstrip())]

    def set_value(self, key, value):
        entry = self._entry(key)
        if entry["kind"] in ("code", "packages") or (entry["kind"] == "list" and entry["value"] is None):
            raise EditError(f"{key} is computed. Change it in the code.")
        node = entry["_node"]
        return self._swap(node.start_byte, node.end_byte, to_nix(value, self._margin(node.start_point[0])))

    def set_code(self, key, code):
        node = self._entry(key)["_node"]
        check_expression(code)
        return self._swap(node.start_byte, node.end_byte, code.strip())

    def _group(self, key, number):
        groups = self._entry(key)["groups"] or []
        if not isinstance(number, int) or not 0 <= number < len(groups):
            raise EditError(f"{key} has no such list.")
        return self._entry(key), groups[number]

    def add_item(self, key, number, value):
        entry, group = self._group(key, number)
        if entry["kind"] == "packages":
            if not isinstance(value, str) or not PACKAGE.fullmatch(value):
                raise EditError("That is not a package name.")
            code = value if group["pkgs"] else "pkgs." + value
        else:
            code = to_nix(value)
        if any(i["text"] == code or i["name"] == str(value) for i in group["items"]):
            raise EditError(f"{value} is already in this list.")
        node = group["_node"]
        close = node.end_byte - 1
        if node.start_point[0] == node.end_point[0]:
            head = self.src[node.start_byte + 1 : close].decode().strip()
            return self._swap(node.start_byte, node.end_byte, f"[ {head} {code} ]" if head else f"[ {code} ]")
        rows = [i["_node"].start_point[0] for i in group["items"]]
        margin = self._margin(rows[-1]) if rows else self._margin(node.end_point[0]) + "  "
        line_start = self.src.rfind(b"\n", 0, close) + 1
        if self.src[line_start:close].strip():  # `]` shares its line with the last item
            return self._swap(close, close, f"\n{margin}{code}\n{self._margin(node.start_point[0])}")
        return self._swap(line_start, line_start, f"{margin}{code}\n")

    def remove_item(self, key, number, text):
        _, group = self._group(key, number)
        item = next((i for i in group["items"] if i["text"] == text), None)
        if not item:
            raise EditError(f"{text} is no longer in this list.")
        return self._cut(item["_node"])

    def _cut(self, node):
        """Remove a node with the note behind it. Notes above stay: they may be about more than this."""
        start, stop = node.start_byte, node.end_byte
        comment = self._trailing(node) if node.start_point[0] == node.end_point[0] else None
        line_start = self.src.rfind(b"\n", 0, start) + 1
        line_stop = self.src.find(b"\n", stop)
        line_stop = len(self.src) if line_stop < 0 else line_stop
        behind = self.src[comment.end_byte if comment else stop : line_stop]
        if not self.src[line_start:start].strip() and not behind.strip():
            return self._swap(line_start, min(line_stop + 1, len(self.src)), "")
        while self.src[stop : stop + 1] == b" ":
            stop += 1
        return self._swap(start, stop, "")

    def find(self, path):
        """Entries at, or anything below, an option path."""
        here = [e for e in self.entries if e["path"] == path and e["_binding"] is not None]
        below = [e for e in self.entries if len(e["path"]) > len(path) and e["path"][: len(path)] == path]
        return here, below

    def set_path(self, path, code):
        """Write `path = code;`, in place when it is there, otherwise next to its neighbours."""
        here, below = self.find(path)
        if len(here) > 1:
            raise EditError(f"{'.'.join(path)} is written more than once in this file. Change it in the code.")
        if here:
            node = here[0]["_node"]
            return self._swap(node.start_byte, node.end_byte, code)
        whole = [n for p, n in self.sets if list(p) == path]
        if below or whole:
            if len(whole) != 1:
                raise EditError(f"{'.'.join(path)} is spread over several lines. Change it in the code.")
            return self._swap(whole[0].start_byte, whole[0].end_byte, code)
        homes = [(p, n) for p, n in self.sets if list(p) == path[: len(p)]]
        if not homes:
            raise EditError("There is no place for that setting in this file.")
        base, home = max(homes, key=lambda h: len(h[0]))
        rest = path[len(base) :]
        # Next to siblings when they are written `boot.x = …; boot.y = …;`
        rows = list(self._bindings(home))
        kin = [b for b in rows if len(rest) > 1 and self._segments(b.child_by_field_name("attrpath"))[: len(rest) - 1] == rest[:-1]]
        line = ".".join(attribute(p) for p in rest) + f" = {code};"
        if home.start_point[0] == home.end_point[0]:
            head = self.src[home.start_byte : home.end_byte - 1].decode().rstrip()
            return self._swap(home.start_byte, home.end_byte, f"{head} {line} }}")
        anchor = (kin or rows or [None])[-1]
        if anchor is None:
            margin, row = self._margin(home.start_point[0]) + "  ", home.start_point[0]
        else:
            margin, row = self._margin(anchor.start_point[0]), anchor.end_point[0]
        lines = self.lines[:]
        lines.insert(row + 1, margin + line)
        return "\n".join(lines)

    def remove_path(self, path):
        here, below = self.find(path)
        if len(here) == 1 and not below:
            return self._cut(here[0]["_binding"])
        raise EditError(f"{'.'.join(path)} cannot be removed automatically. Change it in the code.")


def check_expression(code):
    tree = _PARSER.parse(code.encode()).root_node
    if tree.has_error or len([c for c in tree.named_children if c.type != "comment"]) != 1:
        raise EditError("That is not complete Nix code yet.")


# ── colours for the code view ────────────────────────────────────────────────
def paint(file):
    """Each line as [[kind, text], ...]. Kinds: c comment, s string, n number, k keyword, b constant, a name, f function."""
    marks = []
    stack = [file.root]
    while stack:
        node = stack.pop()
        if node.type == "comment":
            marks.append((node.start_byte, node.end_byte, "c"))
        elif node.type in ("string_fragment", "escape_sequence", "dollar_escape", '"', "''", "path_fragment", "uri_expression"):
            marks.append((node.start_byte, node.end_byte, "s"))
        elif node.type in NUMBERS:
            marks.append((node.start_byte, node.end_byte, "n"))
        elif node.type in KEYWORDS or (node.type in ("${", "}") and node.parent and node.parent.type == "interpolation"):
            marks.append((node.start_byte, node.end_byte, "k"))
        elif node.type == "identifier":
            parent, kind = node.parent, ""
            if parent.type == "attrpath" and parent.parent.type == "binding":
                kind = "a"
            elif file.code(node) in ("true", "false", "null"):
                kind = "b"
            else:
                call = parent.parent if parent.type == "attrpath" else parent
                if call.parent and call.parent.type == "apply_expression" and call.parent.child_by_field_name("function") == call:
                    kind = "f" if parent.type != "attrpath" or parent.named_children[-1] == node else ""
            if kind:
                marks.append((node.start_byte, node.end_byte, kind))
        stack.extend(node.children)
    marks.sort()
    rows, position = [[]], 0

    def put(kind, start, stop):
        for number, part in enumerate(file.src[start:stop].decode().split("\n")):
            if number:
                rows.append([])
            if part:
                rows[-1].append([kind, part])

    for start, stop, kind in marks:
        if start < position:
            continue
        put("", position, start)
        put(kind, start, stop)
        position = stop
    put("", position, len(file.src))
    return rows
