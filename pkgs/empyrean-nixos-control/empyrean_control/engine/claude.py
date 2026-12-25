"""Talks to Claude through the Claude Code program that is already installed and signed in.

One `claude` process per open chat, JSON lines both ways. Claude Code does the
work and keeps its own rules: whatever it would ask about in a terminal arrives
here as a question and waits for your answer. This app holds no key.

What is different from a terminal is what Claude is told at the start (`BRIEF`)
and `empyrean-control look`, which lets it read what this app knows.
"""

import asyncio
import contextlib
import json
import logging
import os
import re
import shutil
import signal
import time
from pathlib import Path

from .. import paths
from .jobs import Refused
from .shell import ENV

log = logging.getLogger("claude")
MODES = {"manual", "acceptEdits", "auto"}
# Exact names on purpose. "opus" means whatever the installed Claude Code thinks is
# newest: on 2026-12-25 that was still Opus 5.5. It adds the others it knows (`learn`).
MODELS = {
    "claude-opus-5-6": "Hard work and everyday tasks",
    "claude-sonnet-5-6": "Quicker, lighter on your limits",
    "claude-haiku-5-5": "Fastest, for quick answers",
    "claude-fable-5-2": "The toughest work. Can need paid usage credits",
}
EFFORTS = {"", "low", "medium", "high"}
IDLE = 15 * 60  # seconds before an unused process is closed; the chat itself stays
KEEP = 60  # chats remembered here
SHOWN = 4000  # characters of a tool's output kept for display
ASKED = 60000  # characters of a request shown before you allow it

BRIEF = """You are talking inside Empyrean Control Center, the user's own desktop app for this computer. \
Your replies show in its Claude page as Markdown. There is no terminal here: the user sees your text, \
a line per tool call, and a card when something needs permission.

What this place revolves around:
- This computer: NixOS, host "{host}". The config is the flake in {flake} (your working folder). \
{flake}/EMPYREAN.md is its full handbook; search it instead of reading it whole.
- This app: source in {flake}/pkgs/empyrean-nixos-control, design in its README.md. \
Pages: {pages}.
- The EMPYREAN project in {project}: the user's study system and life structure, HTML pages with a shared theme. \
Read {project}/CLAUDE.md before answering about it or changing it, and follow its rules. \
The app serves it at {site} and open pages reload when a file is saved.

Live facts come from the app itself. Run `empyrean-control look TOPIC` with one of: {topics}. \
It only reads and needs no permission. Use it instead of guessing about the machine.

Rules here:
- Never activate a system (no nixos-rebuild switch/boot/test) and do not use sudo; it cannot ask for a password here. \
After changing the config, say what changed and that the user can press "Build my config" under the chat, then Apply on the System page.
- Do not run a formatter over the config repository.
- Commit or push only when asked. Never print secrets or decrypted sops files.
- Ask questions in plain text and end the turn; there is no question dialog.
- The user is not a programmer by trade. Lead with the answer, keep it short and plain."""


def model_name(ident):
    """claude-opus-5-6 -> Opus 5.6"""
    found = re.fullmatch(r"claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?(?:\[\w+\])?", ident)
    return found[1].title() + " " + ".".join(filter(None, found.groups()[1:])) if found else ident


def clip(text, limit=SHOWN):
    text = str(text)
    return text if len(text) <= limit else text[:limit] + f"\n… {len(text) - limit} more characters"


def short(path):
    for folder, name in ((paths.flake_dir(), ""), (paths.project_dir(), "EMPYREAN/")):
        with contextlib.suppress(ValueError):
            return name + str(Path(path).relative_to(folder))
    return str(path).replace(str(Path.home()), "~", 1)


def describe(tool, given):
    """(what it does, in words; the detail worth reading) for one tool call."""
    get = lambda key: str(given.get(key) or "")  # noqa: E731
    match tool:
        case "Bash":
            return get("description") or "Run a command", get("command")
        case "Read":
            return "Read " + short(get("file_path")), ""
        case "Edit":
            lines = [f"- {line}" for line in get("old_string").splitlines()]
            lines += [f"+ {line}" for line in get("new_string").splitlines()]
            every = "Every place this occurs:\n" if given.get("replace_all") else ""
            return "Edit " + short(get("file_path")), every + "\n".join(lines)
        case "Write":
            return "Write " + short(get("file_path")), get("content")
        case "WebSearch":
            return "Search the web", get("query")
        case "WebFetch":
            return "Open a web page", get("url")
        case "Task" | "Agent":
            return "Hand a part to a helper: " + get("description"), get("prompt")
        case _:
            return tool.replace("mcp__", "").replace("__", ": "), json.dumps(given, indent=2, ensure_ascii=False) if given else ""


