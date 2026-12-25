"""The QML-facing side of the engine's socket."""

import json

from PySide6.QtCore import Property, QObject, QProcess, QTimer, Signal, Slot
from PySide6.QtNetwork import QLocalSocket

from .. import paths


class Engine(QObject):
    connectedChanged = Signal()
    liveChanged = Signal()
    appsChanged = Signal()
    healthChanged = Signal()
    candidateChanged = Signal()
    jobsChanged = Signal()
    infoChanged = Signal()
    outdatedChanged = Signal()
    chatChanged = Signal()
    chatItemChanged = Signal(int)  # one message grew or a tool finished
    chatReset = Signal()  # another chat is open now
    reply = Signal(int, "QVariant", str)
    logLine = Signal(int, str)
    jobUpdated = Signal("QVariant")
    somethingChanged = Signal(str)  # an action finished; pages reload what it touched

    def __init__(self, parent=None):
        super().__init__(parent)
        self._connected = False
        self._live, self._apps, self._health = {}, [], []
        self._health_time = 0.0
        self._candidate = None
        self._jobs = {}
        self._info = {"actions": [], "host": paths.host_name(), "version": "", "admin": False}
        self._build, self._outdated, self._renewed = "", False, set()
        self._chat, self._chat_items = {}, []
        self._next = 1
        self._hello = 0
        self._watching = True
        self._buffer = b""
        self.socket = QLocalSocket(self)
        self.socket.connected.connect(self._opened)
        self.socket.disconnected.connect(self._closed)
        self.socket.readyRead.connect(self._read)
        self.retry = QTimer(self, interval=1500)
        self.retry.timeout.connect(self._connect)
        self.retry.start()
        self._connect()

    # ── connection ───────────────────────────────────────────────────────────
    def _connect(self):
        if self.socket.state() == QLocalSocket.LocalSocketState.UnconnectedState:
            self._buffer = b""
            self.socket.connectToServer(str(paths.socket_path()))

    def _opened(self):
        self._hello = self.request("hello", {})
        self.request("watch", {"on": self._watching})

    def _closed(self):
        if self._connected:
            self._connected = False
            self.connectedChanged.emit()

    def _read(self):
        self._buffer += bytes(self.socket.readAll())
        *lines, self._buffer = self._buffer.split(b"\n")
        for line in lines:
            try:
                self._handle(json.loads(line))
            except ValueError:
                continue

    def _handle(self, message):
        event = message.get("event")
        if event is None:
            if message.get("id") == self._hello and "ok" in message:
                self._welcome(message["ok"])
            self.reply.emit(message.get("id") or 0, message.get("ok"), message.get("error") or "")
            return
        data = message.get("data")
        if event == "live":
            self._live = data
            self.liveChanged.emit()
        elif event == "apps":
            self._apps = data
            self.appsChanged.emit()
        elif event == "health":
            self._health, self._health_time = data["rows"], data["when"]
            self.healthChanged.emit()
        elif event == "candidate":
            self._candidate = data
            self.candidateChanged.emit()
        elif event == "job":
            self._jobs[data["id"]] = data
            self.jobsChanged.emit()
            self.jobUpdated.emit(data)
            if data["state"] != "running":
                QTimer.singleShot(3000, self._check_builds)  # it may have installed a new version
        elif event == "log":
            self.logLine.emit(data["id"], data["line"])
        elif event == "chat":
            finished = self._chat.get("busy") and not data["busy"]
            self._chat = data
            self.chatChanged.emit()
            if finished:
                QTimer.singleShot(1000, self._check_builds)
        elif event == "chat-item":
            n = data["n"]
            if n < len(self._chat_items):
                self._chat_items[n] = data
            elif n == len(self._chat_items):
                self._chat_items.append(data)
            self.chatItemChanged.emit(n)
        elif event == "chat-all":
            self._open_chat(data)
        elif event == "changed":
            self.somethingChanged.emit(data)

    def _open_chat(self, data):
        self._chat_items = data.pop("items", [])
        self._chat = data
        self.chatChanged.emit()
        self.chatReset.emit()

    def _welcome(self, data):
        self._info = {k: data[k] for k in ("actions", "host", "version", "admin")}
        self._live, self._apps = data["live"] or {}, data["apps"]
        self._health, self._health_time = data["health"]["rows"], data["health"]["when"]
        self._candidate = data["candidate"]
        self._jobs = {j["id"]: j for j in data["jobs"]}
        self._build = data.get("build", "")
        self._open_chat(data.get("chat") or {})
        self._connected = True
        for signal in (
            self.infoChanged, self.liveChanged, self.appsChanged, self.healthChanged,
            self.candidateChanged, self.jobsChanged, self.connectedChanged,
        ):  # fmt: skip
            signal.emit()
        self._check_builds()

    def _check_builds(self):
        """An apply installs a new app but leaves the old engine and window running."""
        mine, installed = paths.build(), paths.installed_build()
        if not mine or not installed:
            return
        if self._outdated != (mine != installed):
            self._outdated = not self._outdated
            self.outdatedChanged.emit()
        busy = self._chat.get("busy") or any(j["state"] == "running" for j in self._jobs.values())
        # Once per version, so a restart that does not help is not repeated.
        if self._connected and self._build != installed and not busy and installed not in self._renewed:
            self._renewed.add(installed)
            QProcess.startDetached("systemctl", ["--user", "restart", "empyrean-control-engine.service"])

    def watch(self, on):
        """Nobody is looking at a hidden window, so the engine can slow down."""
        self._watching = on
        if self._connected:
            self.request("watch", {"on": on})

    # ── for QML ──────────────────────────────────────────────────────────────
    @Slot(str, "QVariantMap", result=int)
    def request(self, call, args):
        ident, self._next = self._next, self._next + 1
        line = json.dumps({"id": ident, "call": call, "args": args}).encode() + b"\n"
        if self.socket.state() == QLocalSocket.LocalSocketState.ConnectedState:
            self.socket.write(line)
        else:
            QTimer.singleShot(0, lambda: self.reply.emit(ident, None, "The engine is not running."))
        return ident

    @Slot(int, result="QVariant")
    def chatItem(self, n):
        return self._chat_items[n] if 0 <= n < len(self._chat_items) else None

    @Slot(result=int)
    def chatCount(self):
        return len(self._chat_items)

    chat = Property("QVariant", lambda s: s._chat, notify=chatChanged)
    connected = Property(bool, lambda s: s._connected, notify=connectedChanged)
    live = Property("QVariant", lambda s: s._live, notify=liveChanged)
    apps = Property("QVariant", lambda s: s._apps, notify=appsChanged)
    health = Property("QVariant", lambda s: s._health, notify=healthChanged)
    healthTime = Property(float, lambda s: s._health_time, notify=healthChanged)
    candidate = Property("QVariant", lambda s: s._candidate, notify=candidateChanged)
    jobs = Property("QVariant", lambda s: sorted(s._jobs.values(), key=lambda j: -j["id"])[:20], notify=jobsChanged)
    actions = Property("QVariant", lambda s: s._info["actions"], notify=infoChanged)
    host = Property(str, lambda s: s._info["host"], notify=infoChanged)
    version = Property(str, lambda s: s._info["version"], notify=infoChanged)
    outdated = Property(bool, lambda s: s._outdated, notify=outdatedChanged)
    admin = Property(bool, lambda s: s._info["admin"], notify=infoChanged)
