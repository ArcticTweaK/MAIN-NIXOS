"""Serves the EMPYREAN folder on this computer and reloads open pages when a file is saved.

It does what VS Code's Five Server does, at the same address. That matters: the
pages keep marks in the browser's storage, which belongs to one address.

Only programs of this user may read it. A port on 127.0.0.1 is open to every
account on the computer, so each connection's owner is looked up first.
"""

import html
import http.client
import logging
import os
import re
import threading
import time
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import quote, urlsplit

from .. import paths

log = logging.getLogger("site")
HOST = "127.0.0.1"  # links say localhost, as Five Server does: to a browser that is another address
LIVE = "/__empyrean_live"
SCRIPT = f"<script>new EventSource({LIVE!r}).onmessage=()=>location.reload()</script>".encode()
SKIP = {"node_modules", "__pycache__", "history"}
WATCHED = {".html", ".css", ".js", ".json", ".svg", ".png", ".jpg", ".webp"}
LISTED = {".html", ".css", ".js", ".md", ".txt", ".py"}


def files(root, kinds):
    for folder, inside, names in os.walk(root):
        inside[:] = sorted(d for d in inside if d not in SKIP and not d.startswith("."))
        for name in sorted(names):
            path = Path(folder, name)
            if path.suffix in kinds and not name.startswith(".") and not path.is_symlink():
                yield path


def owner(client, server):
    """The user id behind a local TCP connection, or None."""

    def spell(address):
        number = "".join(f"{int(part):02X}" for part in reversed(address[0].split(".")))
        return f"{number}:{address[1]:04X}"

    mine, theirs = spell(client), spell(server)
    try:
        rows = Path("/proc/net/tcp").read_text().splitlines()[1:]
    except OSError:
        return None
    for row in rows:
        cells = row.split()
        if cells[1] == mine and cells[2] == theirs:
            return int(cells[7])
    return None


class Handler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 60
    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        ".md": "text/plain; charset=utf-8",
        ".txt": "text/plain; charset=utf-8",
        ".js": "text/javascript; charset=utf-8",
        ".css": "text/css; charset=utf-8",
    }

    def allowed(self):
        port = self.server.server_address[1]
        # Another website cannot point its own name at this port and read the pages.
        if self.headers.get("Host") not in (f"{HOST}:{port}", f"localhost:{port}"):
            return False
        if owner(self.client_address, self.connection.getsockname()) != os.getuid():
            return False
        path = Path(self.translate_path(self.path))
        root = self.server.root
        real = path.resolve()
        return real.is_relative_to(root) and not any(p.startswith(".") for p in path.relative_to(root).parts)

    def do_GET(self):
        if not self.allowed():
            return self.send_error(HTTPStatus.FORBIDDEN)
        if urlsplit(self.path).path == LIVE:
            return self.live()
        path = Path(self.translate_path(self.path))
        if path.suffix == ".html" and path.is_file():
            return self.page(path)
        return super().do_GET()

    def do_HEAD(self):
        if not self.allowed():
            return self.send_error(HTTPStatus.FORBIDDEN)
        return super().do_HEAD()

    def page(self, path):
        data = path.read_bytes()
        at = data.rfind(b"</body>")
        data = data[:at] + SCRIPT + data[at:] if at >= 0 else data + SCRIPT
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def live(self):
        self.close_connection = True
        seen, quiet = self.server.stamp(), 0  # before the browser hears from us, or a quick save is missed
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        while not self.server.ending.wait(1):
            now, quiet = self.server.stamp(), quiet + 1
            if now != seen:
                self.wfile.write(b"data: saved\n\n")
                seen = now
            elif quiet % 10 == 0:
                self.wfile.write(b": still here\n\n")  # notices a closed tab
            self.wfile.flush()

    def end_headers(self):
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def handle(self):
        try:
            super().handle()
        except (ConnectionError, TimeoutError):
            pass

    def log_message(self, *_):
        pass


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, root, port):
        self.root = Path(root).resolve()
        self.ending = threading.Event()
        self._lock, self._stamp, self._when = threading.Lock(), None, 0.0
        super().__init__((HOST, port), lambda *a: Handler(*a, directory=str(self.root)))

    def stamp(self):
        """Changes when a file does. One look per second, however many tabs are open."""
        with self._lock:
            if time.monotonic() - self._when > 0.8:
                rows = []
                for path in files(self.root, WATCHED):
                    try:
                        rows.append((str(path), path.stat().st_mtime_ns))
                    except OSError:
                        continue
                self._stamp, self._when = hash(tuple(rows)), time.monotonic()
            return self._stamp


class Site:
    def __init__(self):
        self.server = None
        self.lock = threading.Lock()
        self.flag = paths.data_dir() / "site-on"
        self.titles = {}

    def start(self):
        with self.lock:
            if self.server or not paths.project_dir().is_dir():
                return
            try:
                self.server = Server(paths.project_dir(), paths.project_port())
            except OSError as error:
                log.info("not serving: %s", error)
                return
            threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def stop(self):
        with self.lock:
            if self.server:
                self.server.ending.set()
                self.server.shutdown()
                self.server.server_close()
                self.server = None

    def switch(self, on):
        if on:
            self.flag.touch()
            if self.elsewhere() == "off":
                self.start()
        else:
            self.flag.unlink(missing_ok=True)
            self.stop()
        return self.state()

    def elsewhere(self):
        """Who has the port when we do not: off, five (these same pages), taken (something else)."""
        page = next(files(paths.project_dir(), {".html"}), None)
        link = http.client.HTTPConnection(HOST, paths.project_port(), timeout=1.5)
        try:
            link.request("HEAD", "/" + quote(str(page.relative_to(paths.project_dir()))) if page else "/")
            return "five" if link.getresponse().status == 200 else "taken"
        except ConnectionRefusedError:
            return "off"
        except (OSError, http.client.HTTPException):
            return "taken"
        finally:
            link.close()

    def title(self, path, changed):
        known = self.titles.get(path)
        if known and known[0] == changed:
            return known[1]
        with path.open(encoding="utf-8", errors="replace") as file:
            found = re.search(r"<title>([^<]*)", file.read(8192))
        name = html.unescape(found[1]).strip() if found else ""
        name = re.sub(r"\s*[·—-]\s*Empyrean$", "", name) or path.stem
        self.titles[path] = (changed, name)
        return name

    def state(self):
        root = paths.project_dir()
        if not root.is_dir():
            return {"exists": False, "folder": str(root), "mode": "off", "groups": [], "recent": []}
        mode = "app" if self.server else self.elsewhere()
        if mode == "off" and self.flag.exists():  # Five Server closed and left the address free
            self.start()
            mode = "app" if self.server else "off"
        base = f"http://localhost:{paths.project_port()}/"
        groups, recent = {}, []
        for path in files(root, LISTED):
            try:
                changed = path.stat().st_mtime
            except OSError:
                continue
            place = path.relative_to(root)
            row = {"file": str(place), "path": str(path), "changed": changed, "title": path.name, "url": base + quote(str(place))}
            if path.suffix == ".html":
                row["title"] = self.title(path, changed)
                groups.setdefault(place.parts[0] if len(place.parts) > 1 else "", []).append(row)
            recent.append(row)
        return {
            "exists": True,
            "folder": str(root),
            "mode": mode,
            "url": base,
            "groups": [{"name": name, "pages": pages} for name, pages in groups.items()],
            "recent": sorted(recent, key=lambda r: -r["changed"])[:8],
        }
