"""The engine: samples, remembers, checks and runs jobs. Clients talk JSON lines over a private socket.

    -> {"id": 1, "call": "history", "args": {"seconds": 3600}}
    <- {"id": 1, "ok": {...}}        or {"id": 1, "error": "plain sentence"}
    <- {"event": "live", "data": {...}}
"""

import asyncio
import contextlib
import json
import logging
import os
import pwd
import signal
import socket
import time
from collections import deque
from pathlib import Path

from .. import APP_NAME, __version__, paths
from . import blueprint, health, nixos, storage
from .claude import Chat
from .history import History
from .jobs import Jobs, Refused, catalogue
from .readings import CGROUP, Sampler, read_int
from .shell import run
from .site import Site

log = logging.getLogger("engine")
FAST, SLOW = 2.0, 10.0  # seconds between samples: someone watching / nobody watching
HEALTH_EVERY = 300
RECENT = 450  # samples kept in memory for the live graph
PAGES = Path(__file__).parent.parent / "pages"
# What `empyrean-control look` may ask for. Reading only.
LOOK = {
    "now": "processor, memory, graphics, heat, the busiest apps, health and waiting builds",
    "health": "every check",
    "system": "generations, config repository, flake inputs, restart needed",
    "storage": "disk, folders, caches",
    "errors": "recent errors, crashes and scheduled jobs",
    "ports": "what listens on the network",
    "backup": "the Proton Drive backup",
    "startup": "what makes the start slow",
    "accounts": "the sandbox account",
    "history": "the last day of load and heat",
    "top_apps": "what used the computer in the last day",
    "job_history": "what this app did lately",
    "site": "the EMPYREAN pages and whether they are being served",
}


