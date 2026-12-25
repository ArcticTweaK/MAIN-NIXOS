"""Start the window, the tray icon and the single-instance guard."""

import json
import os
import re
import shutil
import sys
from pathlib import Path

from PySide6.QtCore import Property, QObject, QProcess, QProcessEnvironment, QUrl, Signal, Slot
from PySide6.QtGui import QAction, QColor, QDesktopServices, QFontDatabase, QIcon, QPainter, QPixmap
from PySide6.QtNetwork import QLocalServer, QLocalSocket, QNetworkAccessManager, QNetworkRequest
from PySide6.QtQml import QQmlApplicationEngine, QQmlNetworkAccessManagerFactory, qmlRegisterType
from PySide6.QtQuick import QQuickImageProvider, QQuickWindow
from PySide6.QtQuickControls2 import QQuickStyle
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon

from .. import APP_ID, APP_NAME, paths
from .client import Engine
from .graph import Graph
from .nixcolors import NixColors
from .pages import all_pages

QML = Path(__file__).parent.parent / "qml"
AUTOSTART = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "autostart" / f"{APP_ID}.desktop"


class Offline(QNetworkAccessManager):
    """Pages get no network at all. What this app knows about you stays here."""

    def createRequest(self, operation, request, outgoing=None):
        if request.url().scheme() not in ("file", "qrc", "data"):
            request = QNetworkRequest(QUrl("file:///nonexistent"))
        return super().createRequest(operation, request, outgoing)


class OfflineFactory(QQmlNetworkAccessManagerFactory):
    def create(self, parent):
        return Offline(parent)


class ThemeIcons(QQuickImageProvider):
    """image://theme/<icon name>: the icons your apps already have."""

    def __init__(self):
        super().__init__(QQuickImageProvider.ImageType.Pixmap)

    def requestPixmap(self, name, size, requested):
        edge = requested.width() if requested.width() > 0 else 32
        icon = app_icon() if name == APP_ID else QIcon(name) if name.startswith("/") else QIcon.fromTheme(name)
        if icon.isNull():
            icon = QIcon.fromTheme("application-x-executable")
        pixmap = icon.pixmap(edge, edge)
        if pixmap.isNull():
            pixmap = QPixmap(edge, edge)
            pixmap.fill(QColor(0, 0, 0, 0))
        return pixmap


class Prefs(QObject):
    """A handful of settings in ~/.config/empyrean-control/settings.json."""

    changed = Signal()
    pagesChanged = Signal()
    DEFAULTS = {"tray": True, "motion": True, "plugins": [], "page": "home", "steps": []}

    def __init__(self, parent=None):
        super().__init__(parent)
        self.file = paths.user_plugins().parent / "settings.json"
        try:
            stored = json.loads(self.file.read_text())
        except (OSError, ValueError):
            stored = {}
        self.data = {**self.DEFAULTS, **{k: v for k, v in stored.items() if k in self.DEFAULTS}}
        self._pages, self._plugins = all_pages(self.data["plugins"])

    def put(self, key, value):
        if self.data[key] == value:
            return
        self.data[key] = value
        self.file.parent.mkdir(parents=True, exist_ok=True)
        temporary = self.file.with_suffix(".new")
        temporary.write_text(json.dumps(self.data, indent=2))
        temporary.replace(self.file)
        self.changed.emit()

    tray = Property(bool, lambda s: s.data["tray"], lambda s, v: s.put("tray", v), notify=changed)
    motion = Property(bool, lambda s: s.data["motion"], lambda s, v: s.put("motion", v), notify=changed)
    page = Property(str, lambda s: s.data["page"], lambda s, v: s.put("page", v), notify=changed)
    steps = Property("QVariant", lambda s: s.data["steps"], notify=changed)
    pages = Property("QVariant", lambda s: s._pages, notify=pagesChanged)
    plugins = Property("QVariant", lambda s: s._plugins, notify=pagesChanged)
    pluginFolder = Property(str, lambda s: str(paths.user_plugins()), constant=True)

    @Slot(str, bool)
    def markStep(self, ident, on):
        """Tick a step of the EMPYREAN path."""
        rest = [s for s in self.data["steps"] if s != ident]
        self.put("steps", [*rest, ident] if on else rest)

    @Slot(str, bool)
    def enablePlugin(self, ident, on):
        rest = [p for p in self.data["plugins"] if p != ident]
        self.put("plugins", [*rest, ident] if on else rest)
        self.rescan()

    @Slot()
    def rescan(self):
        self._pages, self._plugins = all_pages(self.data["plugins"])
        self.pagesChanged.emit()

    @Slot(result=bool)
    def autostart(self):
        return AUTOSTART.exists()

    @Slot(bool)
    def setAutostart(self, on):
        if on:
            AUTOSTART.parent.mkdir(parents=True, exist_ok=True)
            AUTOSTART.write_text(
                f"[Desktop Entry]\nType=Application\nName={APP_NAME}\nExec=empyrean-control --hidden\nIcon={APP_ID}\n"
            )
        else:
            AUTOSTART.unlink(missing_ok=True)