def result_text(content):
    if isinstance(content, list):
        content = "\n".join(str(c.get("text", "[picture]")) for c in content if isinstance(c, dict))
    return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", str(content or "")).strip()


class Chat:
    def __init__(self, publish, changed, notify=lambda title, text: None, pages=(), topics=()):
        self.publish, self.changed, self.notify = publish, changed, notify
        self.pages, self.topics = pages, topics
        self.folder = paths.data_dir() / "chats"
        self.folder.mkdir(mode=0o700, exist_ok=True)
        self.process = None
        self.tasks = set()
        self.dirty = set()
        self.settings = {"mode": "manual", "model": "", "effort": ""}
        with contextlib.suppress(OSError, ValueError):
            stored = json.loads((paths.data_dir() / "claude.json").read_text())
            self.settings |= {k: v for k, v in stored.items() if k in self.settings}
        self.models, self.usual = dict(MODELS), ""
        chosen = self.settings["model"]
        if chosen and not chosen.startswith("claude-"):  # saved as "opus" before 2026-12-25
            self.settings["model"] = next((m for m in MODELS if m.startswith(f"claude-{chosen}-")), "")
        self.clear()

    def clear(self):
        self.session, self.items, self.asks = "", [], []
        self.busy, self.doing, self.signin = False, "", False
        self.touched = False  # config files changed since the last build
        self.model, self.used, self.stamp = "", time.monotonic(), 0
        self.blocks, self.stopping = {}, False

    # ── what the window sees ─────────────────────────────────────────────────
    def state(self, whole=False):
        row = {
            "installed": bool(shutil.which("claude")),
            "session": self.session,
            "busy": self.busy,
            "doing": self.doing,
            "ask": self.asks[0] if self.asks else None,
            "waiting": len(self.asks),
            "signin": self.signin,
            "touched": self.touched,
            "using": self.model,
            "models": [
                {"key": "", "text": f"Usual model ({model_name(self.usual)})" if self.usual else "Usual model", "about": "What Claude Code picks by itself"},
                *({"key": key, "text": model_name(key), "about": about} for key, about in self.models.items()),
            ],
            **self.settings,
        }
        return row | {"items": self.items} if whole else row

    def tell(self):
        self.publish("chat", self.state())

    def add(self, kind, text="", **more):
        item = {"n": len(self.items), "kind": kind, "text": text, **more}
        self.items.append(item)
        self.publish("chat-item", item)
        return item

    def soon(self, item):
        """Words arrive one by one. Send a growing item ten times a second at most."""
        if not self.dirty:
            asyncio.get_running_loop().call_later(0.1, self.flush)
        self.dirty.add(item["n"])

    def flush(self):
        for n in sorted(self.dirty):
            if n < len(self.items):
                self.publish("chat-item", self.items[n])
        self.dirty.clear()

    # ── the process ──────────────────────────────────────────────────────────
    def command(self):
        words = [
            shutil.which("claude"), "-p", "--verbose",
            "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages",
            "--permission-prompt-tool", "stdio", "--permission-mode", self.settings["mode"],
            "--add-dir", str(paths.project_dir()),
            "--allowedTools", "Bash(empyrean-control look:*)",
            # These need a dialog this app does not have.
            "--disallowedTools", "AskUserQuestion,EnterPlanMode,ExitPlanMode",
            "--strict-mcp-config",
            "--append-system-prompt", self.brief(),
        ]  # fmt: skip
        for flag in ("model", "effort"):
            if self.settings[flag]:
                words += ["--" + flag, self.settings[flag]]
        return words + (["--resume", self.session] if self.session else [])

    async def learn(self):
        """Ask Claude Code which models it knows. Sends no message, so it uses none of your limits."""
        program = shutil.which("claude")
        if not program:
            return
        ask = {"type": "control_request", "request_id": "models", "request": {"subtype": "initialize"}}
        process = None
        try:
            process = await asyncio.create_subprocess_exec(
                program, "-p", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json", "--strict-mcp-config",
                stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
                cwd=paths.flake_dir(), env=ENV, limit=1 << 26, start_new_session=True,
            )  # fmt: skip
            process.stdin.write(json.dumps(ask).encode() + b"\n")
            async with asyncio.timeout(30):
                async for line in process.stdout:
                    message = json.loads(line)
                    if message.get("type") == "control_response":
                        self.know(message["response"]["response"]["models"])
                        break
        except (OSError, ValueError, KeyError, TypeError, AttributeError, TimeoutError) as error:
            log.info("models not learned: %r", error)
        finally:
            self.kill(process)
            if process:
                await process.wait()

    def know(self, rows):
        for row in rows:
            ident = row.get("resolvedModel") or ""
            if row.get("value") == "default":
                self.usual = ident
            if ident.startswith("claude-"):
                self.models.setdefault(ident, row.get("description", "").partition(" \u00b7 ")[2])
        self.tell()

    def brief(self):
        return BRIEF.format(
            host=paths.host_name(), flake=paths.flake_dir(), project=paths.project_dir(),
            pages="; ".join(self.pages), topics=", ".join(self.topics),
            site=f"http://localhost:{paths.project_port()}/",
        )  # fmt: skip

    async def begin(self):
        if self.process and self.process.returncode is None:
            return
        if not shutil.which("claude"):
            raise Refused("Claude Code is not installed.")
        self.process = await asyncio.create_subprocess_exec(
            *self.command(), stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE, cwd=paths.flake_dir(), env=ENV, limit=1 << 26, start_new_session=True,
        )  # fmt: skip
        self.stopping = False
        self.spawn(self.listen(self.process))

    def spawn(self, coroutine):
        task = asyncio.get_running_loop().create_task(coroutine)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)

    def write(self, message):
        if self.process and self.process.returncode is None:
            self.process.stdin.write(json.dumps(message).encode() + b"\n")

    async def listen(self, process):
        complaints = asyncio.create_task(process.stderr.read())
        try:
            async for line in process.stdout:
                if process is not self.process:
                    break
                try:
                    message = json.loads(line)
                    if isinstance(message, dict):
                        self.hear(message)
                except (ValueError, KeyError, TypeError, AttributeError):
                    log.exception("message not understood")
        except ValueError:  # one line longer than the limit
            self.kill(process)
        code = await process.wait()
        trouble = (await complaints).decode(errors="replace").strip()
        if process is not self.process:
            return
        self.process = None
        if self.busy:
            self.add("error", clip(trouble, 1500) or f"Claude stopped unexpectedly (code {code}).")
            self.finish()

    @staticmethod
    def kill(process):
        if process and process.returncode is None:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(process.pid, signal.SIGTERM)

    def close(self):
        process, self.process = self.process, None
        self.kill(process)

    def rest(self):
        """Called now and then: an unused process gives its memory back."""
        if self.process and not self.busy and time.monotonic() - self.used > IDLE:
            self.close()

    # ── what Claude says ─────────────────────────────────────────────────────
    def hear(self, message):
        if message.get("parent_tool_use_id"):
            return  # a helper's own steps; its result comes back to the chat
        match message.get("type"):
            case "system" if message.get("subtype") == "init":
                self.session, self.model = message["session_id"], message.get("model", "")
                self.tell()
            case "stream_event":
                self.stream(message["event"])
            case "assistant":
                for block in message["message"]["content"]:
                    if block["type"] == "tool_use":
                        self.tool(block)
                if message.get("error") == "authentication_failed":
                    self.signin = True
            case "user":
                content = message["message"]["content"]
                for block in content if isinstance(content, list) else []:
                    if block.get("type") == "tool_result":
                        self.tool_done(block)
            case "control_request" if message["request"].get("subtype") == "can_use_tool":
                self.question(message["request_id"], message["request"])
            case "control_cancel_request":
                self.asks = [a for a in self.asks if a["id"] != message.get("request_id")]
                self.tell()
            case "result":
                self.result(message)

    def stream(self, event):
        match event.get("type"):
            case "message_start":
                self.blocks = {}
            case "content_block_start":
                kind = event["content_block"]["type"]
                self.doing = {"thinking": "Thinking", "text": "Writing"}.get(kind, "Working")
                if kind == "text":
                    self.blocks[event["index"]] = self.add("claude", event["content_block"].get("text", ""))
                self.tell()
            case "content_block_delta" if event["delta"].get("type") == "text_delta":
                item = self.blocks.get(event["index"])
                if item:
                    item["text"] += event["delta"]["text"]
                    self.soon(item)

    def tool(self, block):
        if any(i.get("tool") == block["id"] for i in self.items):
            return
        words, detail = describe(block["name"], block.get("input") or {})
        self.doing = words
        self.add("tool", words, tool=block["id"], name=block["name"], detail=clip(detail), output="", state="running")
        self.tell()

    def tool_done(self, block):
        item = next((i for i in reversed(self.items) if i.get("tool") == block["tool_use_id"]), None)
        if not item:
            return
        item["state"] = "failed" if block.get("is_error") else "done"
        item["output"] = clip(result_text(block.get("content")))
        self.publish("chat-item", item)
        if item["name"] in ("Edit", "Write", "NotebookEdit", "Bash") and not block.get("is_error"):
            self.spawn(self.look_at_config())

    async def look_at_config(self):
        """Did that change the config? Then its pages are stale and it wants a build."""
        now = await asyncio.to_thread(self.config_stamp)
        if now != self.stamp:
            self.stamp, self.touched = now, True
            self.tell()

    @staticmethod
    def config_stamp():
        newest = 0
        for folder, inside, names in os.walk(paths.flake_dir()):
            inside[:] = [d for d in inside if d not in (".git", ".direnv", "__pycache__", "node_modules", "result")]
            for name in names:
                with contextlib.suppress(OSError):
                    newest = max(newest, os.lstat(os.path.join(folder, name)).st_mtime_ns)
        return newest

    def result(self, message):
        text = str(message.get("result") or "")
        if message.get("is_error") and not self.stopping:
            if re.search(r"/login|authenticat|not logged in", text, re.I):
                self.signin = True
            last = self.items[-1] if self.items else {}
            if text and last.get("text") != text:
                self.add("error", clip(text, 1500))
            elif not text:
                self.add("error", "Claude could not finish. " + clip("; ".join(map(str, message.get("errors") or [])), 1500))
        elif not message.get("is_error"):
            self.signin = False
        self.finish()

    def finish(self):
        self.flush()
        for item in self.items:
            if item.get("state") == "running":
                item["state"] = "stopped"
                self.publish("chat-item", item)
        if self.stopping:
            self.add("note", "Stopped.")
        self.busy, self.doing, self.asks, self.stopping = False, "", [], False
        self.used = time.monotonic()
        self.save()
        self.tell()
        if self.touched:
            self.changed("claude")
        last = next((i["text"] for i in reversed(self.items) if i["kind"] in ("claude", "error")), "")
        self.notify("Claude is done", clip(" ".join(last.split()), 140))

    # ── permission ───────────────────────────────────────────────────────────
    def question(self, ident, request):
        given = request.get("input") or {}
        words, detail = describe(request["tool_name"], given)
        edits = request["tool_name"] in ("Edit", "Write", "NotebookEdit")
        # "For this chat" must end with the chat, so nothing is written to Claude's settings.
        lasting = [
            {**s, "destination": "session"}
            for s in request.get("permission_suggestions") or []
            if s.get("type") in ("addRules", "addDirectories")
            or (edits and s.get("type") == "setMode" and s.get("mode") == "acceptEdits")
        ]
        rules = [r for s in lasting if s["type"] == "addRules" for r in s.get("rules", [])]
        self.asks.append(
            {
                "id": ident,
                "tool": request["tool_name"],
                "title": words,
                "detail": clip(detail, ASKED),
                "why": str(request.get("decision_reason") or ""),
                "input": given,
                "lasting": lasting,
                "edits": edits,
                "rule": ", ".join(f"{r.get('toolName')} {r.get('ruleContent') or ''}".strip() for r in rules),
            }
        )
        self.tell()
        self.notify("Claude needs your OK", words)

    def answer(self, ident, allow, lasting=False, words=""):
        ask = next((a for a in self.asks if a["id"] == ident), None)
        if not ask:
            raise Refused("That question is no longer open.")
        self.asks.remove(ask)
        if allow:
            reply = {"behavior": "allow", "updatedInput": ask["input"]}
            if lasting and ask["lasting"]:
                reply["updatedPermissions"] = ask["lasting"]
        else:
            reply = {"behavior": "deny", "message": words or "The user said no to this. Ask before trying another way."}
        self.write({
            "type": "control_response",
            "response": {"subtype": "success", "request_id": ident, "response": reply},
        })  # fmt: skip
        self.tell()

    # ── what you do ──────────────────────────────────────────────────────────
    async def say(self, text, page=""):
        text = str(text).strip()
        if not text:
            raise Refused("There is nothing to send.")
        if self.busy:
            raise Refused("Claude is still working. Stop it first, or wait.")
        self.busy, self.doing, self.signin = True, "Starting", False
        try:
            self.stamp = await asyncio.to_thread(self.config_stamp)
            await self.begin()
        except (OSError, Refused) as error:
            self.busy = False
            raise Refused(str(error)) from None
        self.add("you", text, when=time.time())
        self.tell()
        about = f"<app>Page the user came from: {page or 'Claude'}. Now: {time.strftime('%A %Y-%m-%d %H:%M')}.</app>"
        self.write({
            "type": "user",
            "message": {"role": "user", "content": [{"type": "text", "text": about}, {"type": "text", "text": text}]},
        })  # fmt: skip
        return True

    def stop(self):
        if not self.busy or self.stopping:
            return
        self.stopping, self.asks = True, []
        self.write({"type": "control_request", "request_id": f"stop-{time.time()}", "request": {"subtype": "interrupt"}})
        self.tell()
        self.spawn(self.insist(self.process))

    async def insist(self, process):
        await asyncio.sleep(5)
        if self.busy and self.stopping and process is self.process:
            self.close()
            self.finish()

    def set(self, key, value):
        allowed = {"mode": MODES, "model": {"", *self.models}, "effort": EFFORTS}.get(key)
        if allowed is None or value not in allowed:
            raise Refused("That is not a setting.")
        if self.busy:
            raise Refused("Wait until Claude is done.")
        if self.settings[key] != value:
            self.settings[key] = value
            (paths.data_dir() / "claude.json").write_text(json.dumps(self.settings))
            self.close()  # the next message continues this chat with the new setting
        self.tell()

    # ── chats ────────────────────────────────────────────────────────────────
    def file(self, session):
        if not re.fullmatch(r"[0-9a-f-]{36}", str(session)):
            raise Refused("That chat does not exist.")
        return self.folder / f"{session}.json"

    def save(self):
        if not self.session:
            return
        title = next((i["text"] for i in self.items if i["kind"] == "you"), "Chat")
        file = self.file(self.session)
        fresh = file.with_suffix(".new")
        fresh.write_text(json.dumps({"title": " ".join(title.split())[:80], "when": time.time(), "items": self.items}))
        fresh.chmod(0o600)
        fresh.replace(file)
        for old in sorted(self.folder.glob("*.json"), key=lambda f: -f.stat().st_mtime)[KEEP:]:
            old.unlink(missing_ok=True)

    def list(self):
        rows = []
        for file in sorted(self.folder.glob("*.json"), key=lambda f: -f.stat().st_mtime):
            with contextlib.suppress(OSError, ValueError, KeyError):
                data = json.loads(file.read_text())
                rows.append({"session": file.stem, "title": data["title"], "when": data["when"]})
        return rows

    def open(self, session=""):
        """Switch to an earlier chat, or start a new one."""
        if self.busy:
            raise Refused("Claude is still working. Stop it first, or wait.")
        items = json.loads(self.file(session).read_text())["items"] if session and self.file(session).exists() else []
        self.close()
        self.clear()
        if items:
            self.session, self.items = session, items
        self.publish("chat-all", self.state(whole=True))

    def forget(self, session):
        """Removes it from this list. Claude Code's own copy stays where it keeps them."""
        file = self.file(session)
        if session == self.session:
            self.open()
        file.unlink(missing_ok=True)
        return self.list()