class Engine:
    def __init__(self):
        self.sampler = Sampler()
        self.history = History(paths.data_dir() / "history.sqlite3")
        self.clients = {}  # writer -> watching?
        self.recent = deque(maxlen=RECENT)
        self.apps = []
        self.health = []
        self.health_time = 0
        self.jobs = Jobs(self.history, self.publish, self.after_job)
        self.wake = asyncio.Event()
        self.check_now = asyncio.Event()
        self.closing = asyncio.Event()
        self.told = self._load_told()
        self.site = Site()
        self.chat = Chat(self.publish, self.after_chat, self.tell_away, [self._page(f) for f in sorted(PAGES.glob("*/page.json"))], LOOK)

    @staticmethod
    def _page(file):
        page = json.loads(file.read_text())
        return f"{page['title']} ({page['about'].rstrip('?')})"

    # ── loops ────────────────────────────────────────────────────────────────
    def watched(self):
        return any(self.clients.values())

    async def sample_loop(self):
        turn, last_apps = 0, time.monotonic()
        self.sampler.sample_apps()
        await asyncio.sleep(1)  # the first reading needs something to compare with
        while True:
            started = time.monotonic()
            try:
                sample = self.sampler.sample()
                watched = self.watched()
                self.recent.append(sample)
                self.history.add(sample)
                # Apps need a walk over ~150 cgroups, so every second sample while watched.
                if not watched or turn % 2 == 0:
                    now = time.monotonic()
                    self.apps = self.sampler.sample_apps()
                    self.history.add_apps(self.apps, now - last_apps)
                    last_apps = now
                    if watched:
                        self.publish("apps", self.apps, watching=True)
                if watched:
                    self.publish("live", sample, watching=True)
            except Exception:
                log.exception("sample failed")
            turn += 1
            pause = (FAST if self.watched() else SLOW) - (time.monotonic() - started)
            self.wake.clear()
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(self.wake.wait(), max(0.2, pause))

    async def health_loop(self):
        tidied = 0
        while True:
            self.check_now.clear()
            try:
                rows = await asyncio.to_thread(health.everything)
                if self.recent:
                    rows = health.live(self.recent[-1]) + rows
                self.health, self.health_time = rows, time.time()
                self.publish("health", self.health_state())
                self.chat.rest()
                await self.notify(rows)
                if time.time() - tidied > 86400:
                    self.history.tidy()
                    tidied = time.time()
            except Exception:
                log.exception("health check failed")
            with contextlib.suppress(TimeoutError):
                await asyncio.wait_for(self.check_now.wait(), HEALTH_EVERY)
                await asyncio.sleep(1)  # let whatever just changed settle

    def health_state(self):
        return {"rows": self.health, "when": self.health_time}

    # ── desktop notifications: only new problems, once each ──────────────────
    def _load_told(self):
        try:
            return set(json.loads((paths.data_dir() / "told.json").read_text()))
        except (OSError, ValueError, TypeError):
            return set()

    async def notify(self, rows):
        serious = {f"{r['id']}:{r['state']}": r for r in rows if r["state"] in ("bad", "warn")}
        fresh = [r for key, r in serious.items() if key not in self.told]
        if set(serious) != self.told:
            self.told = set(serious)
            (paths.data_dir() / "told.json").write_text(json.dumps(sorted(self.told)))
        for row in fresh[:3]:
            await asyncio.to_thread(
                run, "notify-send", "--app-name", APP_NAME, "--icon", "empyrean-nixos-control",
                "--urgency", "critical" if row["state"] == "bad" else "normal", row["title"], row["detail"],
            )  # fmt: skip

    # ── talking to clients ───────────────────────────────────────────────────
    def publish(self, event, data, watching=False):
        if not self.clients:
            return
        line = json.dumps({"event": event, "data": data}, separators=(",", ":")).encode() + b"\n"
        for writer, watches in list(self.clients.items()):
            if watching and not watches:
                continue
            if writer.is_closing() or writer.transport.get_write_buffer_size() > 8 << 20:
                self.drop(writer)  # a client that stopped reading must not eat our memory
            else:
                writer.write(line)

    def drop(self, writer):
        self.clients.pop(writer, None)
        with contextlib.suppress(Exception):
            writer.close()

    def after_job(self, job):
        if job.action == "build" and job.state == "done":
            self.chat.touched = False
            self.chat.tell()
        self.publish("changed", job.action)
        self.check_now.set()

    def after_chat(self, action):
        self.publish("changed", action)

    def tell_away(self, title, text):
        """A desktop notification, but only when nobody has the window open."""
        if self.clients and not self.watched():
            asyncio.get_running_loop().run_in_executor(
                None, run, "notify-send", "--app-name", APP_NAME, "--icon", "empyrean-nixos-control", title, text
            )

    async def serve(self, reader, writer):
        peer = writer.get_extra_info("socket")
        uid = int.from_bytes(peer.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12)[4:8], "little")
        if uid != os.getuid():
            writer.close()
            return
        self.clients[writer] = False
        try:
            while line := await reader.readline():
                await self.answer(writer, line)
        except (ConnectionError, ValueError, asyncio.LimitOverrunError):
            pass
        finally:
            self.drop(writer)

    async def answer(self, writer, line):
        ident = None
        try:
            request = json.loads(line)
            ident = request.get("id")
            method = getattr(self, "call_" + str(request.get("call")), None)
            if method is None:
                raise Refused("The engine does not know that request.")
            result = method(writer, **(request.get("args") or {}))
            if asyncio.iscoroutine(result):
                # Slow answers must not hold up this client's other requests.
                task = asyncio.get_running_loop().create_task(self._later(writer, ident, result))
                self.jobs.tasks.add(task)
                task.add_done_callback(self.jobs.tasks.discard)
                return
            reply = {"id": ident, "ok": result}
        except (Refused, ValueError, TypeError, AttributeError) as error:
            reply = {"id": ident, "error": str(error)}
        self._send(writer, reply)

    async def _later(self, writer, ident, coroutine):
        try:
            reply = {"id": ident, "ok": await coroutine}
        except Exception as error:
            reply = {"id": ident, "error": str(error) or type(error).__name__}
        self._send(writer, reply)

    @staticmethod
    def _send(writer, reply):
        if not writer.is_closing():
            writer.write(json.dumps(reply, separators=(",", ":")).encode() + b"\n")

    # ── requests ─────────────────────────────────────────────────────────────
    def call_hello(self, writer):
        latest = self.recent[-1] if self.recent else None
        return {
            "version": __version__,
            "build": paths.build(),
            "host": paths.host_name(),
            "actions": catalogue(),
            "live": latest,
            "apps": self.apps,
            "health": self.health_state(),
            "candidate": self.jobs.current_candidate(),
            "jobs": [j.public() for j in [*self.jobs.running.values(), *self.jobs.recent]],
            "admin": bool(paths.helper()),
            "chat": self.chat.state(whole=True),
        }

    def call_now(self, writer):
        """The short version, for Claude."""
        return {
            "live": self.recent[-1] if self.recent else None,
            "apps": self.apps[:12],
            "health": [r for r in self.health if r["state"] != "ok"],
            "waiting_build": self.jobs.current_candidate(),
            "running_jobs": [j.public() for j in self.jobs.running.values()],
        }

    def call_health(self, writer):
        return self.health_state()

    # ── the EMPYREAN pages ───────────────────────────────────────────────────
    async def call_site(self, writer, on=None):
        if on is None:
            return await asyncio.to_thread(self.site.state)
        return await asyncio.to_thread(self.site.switch, bool(on))

    # ── Claude ───────────────────────────────────────────────────────────────
    async def call_say(self, writer, text, page=""):
        return await self.chat.say(text, str(page)[:40])

    def call_chat_stop(self, writer):
        self.chat.stop()
        return True

    def call_chat_answer(self, writer, id, allow, lasting=False, words=""):
        self.chat.answer(id, bool(allow), bool(lasting), str(words))
        return True

    def call_chat_set(self, writer, key, value):
        self.chat.set(key, value)
        return True

    def call_chats(self, writer):
        return self.chat.list()

    def call_chat_open(self, writer, session=""):
        self.chat.open(session)
        return True

    def call_chat_forget(self, writer, session):
        return self.chat.forget(session)

    def call_watch(self, writer, on=True):
        self.clients[writer] = bool(on)
        self.wake.set()
        return True

    def call_recent(self, writer):
        """The last minutes, sample by sample, for the live graph."""
        return [
            {
                "t": s["t"],
                "cpu": s["cpu"]["pct"],
                "gpu": (s["gpu"] or {}).get("pct"),
                "mem": 100 * s["mem"]["used"] / max(1, s["mem"]["total"]),
                "memBytes": s["mem"]["used"],
                "cpuTemp": s["cpu"]["temp"],
                "gpuTemp": (s["gpu"] or {}).get("temp"),
                "down": s["net"]["down"],
                "up": s["net"]["up"],
            }
            for s in self.recent
        ]

    def call_history(self, writer, seconds=86400):
        return self.history.series(max(600, min(int(seconds), 90 * 86400)))

    def call_top_apps(self, writer, seconds=86400):
        return self.history.top_apps(max(600, min(int(seconds), 30 * 86400)))

    def call_start(self, writer, action, params=None, typed=""):
        return self.jobs.start(action, params, typed)

    def call_stop(self, writer, id):
        self.jobs.stop(id)
        return True

    def call_job(self, writer, id):
        job = self.jobs.find(id)
        if not job:
            raise Refused("That job's output is gone.")
        return job.public(log=True)

    def call_job_history(self, writer):
        return self.history.jobs()

    def call_check(self, writer):
        self.check_now.set()
        return True

    async def call_system(self, writer):
        def gather():
            return {
                "generations": nixos.generations(),
                "repo": nixos.repo(),
                "inputs": nixos.lock_info(),
                "keep": nixos.gc_policy(),
                "restart": nixos.reboot_reason(),
                "can_undo_update": (paths.data_dir() / "flake.lock.before-update").exists(),
            }

        return await asyncio.to_thread(gather)

    async def call_diff(self, writer):
        return await asyncio.to_thread(nixos.diff_text)

    async def call_compare(self, writer, older, newer):
        by_number = {g["number"]: g["path"] for g in nixos.generations()}
        if older not in by_number or newer not in by_number:
            raise Refused("One of those generations is gone.")
        return await asyncio.to_thread(nixos.compare, by_number[older], by_number[newer])

    # ── the blueprint: the config as a picture ───────────────────────────────
    async def call_blueprint(self, writer):
        return await asyncio.to_thread(blueprint.overview)

    async def call_options(self, writer):
        return await asyncio.to_thread(blueprint.options)

    async def call_file(self, writer, file, edits=()):
        return await asyncio.to_thread(blueprint.view, file, blueprint.edits_from(list(edits)))

    async def call_preview(self, writer, edits):
        return await asyncio.to_thread(blueprint.preview, blueprint.edits_from(edits))

    async def call_find_packages(self, writer, words):
        return await asyncio.to_thread(blueprint.find_packages, words)

    async def call_startup(self, writer):
        return await asyncio.to_thread(health.startup)

    async def call_storage(self, writer):
        return await asyncio.to_thread(storage.overview)

    async def call_folder(self, writer, path=None):
        return await asyncio.to_thread(storage.folder, path)

    async def call_big_files(self, writer):
        return await asyncio.to_thread(storage.big_files)

    async def call_errors(self, writer):
        return await asyncio.to_thread(
            lambda: {"errors": health.errors(), "crashes": health.crashes(24 * 7), "timers": health.timers()}
        )

    async def call_ports(self, writer):
        return await asyncio.to_thread(health.listening)

    async def call_backup(self, writer):
        return await asyncio.to_thread(health.backup_status)

    async def call_accounts(self, writer):
        """The other people-accounts on this computer, i.e. the sandbox."""

        def gather():
            rows = []
            for user in pwd.getpwall():
                if not 1000 <= user.pw_uid < 30000 or user.pw_uid == os.getuid():
                    continue
                slice_ = CGROUP / f"user.slice/user-{user.pw_uid}.slice"
                rows.append(
                    {
                        "name": user.pw_name,
                        "uid": user.pw_uid,
                        "home": user.pw_dir,
                        "active": slice_.exists(),
                        "memory": read_int(slice_ / "memory.current", 0),
                        "tasks": read_int(slice_ / "pids.current", 0),
                        "private": not os.access(user.pw_dir, os.R_OK),
                    }
                )
            return rows

        return await asyncio.to_thread(gather)

    # ── lifetime ─────────────────────────────────────────────────────────────
    async def main(self):
        path = paths.socket_path()
        if path.exists():
            with contextlib.suppress(OSError), socket.socket(socket.AF_UNIX) as probe:
                probe.connect(str(path))
                raise SystemExit("The engine is already running.")
            path.unlink()
        old = os.umask(0o177)
        try:
            server = await asyncio.start_unix_server(self.serve, path=path, limit=1 << 22)
        finally:
            os.umask(old)
        loop = asyncio.get_running_loop()
        for number in (signal.SIGTERM, signal.SIGINT):
            loop.add_signal_handler(number, self.closing.set)
        loops = [asyncio.create_task(self.sample_loop()), asyncio.create_task(self.health_loop())]
        log.info("ready on %s", path)
        if self.site.flag.exists():
            await asyncio.to_thread(self.site.switch, True)
        learning = asyncio.create_task(self.chat.learn())
        await self.closing.wait()
        learning.cancel()
        self.chat.save()
        self.chat.close()
        await asyncio.to_thread(self.site.stop)
        for task in [*loops, *self.jobs.tasks]:
            task.cancel()
        await asyncio.gather(learning, *loops, *self.jobs.tasks, return_exceptions=True)
        server.close()
        self.history.close()
        path.unlink(missing_ok=True)


def main():
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")

    async def start():
        await Engine().main()

    asyncio.run(start())
