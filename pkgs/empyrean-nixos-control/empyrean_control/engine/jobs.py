"""Everything the app can DO, as a fixed list. A client names an action; it can never send a command.

`admin` actions go through the root helper and always ask for the password.
`confirm` is shown before the action starts. `typed` must be typed by hand.
"""

import asyncio
import json
import os
import re
import shutil
import signal
import time
from collections import deque
from dataclasses import dataclass, field

from .. import paths
from . import blueprint, nixos, storage
from .shell import ENV

PKEXEC = "/run/wrappers/bin/pkexec"


@dataclass(frozen=True)
class Action:
    title: str
    about: str
    lane: str = "misc"  # one job per lane at a time
    admin: bool = False
    confirm: str = ""
    typed: str = ""
    danger: bool = False
    find: str = ""  # extra search words
    params: tuple = ()
    listed: bool = True  # offered in search without needing a parameter


ACTIONS = {
    "build": Action(
        "Build my config", "Builds the system from your config and shows what would change. Changes nothing yet.",
        lane="system", find="rebuild manage nixos switch",
    ),
    "apply": Action(
        "Apply the build", "Switches to the system you just built and makes it the boot default.",
        lane="system", admin=True, find="switch rebuild activate",
    ),
    "try": Action(
        "Try until restart", "Runs the system you just built. A restart brings the old one back.",
        lane="system", admin=True, find="test build",
    ),
    "boot": Action(
        "Use at next start", "Makes the build the boot default without touching what is running.",
        lane="system", admin=True, find="boot next",
    ),
    "update": Action(
        "Get package updates", "Updates flake.lock to the newest packages. Build afterwards to use them.",
        lane="system", find="flake update upgrade nixpkgs",
        confirm="This changes flake.lock only. Your running system stays as it is until you build and apply.",
    ),
    "undo-update": Action(
        "Undo the last update", "Puts back the flake.lock from before the last update.", lane="system", find="revert lock"
    ),
    "generation": Action(
        "Go back to a generation", "Switches to an older system that is still on this disk.",
        lane="system", admin=True, params=("number",), listed=False,
    ),
    "delete-generation": Action(
        "Delete a generation", "Removes one older system from the list and the boot menu.",
        lane="system", admin=True, danger=True, params=("number",), listed=False,
    ),
    "save-config": Action(
        "Save config changes", "Checks your changes on a copy of the config, then writes them to your files.",
        lane="system", params=("edits",), listed=False,
    ),
    "undo-save": Action(
        "Undo the last save", "Puts back the files the last save in Blueprint changed.", lane="system", find="revert config blueprint",
    ),
    "commit": Action(
        "Commit config changes", "Saves all changes in your config to git.", lane="system", params=("message",), listed=False
    ),
    "push": Action(
        "Push config to GitHub", "Uploads your commits.", lane="system", find="git github upload",
        confirm="This uploads your commits to the GitHub repository your config already uses.",
    ),
    "clean": Action(
        "Clean old generations", "Runs your own cleanup rule now instead of waiting for the weekly run.",
        lane="system", admin=True, find="garbage collect gc free space",
        confirm="Generations beyond the number your config keeps are removed. You cannot go back to those.",
    ),
    "emergency-clean": Action(
        "Emergency clean", "Keeps only the running system. For when the disk is full.",
        lane="system", admin=True, danger=True, typed="override", find="garbage free space",
        confirm="Every older generation disappears, including the last one known to start. This ignores your cleanup rule.",
    ),
    "optimise": Action(
        "Deduplicate the Nix store", "Links identical files together. Already automatic here, so it frees little.",
        lane="system", find="optimise store",
    ),
    "reset-failed": Action(
        "Clear failed markers", "Forgets past service failures. It does not fix or restart anything.",
        admin=True, find="systemd failed units",
    ),
    "scrub": Action(
        "Check every disk block", "Reads the whole disk and verifies its checksums. Safe while you work.",
        admin=True, lane="scrub", find="btrfs scrub",
    ),
    "scan": Action("Measure folders", "Finds what is using space in your home folder.", lane="scan", find="disk usage storage"),
    "trash": Action(
        "Move to Trash", "You can restore it from the Trash.", params=("path",), listed=False
    ),
    "empty-trash": Action(
        "Empty the Trash", "Permanently deletes what is in the Trash.", danger=True, find="free space delete",
        confirm="Everything in the Trash is deleted for good. This cannot be undone.",
    ),
    "clear-cache": Action(
        "Clear a cache", "Deletes files the program rebuilds by itself.", params=("id",), listed=False
    ),
    "backup-run": Action("Back up now", "Takes a snapshot and copies it to Proton Drive.", lane="backup", find="restic proton"),
    "backup-test": Action(
        "Test a restore", "Downloads the backup, checks every byte and restores a file.", lane="backup", find="restic verify"
    ),
    "backup-setup": Action(
        "Set up backups", "Opens a terminal: creates the backup password and signs in to Proton.", find="restic proton"
    ),
    "backup-login": Action("Sign in to Proton Drive", "Opens a terminal and your browser.", find="proton login"),
    "claude-login": Action("Sign in to Claude", "Opens a terminal and your browser.", find="claude ai login account"),
    "manage": Action("Open the manage script", "The original terminal menu.", find="terminal nix-manage"),
    "reset-sandbox": Action(
        "Reset the sandbox account", "Opens a terminal that wipes the sandbox user. It asks you to confirm there.",
        find="wipe virus user", danger=True,
    ),
}  # fmt: skip