class Desk(QObject):
    """The few things the window itself may ask of the desktop."""

    @Slot(str, result=bool)
    def launch(self, ident):
        """Start an installed app by its .desktop name. Not a way to run commands."""
        if not re.fullmatch(r"[A-Za-z0-9._-]+", ident):
            return False
        tool = shutil.which("kstart")
        return bool(tool) and QProcess.startDetached(tool, ["--application", ident])[0]

    @Slot(str, result=bool)
    def hasIcon(self, name):
        return not QIcon.fromTheme(name).isNull()

    @Slot(str, result=bool)
    def openFolder(self, path):
        folder = Path(path)
        folder = folder if folder.is_dir() else folder.parent
        return QDesktopServices.openUrl(QUrl.fromLocalFile(str(folder)))

    @Slot(str, result=bool)
    def openLink(self, link):
        """A web address goes to the browser, a file of yours to the editor. Anything else does nothing."""
        url = QUrl(link)
        if url.scheme() in ("http", "https"):
            return QDesktopServices.openUrl(url)
        return url.scheme() in ("", "file") and self.edit(url.path())

    @Slot(str, result=bool)
    def edit(self, path):
        """Open a file or folder of the config or the EMPYREAN project in VS Code."""
        path, _, line = re.sub(r":(\d+)$", r"\0\1", path).partition("\0")
        if not path:
            return False
        file = (paths.flake_dir() / Path(path).expanduser()).resolve()
        homes = [paths.flake_dir().resolve(), paths.project_dir().resolve()]
        code = shutil.which("code")
        if not code or not file.exists() or not any(file.is_relative_to(home) for home in homes):
            return False
        return QProcess.startDetached(code, ["--goto", f"{file}:{line}"] if line else [str(file)])[0]

    @Slot(result=bool)
    def startEngine(self):
        return QProcess.startDetached("systemctl", ["--user", "start", "empyrean-control-engine.service"])[0]

    @Slot(bool)
    def reopen(self, hidden):
        """Quit, and let main() start the installed version in this one's place."""
        app = QApplication.instance()
        app._reopen = ["--hidden"] if hidden else []
        app.quit()

    @Slot(result=bool)
    def assistant(self):
        """The local AI that already lives in ~/EMPYREAN."""
        run = Path.home() / "EMPYREAN/empyrean-ai/run"
        if not run.exists():
            return False
        # It brings its own Qt. Plugins of this app's Qt, a different version, crash it.
        env = QProcessEnvironment.systemEnvironment()
        env.remove("QT_PLUGIN_PATH")
        start = QProcess()
        start.setProgram(str(run))
        start.setWorkingDirectory(str(run.parent))
        start.setProcessEnvironment(env)
        return start.startDetached()[0]

    @Slot(result=bool)
    def hasAssistant(self):
        return (Path.home() / "EMPYREAN/empyrean-ai/run").exists()

    @Slot(str)
    def copy(self, text):
        QApplication.clipboard().setText(text)


def app_icon():
    icon = QIcon.fromTheme(APP_ID)
    if icon.isNull():
        icon = QIcon(str(Path(__file__).parent.parent / "data" / f"{APP_ID}.svg"))
    return icon


