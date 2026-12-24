"""Finds pages. A page is a folder with page.json and Page.qml.

Built-in pages live in empyrean_control/pages. Your own go in
~/.config/empyrean-control/plugins and must be switched on in Preferences,
because a page's code runs with the same rights as the app.
"""

import json
import re
from pathlib import Path

from .. import paths

BUILT_IN = Path(__file__).parent.parent / "pages"


def read(folder, built_in):
    try:
        data = json.loads((folder / "page.json").read_text())
        page = folder / "Page.qml"
        if not page.is_file() or not isinstance(data, dict):
            return None
        title = str(data["title"])[:24]
    except (OSError, ValueError, KeyError):
        return None
    ident = folder.name if built_in else "my-" + folder.name
    return {
        "id": re.sub(r"[^a-z0-9-]", "-", ident.lower()),
        "title": title,
        "icon": str(data.get("icon", "puzzle")),
        "group": str(data.get("group", "Your pages"))[:24] if built_in else "Your pages",
        "order": data.get("order", 500) if isinstance(data.get("order", 500), int) else 500,
        "find": str(data.get("find", "")),
        "about": str(data.get("about", ""))[:200],
        "url": page.absolute().as_uri(),
        "builtIn": built_in,
    }


def scan(folder, built_in):
    if not folder.is_dir():
        return []
    rows = [read(child, built_in) for child in sorted(folder.iterdir()) if child.is_dir()]
    return sorted((r for r in rows if r), key=lambda r: r["order"])


def all_pages(enabled=()):
    """(pages to show, every plugin found)"""
    plugins = scan(paths.user_plugins(), False)
    for row in plugins:
        row["enabled"] = row["id"] in enabled
    return scan(BUILT_IN, True) + [p for p in plugins if p["enabled"]], plugins