def catalogue():
    return [
        {
            "id": key, "title": a.title, "about": a.about, "admin": a.admin, "confirm": a.confirm,
            "typed": a.typed, "danger": a.danger, "find": a.find, "listed": a.listed, "lane": a.lane,
        }
        for key, a in ACTIONS.items()
    ]  # fmt: skip


# ── Nix progress ─────────────────────────────────────────────────────────────
class NixProgress:
    """Turns `--log-format internal-json` into "12 of 40 built, 3 of 9 downloaded"."""

    COPIES, BUILDS = 103, 104

    def __init__(self):
        self.kinds = {}
        self.counts = {}
        self.names = {}

    def feed(self, line):
        """A log line to show, or None. Updates the counters either way."""
        if not line.startswith("@nix "):
            return line
        try:
            event = json.loads(line[5:])
        except ValueError:
            return None
        action, ident = event.get("action"), event.get("id")
        if action == "start":
            self.kinds[ident] = event.get("type")
            if event.get("type") == 105:  # one derivation
                fields = event.get("fields") or [""]
                name = re.sub(r"^/nix/store/[^-]+-|\.drv$", "", str(fields[0]))
                self.names[ident] = name
                return f"building {name}"
        elif action == "stop":
            self.names.pop(ident, None)
        elif action == "result":
            fields = event.get("fields") or []
            if event.get("type") == 105 and len(fields) >= 2 and self.kinds.get(ident) in (self.COPIES, self.BUILDS):
                self.counts[ident] = (self.kinds[ident], fields[0], fields[1])
            elif event.get("type") == 101 and fields:
                return "  " + str(fields[0])
        elif action == "msg" and event.get("level", 9) <= 1:
            return re.sub(r"\x1b\[[0-9;]*m", "", str(event.get("msg", "")))
        return None

    def state(self):
        totals = {self.BUILDS: [0, 0], self.COPIES: [0, 0]}
        for kind, done, expected in self.counts.values():
            totals[kind][0] += done
            totals[kind][1] += expected
        built, copied = totals[self.BUILDS], totals[self.COPIES]
        whole = built[1] + copied[1]
        parts = []
        if copied[1]:
            parts.append(f"{copied[0]} of {copied[1]} downloaded")
        if built[1]:
            parts.append(f"{built[0]} of {built[1]} built")
        return (built[0] + copied[0]) / whole if whole else None, ", ".join(parts)