class Tray(QObject):
    COLORS = {"bad": "#ff5c7c", "warn": "#fdbc4b"}

    def __init__(self, app, engine, show):
        super().__init__(app)
        self.engine, self.state = engine, None
        self.base = app_icon()
        self.icon = QSystemTrayIcon(self.base, app)
        self.menu = QMenu()
        for text, slot in (("Open", show), ("Quit", app.quit)):
            action = QAction(text, self.menu)
            action.triggered.connect(slot)
            self.menu.addAction(action)
        self.icon.setContextMenu(self.menu)
        self.icon.activated.connect(
            lambda reason: show() if reason == QSystemTrayIcon.ActivationReason.Trigger else None
        )
        engine.healthChanged.connect(self.refresh)
        self.refresh()

    def refresh(self):
        rows = self.engine._health
        worst = next((s for s in ("bad", "warn") if any(r["state"] == s for r in rows)), "ok")
        count = sum(r["state"] in ("bad", "warn") for r in rows)
        self.icon.setToolTip(
            f"{APP_NAME}\n" + (f"{count} thing{'s need' if count != 1 else ' needs'} you" if count else "All is well")
        )
        if worst == self.state:
            return
        self.state = worst
        pixmap = self.base.pixmap(64, 64)
        if worst in self.COLORS and not pixmap.isNull():
            painter = QPainter(pixmap)
            painter.setRenderHint(QPainter.RenderHint.Antialiasing)
            painter.setBrush(QColor(self.COLORS[worst]))
            painter.setPen(QColor("#101013"))
            edge = pixmap.width()
            painter.drawEllipse(int(edge * 0.58), int(edge * 0.58), int(edge * 0.4), int(edge * 0.4))
            painter.end()
        self.icon.setIcon(QIcon(pixmap))


def build(app):
    """Everything except the event loop; the tests use this too."""
    QFontDatabase.addApplicationFont(str(QML / "Empyrean/lucide-subset.ttf"))
    qmlRegisterType(Graph, "EmpyreanNative", 1, 0, "Graph")
    qmlRegisterType(NixColors, "EmpyreanNative", 1, 0, "NixColors")
    engine, prefs, desk = Engine(app), Prefs(app), Desk(app)
    qml = QQmlApplicationEngine(app)
    factory = OfflineFactory()
    qml.setNetworkAccessManagerFactory(factory)
    qml.addImageProvider("theme", ThemeIcons())
    qml.addImportPath(str(QML))
    for name, thing in (("Engine", engine), ("Prefs", prefs), ("Desk", desk)):
        qml.rootContext().setContextProperty(name, thing)
    warnings = []
    qml.warnings.connect(lambda rows: warnings.extend(w.toString() for w in rows))
    qml.load(QUrl.fromLocalFile(str(QML / "Main.qml")))
    if not qml.rootObjects():
        raise SystemExit("The window could not be loaded:\n" + "\n".join(warnings))
    app._keep = (engine, prefs, desk, qml, factory)
    return qml.rootObjects()[0], engine, prefs, warnings


def main(hidden=False):
    app = QApplication(sys.argv[:1])
    app.setApplicationName(APP_NAME)
    app.setDesktopFileName(APP_ID)
    app.setWindowIcon(app_icon())
    app.setQuitOnLastWindowClosed(False)
    QQuickStyle.setStyle("Basic")

    # One window. A second start only brings the first one forward.
    door = str(paths.runtime_dir() / "window.sock")
    knock = QLocalSocket()
    knock.connectToServer(door)
    if knock.waitForConnected(300):
        knock.write(b"hidden" if hidden else b"show")
        knock.waitForBytesWritten(300)
        return 0
    QLocalServer.removeServer(door)
    server = QLocalServer(app)
    server.setSocketOptions(QLocalServer.SocketOption.UserAccessOption)
    server.listen(door)

    window, engine, prefs, _ = build(app)
    if isinstance(window, QQuickWindow):
        # Give the graphics memory back while hidden in the tray.
        window.setPersistentGraphics(False)
        window.setPersistentSceneGraph(False)

    def show():
        window.show()
        window.raise_()
        window.requestActivate()

    def visitor():
        guest = server.nextPendingConnection()
        guest.readyRead.connect(lambda: show() if bytes(guest.readAll()) == b"show" else None)
        guest.disconnected.connect(guest.deleteLater)

    server.newConnection.connect(visitor)
    has_tray = QSystemTrayIcon.isSystemTrayAvailable()
    tray = Tray(app, engine, show) if has_tray else None

    def follow_prefs():
        if tray:
            tray.icon.setVisible(prefs.data["tray"])

    follow_prefs()
    prefs.changed.connect(follow_prefs)

    def visibility(visible):
        engine.watch(visible)
        if not visible and not (tray and prefs.data["tray"]):
            app.quit()

    window.visibleChanged.connect(visibility)
    if hidden and tray and prefs.data["tray"]:
        engine.watch(False)
    else:
        show()
    code = app.exec()
    again, installed = getattr(app, "_reopen", None), paths.installed_build()
    if again is not None and installed:
        server.close()  # or the new window would only knock on this one's door
        program = installed + "/bin/empyrean-control"
        os.execv(program, [program, *again])
    return code


__all__ = ["main", "build"]