@dataclass
class Job:
    id: int
    action: str
    title: str
    lane: str
    admin: bool
    started: float
    state: str = "running"  # running, done, warning, failed, stopped
    summary: str = ""
    progress: float | None = None
    step: str = ""
    ended: float | None = None
    log: deque = field(default_factory=lambda: deque(maxlen=4000))
    process: object = None

    def public(self, log=False):
        row = {
            k: getattr(self, k)
            for k in ("id", "action", "title", "state", "summary", "progress", "step", "started", "ended", "admin")
        }
        row["stoppable"] = self.state == "running" and not self.admin and self.process is not None
        if log:
            row["log"] = list(self.log)
        return row


class Refused(Exception):
    """The request made no sense; the message is for the person using the app."""


class Failed(Exception):
    pass


class Jobs:
    def __init__(self, history, publish, changed):
        self.history = history
        self.publish = publish  # publish(event, data)
        self.changed = changed  # called after a job that may have changed the system
        self.running = {}
        self.recent = deque(maxlen=20)
        self.tasks = set()
        self.candidate = self._load_candidate()

    # ── candidate: the last successful build, waiting to be applied ──────────
    @property
    def _candidate_file(self):
        return paths.data_dir() / "candidate.json"

    def _load_candidate(self):
        try:
            data = json.loads(self._candidate_file.read_text())
        except (OSError, ValueError):
            return None
        return data if os.path.exists(data.get("path", "")) else None

    def _save_candidate(self, data):
        self.candidate = data
        if data is None:
            self._candidate_file.unlink(missing_ok=True)
            (paths.data_dir() / "candidate").unlink(missing_ok=True)  # let cleanup free it
        else:
            self._candidate_file.write_text(json.dumps(data))
        self.publish("candidate", self.current_candidate())

    def current_candidate(self):
        if self.candidate and self.candidate["path"] == nixos.resolve("/run/current-system"):
            if self.candidate["path"] == nixos.resolve(nixos.PROFILES / "system"):
                return None  # already applied
        return self.candidate

    # ── running ──────────────────────────────────────────────────────────────
    def start(self, name, params=None, typed=""):
        action = ACTIONS.get(name)
        params = params or {}
        if action is None:
            raise Refused("Unknown action.")
        if set(params) != set(action.params) or not all(isinstance(v, (str, int, bool)) for v in params.values()):
            raise Refused("That action was called with the wrong details.")
        if action.typed and typed != action.typed:
            raise Refused(f"Type “{action.typed}” to confirm.")
        busy = next((j for j in self.running.values() if j.lane == action.lane and action.lane != "misc"), None)
        if busy:
            raise Refused(f"“{busy.title}” is still running. Wait for it to finish.")
        if action.admin and not paths.helper():
            raise Refused("Admin actions need the installed app. This copy runs from its source folder.")
        steps = getattr(self, "do_" + name.replace("-", "_"))
        ident = self.history.job_started(name, action.title)
        job = Job(ident, name, action.title, action.lane, action.admin, time.time())
        self.running[ident] = job
        self.publish("job", job.public())
        task = asyncio.get_running_loop().create_task(self._drive(job, steps, params))
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)
        return ident

    async def _drive(self, job, steps, params):
        try:
            job.summary = await steps(job, **params) or "Done."
            if job.state == "running":
                job.state = "done"
        except (Failed, Refused, ValueError, RuntimeError, OSError) as error:
            if job.state != "stopped":
                job.state = "failed"
            job.summary = str(error) or "It failed without saying why."
        except asyncio.CancelledError:
            job.state, job.summary = "stopped", "The engine was shutting down."
            raise
        finally:
            job.ended, job.process = time.time(), None
            self.running.pop(job.id, None)
            self.recent.appendleft(job)
            self.history.job_ended(job.id, job.state, job.summary)
            self.publish("job", job.public())
        self.changed(job)

    def stop(self, ident):
        job = self.running.get(ident)
        if not job or job.admin or not job.process:
            raise Refused("That cannot be stopped safely.")
        job.state, job.summary = "stopped", "Stopped by you."
        try:
            os.killpg(job.process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass

    def find(self, ident):
        return self.running.get(ident) or next((j for j in self.recent if j.id == ident), None)

    def say(self, job, line):
        line = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", line).rstrip()
        if line:
            job.log.append(line)
            self.publish("log", {"id": job.id, "line": line})

    async def run(self, job, *argv, ok=(0,), nix=None, keep=False, cwd=None):
        """Run one fixed command, streaming its output into the job."""
        process = await asyncio.create_subprocess_exec(
            *map(str, argv),
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT if not keep else asyncio.subprocess.PIPE,
            start_new_session=True,
            limit=1 << 22,
            cwd=cwd,
            env=ENV,
        )
        job.process = process
        self.publish("job", job.public())
        kept = []

        async def follow(stream, collect):
            shown = 0.0
            while True:
                try:
                    raw = await stream.readline()
                except ValueError:  # one absurdly long line
                    continue
                if not raw:
                    return
                line = raw.decode(errors="replace").rstrip("\n").rpartition("\r")[2]
                if collect:
                    kept.append(line)
                    continue
                if nix is not None:
                    line = nix.feed(line)
                    if time.monotonic() - shown > 0.25:
                        shown = time.monotonic()
                        progress, step = nix.state()
                        if (progress, step) != (job.progress, job.step):
                            job.progress, job.step = progress, step
                            self.publish("job", job.public())
                if line is not None:
                    self.say(job, line)

        streams = [follow(process.stdout, keep)]
        if keep:
            streams.append(follow(process.stderr, False))
        await asyncio.gather(*streams)
        code = await process.wait()
        job.process = None
        if job.state == "stopped":
            raise Failed(job.summary)
        if code not in ok:
            raise Failed(self._reason(job, code))
        return code, "\n".join(kept)

    @staticmethod
    def _reason(job, code):
        lines = [x.strip() for x in job.log]
        for line in reversed(lines):
            if re.match(r"(error|fatal|Fatal)\b:?", line) and len(line) > 8:
                return line[:300]
        return (lines[-1][:300] if lines else "") or f"It stopped with code {code}."

    async def admin(self, job, *verb, also_ok=()):
        """Run a helper verb. `also_ok` adds exit codes that are fine besides 0."""
        job.step = "Waiting for your password"
        self.publish("job", job.public())
        try:
            code, _ = await self.run(job, PKEXEC, "--disable-internal-agent", paths.helper(), *verb, ok=(0, 126, 127, *also_ok))
        finally:
            job.step = ""
        if code in (126, 127):
            raise Failed("Not allowed, or the password prompt was closed. Nothing was changed.")
        return code

    # ── actions ──────────────────────────────────────────────────────────────
    async def do_build(self, job):
        flake, host = paths.flake_dir(), paths.host_name()
        # Flakes only see files git knows about. Listing a new file is enough;
        # unlike `git add` this leaves what you staged alone.
        await self.run(job, "git", "-C", flake, "add", "--intent-to-add", "--all")
        progress = NixProgress()
        _, out = await self.run(
            job, "nix", "build", "--no-link", "--print-out-paths", "--log-format", "internal-json",
            f"{flake}#nixosConfigurations.{host}.config.system.build.toplevel", nix=progress, keep=True,
        )  # fmt: skip
        path = out.strip().splitlines()[-1] if out.strip() else ""
        if not nixos.SYSTEM.fullmatch(path):
            raise Failed("Nix finished but did not name a system.")
        current = nixos.resolve("/run/current-system")
        if path == current:
            self._save_candidate(None)
            return "Nothing to apply. This is exactly the system you are running."
        job.progress, job.step = None, "Comparing with the running system"
        self.publish("job", job.public())
        changes = await asyncio.to_thread(nixos.compare, current, path)
        # A root keeps the build from being garbage collected before it is applied.
        await self.run(job, "nix-store", "--realise", path, "--add-root", paths.data_dir() / "candidate", "--indirect")
        self._save_candidate({"path": path, "built": time.time(), "against": current, "changes": changes})
        count = sum(len(changes[k]) for k in ("changed", "added", "removed"))
        return f"Built. {count} package{'s' * (count != 1)} would change." if count else "Built. Only settings would change."

    async def _activate(self, job, mode):
        candidate = self.current_candidate()
        if not candidate:
            raise Refused("There is no build waiting. Build first.")
        try:
            code = await self.admin(job, "activate", mode, candidate["path"], also_ok=(4,))
        except Failed as error:
            # The boot default is set before the switch, so a switch that dies
            # halfway leaves the new system waiting for the next start.
            if mode != "test" and nixos.resolve(nixos.PROFILES / "system") == candidate["path"]:
                raise Failed(f"{error} The new system is already the boot default, so the next start uses it.") from error
            raise
        live = nixos.resolve("/run/current-system") == candidate["path"]
        if mode != "boot" and not live:
            raise Failed("The switch did not finish. You are still running the old system.")
        if mode != "test":
            self._save_candidate(None)
        if code == 4:
            # switch-to-configuration: the system IS active, but some unit complained.
            job.state = "warning"
            problems = [x for x in job.log if re.match(r"(warning|Failed|the following units failed)", x)]
            return "Applied, with a warning: " + (problems[-1] if problems else "one service did not start.")
        return {
            "switch": "Applied. This is now your system.",
            "test": "Running until the next restart.",
            "boot": "It will start at the next boot.",
        }[mode]

    async def do_apply(self, job):
        return await self._activate(job, "switch")

    async def do_try(self, job):
        return await self._activate(job, "test")

    async def do_boot(self, job):
        return await self._activate(job, "boot")

    async def do_generation(self, job, number):
        if not re.fullmatch(r"\d{1,6}", str(number)):
            raise Refused("That is not a generation number.")
        code = await self.admin(job, "generation", str(number), also_ok=(4,))
        self._save_candidate(None)
        if code == 4:
            job.state = "warning"
            return f"Generation {number} is running, but one service complained."
        return f"Generation {number} is running and is the boot default."

    async def do_delete_generation(self, job, number):
        if not re.fullmatch(r"\d{1,6}", str(number)):
            raise Refused("That is not a generation number.")
        row = next((g for g in nixos.generations() if g["number"] == int(number)), None)
        if not row:
            raise Refused(f"Generation {number} is already gone.")
        if row["current"] or row["default"]:
            raise Refused("The running system and the one that starts next cannot be deleted.")
        await self.admin(job, "delete-generation", str(int(number)))
        return f"Generation {number} is gone. The next cleanup frees its space."

    async def do_update(self, job):
        flake = paths.flake_dir()
        lock = flake / "flake.lock"
        before = {r["name"]: r for r in nixos.lock_info()}
        saved = lock.read_bytes()
        await self.run(job, "nix", "flake", "update", "--flake", flake)
        if lock.read_bytes() == saved:
            return "Already the newest. Nothing changed."
        (paths.data_dir() / "flake.lock.before-update").write_bytes(saved)
        moved = [r["name"] for r in nixos.lock_info() if r["rev"] != before.get(r["name"], {}).get("rev")]
        return f"Updated {', '.join(moved)}. Now build to see what changes."

    async def do_undo_update(self, job):
        saved = paths.data_dir() / "flake.lock.before-update"
        if not saved.exists():
            raise Refused("There is no update to undo.")
        lock = paths.flake_dir() / "flake.lock"
        temporary = lock.with_name("flake.lock.empyrean-new")
        temporary.write_bytes(saved.read_bytes())
        temporary.replace(lock)
        saved.unlink()
        return "flake.lock is back to how it was before the update."

    async def do_save_config(self, job, edits):
        rows = blueprint.edits_from(edits)
        job.step = "Checking the whole config"
        self.publish("job", job.public())
        loop = asyncio.get_running_loop()
        result = await asyncio.to_thread(blueprint.save, rows, lambda line: loop.call_soon_threadsafe(self.say, job, line))
        if not result["files"]:
            return "Your files already said that."
        for file in result["files"]:
            self.say(job, f"saved: {file}")
        for other in result["side_effects"]:
            self.say(job, f"also changes: {other}")
        count = len(result["side_effects"])
        extra = f" {count} other setting{'s follow' if count > 1 else ' follows'} from it." if count else ""
        return f"Saved.{extra} Build and apply to use it."

    async def do_undo_save(self, job):
        done = await asyncio.to_thread(blueprint.undo)
        return f"Put back {', '.join(done)}."

    async def do_commit(self, job, message):
        message = str(message).strip()
        if not message:
            raise Refused("Write a short message that says what changed.")
        flake = paths.flake_dir()
        await self.run(job, "git", "-C", flake, "add", "--all")
        await self.run(job, "git", "-C", flake, "commit", "-m", message)
        return "Committed."

    async def do_push(self, job):
        await self.run(job, "git", "-C", paths.flake_dir(), "push")
        return "Pushed to GitHub."

    async def do_clean(self, job):
        before = len(nixos.generations())
        await self.admin(job, "service", "nix-gc.service")
        return f"Done. {before} generations before, {len(nixos.generations())} now."

    async def do_emergency_clean(self, job):
        await self.admin(job, "emergency-clean")
        return "Only the running system is left."

    async def do_optimise(self, job):
        await self.run(job, "nix", "store", "optimise")
        return "The store is deduplicated."

    async def do_reset_failed(self, job):
        await self.admin(job, "reset-failed")
        await self.run(job, "systemctl", "--user", "reset-failed")
        return "Cleared."

    async def do_scrub(self, job):
        await self.admin(job, "service", "btrfs-scrub@-.service")
        errors = sum(int(n) for n in re.findall(r"_errs (\d+)", "".join(
            f.read_text() for f in nixos.Path("/sys/fs/btrfs").glob("*/devinfo/*/error_stats"))))  # fmt: skip
        return "Finished. No errors found." if not errors else f"Finished. btrfs counts {errors} errors."

    async def do_scan(self, job):
        job.step = "Measuring your home folder"
        self.publish("job", job.public())
        result = await asyncio.to_thread(storage.scan)
        return f"Measured {len(result['sizes'])} folders over 50 MB."

    async def do_trash(self, job, path):
        real = storage.check_trashable(path)
        await self.run(job, "gio", "trash", "--", real)
        return f"{os.path.basename(real)} is in the Trash."

    async def do_empty_trash(self, job):
        freed = storage.trash_info()["size"]
        await self.run(job, "gio", "trash", "--empty")
        return f"Freed {freed / 1024**3:.1f} GiB."

    async def do_clear_cache(self, job, id):
        freed = await asyncio.to_thread(storage.clear_cache, id)
        return f"Freed {freed / 1024**2:.0f} MiB."

    async def do_backup_run(self, job):
        await self.run(job, self._backup_tool(), "run")
        return "Saved, and copied to Proton Drive."

    async def do_backup_test(self, job):
        await self.run(job, self._backup_tool(), "test")
        return "The copy on Proton Drive can be restored."

    @staticmethod
    def _backup_tool():
        tool = shutil.which("empyrean-backup")
        if not tool:
            raise Refused("The backup tool is not installed yet. Build and apply your config first.")
        return tool

    async def _terminal(self, job, *argv):
        """Things that need typing run in a real terminal, never in this app."""
        kitty = shutil.which("kitty")
        if not kitty:
            raise Failed("kitty was not found.")
        await self.run(job, "systemd-run", "--user", "--collect", "--quiet", "--", kitty, "--hold", *argv)
        return "Opened in a terminal."

    async def do_backup_setup(self, job):
        return await self._terminal(job, self._backup_tool(), "setup")

    async def do_backup_login(self, job):
        self._backup_tool()
        return await self._terminal(job, "proton-drive", "auth", "login")

    async def do_claude_login(self, job):
        return await self._terminal(job, "claude", "auth", "login")

    async def do_manage(self, job):
        return await self._terminal(job, "bash", str(paths.flake_dir() / "nix-manage.sh"))

    async def do_reset_sandbox(self, job):
        return await self._terminal(job, "/run/wrappers/bin/sudo", "reset-sandbox")
