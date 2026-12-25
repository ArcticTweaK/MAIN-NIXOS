#include "chooser.h"
#include "explorer.h"
#include "git.h"
#include "problems.h"
#include "server.h"
#include "smart.h"
#include "terminal.h"
#include "window.h"
#include <QAction>
#include <QElapsedTimer>
#include <QFileSystemModel>
#include <QMenuBar>
#include <QMouseEvent>
#include <QProcess>
#include <QStandardPaths>
#include <QTest>
#include <QTreeWidget>
using namespace Qt::StringLiterals;

class Tests : public QObject
{
    Q_OBJECT
    QTemporaryDir m_box;
    QList<Language> m_all;
    QString put(const QString &name, const QByteArray &text)
    {
        const auto path = QDir(m_box.path()).canonicalPath() + u'/' + name;
        QDir().mkpath(QFileInfo(path).absolutePath());
        QFile f(path);
        if (!f.open(QIODevice::WriteOnly))
            qFatal("no file");
        f.write(text);
        return path;
    }
    static bool have(const char *tool) { return !QStandardPaths::findExecutable(QLatin1String(tool)).isEmpty(); }
    static void shot(Window &w, const char *name)
    {
        const auto to = qEnvironmentVariable("GENESIS_PICTURES");
        if (!to.isEmpty())
            w.grab().save(to + u'/' + QLatin1String(name) + u".png"_s);
    }
private Q_SLOTS:
    void initTestCase()
    {
        // Own folders for settings. Not Qt's test mode: with it the engine ignores its settings.
        qputenv("XDG_CONFIG_HOME", m_box.filePath(u".config"_s).toUtf8());
        qputenv("XDG_CACHE_HOME", m_box.filePath(u".cache"_s).toUtf8());
        QCoreApplication::setApplicationName(u"genesis-tests"_s);
        Window::dress(*qApp);
        QString trouble;
        m_all = Languages::load(QString(), &trouble);
        QVERIFY2(trouble.isEmpty(), qPrintable(trouble));
        QCOMPARE(m_all.size(), 13);
    }
    void packagesDecideTheClass()
    {
        const auto v = Languages::variables(u"/p/src/a/b/Main.java"_s, u"/p"_s, u"/o"_s, u"// hi\npackage a.b;\n"_s);
        QCOMPARE(v[u"CLASS"_s], u"a.b.Main"_s);
        QCOMPARE(v[u"SRC"_s], u"/p/src"_s);
        QCOMPARE(Languages::variables(u"/p/X.java"_s, u"/p"_s, u"/o"_s, {})[u"CLASS"_s], u"X"_s);
    }
    void readsErrors_data()
    {
        QTest::addColumn<QString>("file");
        QTest::addColumn<QString>("output");
        QTest::addColumn<int>("line");
        QTest::addColumn<int>("column");
        QTest::addColumn<QString>("text");
        QTest::newRow("java") << u"A.java"_s << u"/o/live/A.java:3: error: ';' expected\n    int x = 5\n             ^\n1 error\n"_s << 2 << 13 << u"';' expected"_s;
        QTest::newRow("c#") << u"A.cs"_s << u"/p/A.cs(5,13): error CS0103: The name 'x' [/p/A.csproj]\n"_s << 4 << 12 << u"CS0103: The name 'x'"_s;
        QTest::newRow("nix") << u"a.nix"_s << u"error: syntax error, unexpected '}'\n       at /o/live/a.nix:2:5:\n"_s << 1 << 4 << u"syntax error, unexpected '}'"_s;
    }
    void readsErrors()
    {
        QFETCH(QString, file);
        QFETCH(QString, output);
        QFETCH(int, line);
        QFETCH(int, column);
        QFETCH(QString, text);
        const auto vars = Languages::variables(u"/p/"_s + file, u"/p"_s, u"/o"_s, {});
        const auto found = Languages::problems(*Languages::find(m_all, file), output, vars);
        QCOMPARE(found.size(), 1);
        QCOMPARE(found[0].file, u"/p/"_s + file);
        QCOMPARE(found[0].line, line);
        QCOMPARE(found[0].column, column);
        QCOMPARE(found[0].text, text);
    }
    void realToolsFindRealErrors_data()
    {
        QTest::addColumn<QString>("name");
        QTest::addColumn<QByteArray>("text");
        QTest::addColumn<int>("line");
        QTest::addColumn<QString>("tool");
        QTest::newRow("java") << u"Bad.java"_s << QByteArray("public class Bad {\n  int x = 5\n}\n") << 1 << u"javac"_s;
        QTest::newRow("python") << u"bad.py"_s << QByteArray("x = 1\nprint(y)\n") << 1 << u"ruff"_s;
        QTest::newRow("c++") << u"bad.cpp"_s << QByteArray("int main() {\n  return y;\n}\n") << 1 << u"g++"_s;
        QTest::newRow("luau") << u"bad.luau"_s << QByteArray("local x = 1\nlocal = 2\n") << 1 << u"luau-compile"_s;
        QTest::newRow("js") << u"bad.js"_s << QByteArray("let a = 1\nlet = = 2\n") << 1 << u"node"_s;
        QTest::newRow("shell") << u"bad.sh"_s << QByteArray("echo a\n)\n") << 1 << u"bash"_s;
        QTest::newRow("nix") << u"bad.nix"_s << QByteArray("{\n  a = ;\n}\n") << 1 << u"nix-instantiate"_s;
    }
    void realToolsFindRealErrors()
    {
        QFETCH(QString, name);
        QFETCH(QByteArray, text);
        QFETCH(int, line);
        QFETCH(QString, tool);
        if (!have(tool.toLatin1().constData()))
            QSKIP("tool not here");
        Window w;
        w.openFolder(m_box.path());
        auto f = w.openFile(put(u"it's; $(touch oops)/"_s + name, text));
        QVERIFY(f);
        QTRY_VERIFY_WITH_TIMEOUT(!f->problems->list().isEmpty(), 20000);
        QCOMPARE(f->problems->list()[0].line, line);
        QVERIFY(!QFileInfo::exists(m_box.filePath(u"oops"_s)));
        w.close();
    }
    void typingFindsAndClearsErrorsWithoutSaving()
    {
        if (!have("bash"))
            QSKIP("no bash");
        Window w;
        const auto path = put(u"live.sh"_s, "echo a\n");
        w.openFolder(m_box.path());
        auto f = w.openFile(path);
        f->document->insertText({1, 0}, u")"_s);
        QTRY_COMPARE_WITH_TIMEOUT(f->problems->list().size(), 1, 8000);
        QVERIFY(!f->problems->at(1).isEmpty());
        QFile disk(path);
        QVERIFY(disk.open(QIODevice::ReadOnly));
        QCOMPARE(disk.readAll(), QByteArray("echo a\n"));
        f->document->removeText({1, 0, 1, 1});
        QTRY_COMPARE_WITH_TIMEOUT(f->problems->list().size(), 0, 8000);
        f->document->documentSave();
        w.close();
    }
    void changesOnDiskNeverEatYourWork()
    {
        Window w;
        const auto path = put(u"both.txt"_s, "one\n");
        w.openFolder(m_box.path());
        auto f = w.openFile(path);
        QTest::qWait(300);
        put(u"both.txt"_s, "two\n");
        QTRY_VERIFY_WITH_TIMEOUT(f->document->text().startsWith(u"two"), 8000);
        f->document->insertText({0, 0}, u"mine "_s);
        QTest::qWait(300);
        put(u"both.txt"_s, "three\n");
        QTRY_VERIFY_WITH_TIMEOUT(f->conflict, 8000);
        QVERIFY(f->document->text().startsWith(u"mine two"));
        Q_EMIT qApp->applicationStateChanged(Qt::ApplicationInactive); // would save, but must not now
        QFile disk(path);
        QVERIFY(disk.open(QIODevice::ReadOnly));
        QCOMPARE(disk.readAll(), QByteArray("three\n"));
        f->document->setModified(false);
        w.close();
    }
    void leavingTheWindowSaves()
    {
        Window w;
        const auto path = put(u"auto.txt"_s, "a\n");
        w.openFolder(m_box.path());
        auto f = w.openFile(path);
        f->document->insertText({0, 0}, u"é"_s);
        Q_EMIT qApp->applicationStateChanged(Qt::ApplicationInactive);
        QVERIFY(!f->document->isModified());
        QFile disk(path);
        QVERIFY(disk.open(QIODevice::ReadOnly));
        QCOMPARE(disk.readAll(), QByteArray("éa\n"));
        w.close();
    }
    void filesComeBack()
    {
        const auto a = put(u"again/a.txt"_s, "a"), b = put(u"again/b.txt"_s, "b");
        {
            Window w;
            w.openFolder(QFileInfo(a).absolutePath());
            w.openFile(a);
            w.openFile(b);
            w.openPath(a + u":1"_s);
            w.close();
        }
        Window w;
        w.reopenLast();
        QVERIFY(w.current());
        QCOMPARE(w.current()->document->url().toLocalFile(), a);
        w.close();
    }
    void keysAreLikeVsCode()
    {
        Window w;
        w.show();
        w.openFolder(m_box.path());
        const auto path = put(u"keys.py"_s, "one = 1\ntwo = one\nthree = one\n");
        auto f = w.openFile(path);
        auto d = f->document;
        QVERIFY(QTest::qWaitForWindowExposed(&w));
        w.activateWindow();
        QTRY_VERIFY(QApplication::focusWidget());
        const auto press = [](Qt::Key k, Qt::KeyboardModifiers m) { QTest::keyClick(QApplication::focusWidget(), k, m); };
        press(Qt::Key_Slash, Qt::ControlModifier);
        QCOMPARE(d->line(0), u"# one = 1"_s);
        press(Qt::Key_Slash, Qt::ControlModifier);
        press(Qt::Key_Down, Qt::AltModifier);
        QCOMPARE(d->line(1), u"one = 1"_s);
        press(Qt::Key_Z, Qt::ControlModifier);
        QCOMPARE(d->line(0), u"one = 1"_s);
        f->view->setCursorPosition({0, 1});
        for (int i = 0; i < 3; ++i)
            press(Qt::Key_D, Qt::ControlModifier);
        QTest::keyClicks(QApplication::focusWidget(), u"uno"_s);
        QCOMPARE(d->text(), u"uno = 1\ntwo = uno\nthree = uno\n"_s);
        press(Qt::Key_S, Qt::ControlModifier);
        QVERIFY(!d->isModified());
        press(Qt::Key_B, Qt::ControlModifier);
        press(Qt::Key_B, Qt::ControlModifier);
        // no key may have two meanings: Qt would then do neither
        QHash<QKeySequence, QString> used;
        for (auto a : w.findChildren<QAction *>())
            for (const auto &k : a->shortcuts()) {
                if (k.isEmpty() || (a->shortcutContext() == Qt::WidgetShortcut))
                    continue;
                if (used.contains(k) && used[k] != a->objectName() + a->text())
                    qWarning("%s: %s and %s", qPrintable(k.toString()), qPrintable(used[k]), qPrintable(a->objectName() + a->text()));
                used[k] = a->objectName() + a->text();
            }
        w.close();
    }
    void theCaretGlidesAndScrollingEndsInPlace()
    {
        Window w;
        w.resize(1000, 700);
        w.show();
        w.openFolder(m_box.path());
        QByteArray lines;
        for (int i = 0; i < 400; ++i)
            lines += "line " + QByteArray::number(i) + "\n";
        auto f = w.openFile(put(u"long.txt"_s, lines));
        QVERIFY(QTest::qWaitForWindowExposed(&w));
        QWidget *inner = nullptr;
        for (auto c : f->view->findChildren<QWidget *>())
            if (c->inherits("KateViewInternal"))
                inner = c;
        QVERIFY(inner);
        QTest::qWait(150);
        const auto wheel = [&](int delta) {
            QWheelEvent e(QPointF(50, 50), inner->mapToGlobal(QPointF(50, 50)), {}, {0, delta}, Qt::NoButton, Qt::NoModifier, Qt::NoScrollPhase, false);
            QApplication::sendEvent(inner, &e);
        };
        const auto start = inner->grab().toImage();
        wheel(-120);
        const auto first = inner->grab().toImage();
        QCOMPARE(first, start); // it starts from what you saw, without a jump
        QTest::qWait(30);
        const auto middle = inner->grab().toImage();
        QVERIFY(middle != start);
        for (int i = 0; i < 6; ++i) { // the wheel turned fast, both ways
            wheel(i % 3 ? -120 : 240);
            QTest::qWait(7);
        }
        QTest::qWait(500);
        const auto end = inner->grab().toImage();
        QVERIFY(end != middle);
        QElapsedTimer t;
        t.start();
        for (int i = 0; i < 50; ++i)
            inner->grab();
        qInfo("painting the whole text once: %.2f ms", t.nsecsElapsed() / 50e6);
        f->view->setCursorPosition({399, 0}); // far away and straight back
        f->view->setCursorPosition(f->view->cursorPosition());
        QTest::qWait(400);
        f->document->clear(); // the old picture may not outlive the text
        QTest::qWait(50);
        f->document->setModified(false);
        w.close();
    }
    void selectionAndBlockArePaintedRight()
    {
        Window w;
        w.resize(900, 640);
        w.show();
        w.openFolder(m_box.path());
        const auto inside = [](File *f) {
            for (auto c : f->view->findChildren<QWidget *>())
                if (c->inherits("KateViewInternal"))
                    return c;
            return static_cast<QWidget *>(nullptr);
        };
        // what the window really shows after gliding, against a fresh painting of the same
        const auto same = [&](File *f, const char *name) {
            const auto part = [&] { return w.screen()->grabWindow(w.winId()).toImage().copy(QRect(inside(f)->mapTo(&w, QPoint()), inside(f)->size())); };
            QTest::qWait(250);
            const auto shown = part();
            inside(f)->update();
            QTest::qWait(60);
            shot(w, name);
            return shown == part();
        };
        auto f = w.openFile(put(u"wrap.md"_s, QByteArray("(§01, §11, §14) was a machine check, not a line-by-line re-audit of the files that are listed here have\n").repeated(9)));
        QVERIFY(QTest::qWaitForWindowExposed(&w));
        w.activateWindow();
        QTRY_VERIFY(QApplication::focusWidget());
        for (int i = 0; i < 7; ++i) {
            QTest::keyClick(QApplication::focusWidget(), i % 3 ? Qt::Key_Down : Qt::Key_End, Qt::ShiftModifier);
            QTest::qWait(25);
        }
        QVERIFY(f->view->selection());
        QVERIFY(same(f, "selection"));
        const auto count = [&](File *f, QColor color) {
            const auto image = inside(f)->grab().toImage();
            int n = 0;
            for (int y = 0; y < image.height(); ++y)
                for (int x = 0; x < image.width(); ++x)
                    n += image.pixelColor(x, y) == color;
            return n;
        };
        f = w.openFile(put(u"block.nix"_s, "{\n  config = {\n    packages = with pkgs; [\n      libreoffice # a ] that does not count\n      obsidian\n    ];\n  };\n}\n"));
        f->view->setCursorPosition({4, 14});
        QVERIFY(same(f, "block"));
        QVERIFY(count(f, 0x9a7ecc) > 100); // the third pair, as VS Code colours it
        f->view->setCursorPosition({6, 2}); // the block outside it is taller
        QVERIFY(same(f, "block-outer"));
        QCOMPARE(count(f, 0x9a7ecc), 0);
        QVERIFY(count(f, 0x68b3de) > 60);
        f = w.openFile(put(u"block.py"_s, "def a():\n    x = 1\n\n    if x:\n        print(x)\n    return x\n\ny = 2\n"));
        f->view->setCursorPosition({4, 10});
        QVERIFY(same(f, "block-python"));
        QVERIFY(count(f, 0x363b54) > 10);
        f->view->setCursorPosition({7, 0});
        QTest::qWait(100);
        QCOMPARE(count(f, 0x363b54), 0);
        w.close();
    }
    void theFileListIsLikeVsCode()
    {
        const auto &icons = FileIcons::all();
        QVERIFY(!icons.file(u"a.nix"_s).isNull());
        const auto look = [](const QIcon &i) { return i.pixmap(16, 16).toImage(); };
        for (const auto &name : {u"a.nix"_s, u"A.java"_s, u"a.py"_s, u"a.cs"_s, u"a.md"_s, u"a.json"_s, u"a.luau"_s, u".gitignore"_s, u"x.sh"_s})
            QVERIFY2(look(icons.file(name)) != look(icons.file(u"zzz"_s)), qPrintable(name));
        QVERIFY(look(icons.folder(u"zz"_s, true)) != look(icons.folder(u"zz"_s, false)));
        for (const auto &f : {u".gitignore"_s, u"default.nix"_s, u"README.md"_s, u"run.sh"_s, u"modules/apps/office.nix"_s, u"modules/apps/dev.nix"_s, u"modules/home/a.py"_s, u"src/Main.java"_s, u"out/x"_s, u"data.json"_s})
            put(u"like/"_s + f, f == u".gitignore" ? "out\n" : "x\n");
        const auto root = QFileInfo(m_box.filePath(u"like"_s)).canonicalFilePath();
        QFile::link(root + u"/out"_s, root + u"/result"_s);
        QProcess git;
        git.setWorkingDirectory(root);
        git.start(u"git"_s, {u"init"_s, u"-q"_s});
        if (!git.waitForFinished())
            QSKIP("no git");
        Window w;
        w.resize(1100, 700);
        w.show();
        w.openFolder(root);
        auto tree = w.findChild<Explorer *>();
        QTRY_VERIFY(w.git()->ignored().contains(root + u"/out"_s));
        w.openFile(root + u"/modules/apps/office.nix"_s);
        auto model = qobject_cast<QFileSystemModel *>(tree->model());
        QTRY_COMPARE(model->filePath(tree->currentIndex()), root + u"/modules/apps/office.nix"_s);
        QVERIFY(tree->isExpanded(model->index(root + u"/modules/apps"_s))); // it shows where you are
        QTRY_VERIFY(tree->isRowHidden(model->index(root + u"/.git"_s).row(), tree->rootIndex()));
        QTest::qWait(300);
        shot(w, "explorer");
        const auto home = model->index(root + u"/modules/home"_s);
        QTest::mouseClick(tree->viewport(), Qt::LeftButton, {}, tree->visualRect(home).center());
        QVERIFY(tree->isExpanded(home));
        QCOMPARE(w.git()->count(), 10); // nine files and the link
        w.close();
    }
    void gitShowsStagesAndCommits()
    {
        if (!have("git"))
            QSKIP("no git");
        QString branch;
        const auto parsed = Git::parse(QByteArray("## main...origin/main [ahead 2]| M a b.txt|R  new.txt|old.txt|?? x|").replace('|', '\0'), &branch);
        QCOMPARE(branch, u"main  ahead 2"_s);
        QCOMPARE(parsed.size(), 3);
        QCOMPARE(parsed[1].path, u"new.txt"_s);
        const auto file = put(u"repo/a b.txt"_s, "one\n");
        const auto git = [&](const QStringList &a) {
            QProcess p;
            p.setWorkingDirectory(QFileInfo(file).absolutePath());
            p.start(u"git"_s, a);
            p.waitForFinished();
            return QString::fromUtf8(p.readAllStandardOutput());
        };
        git({u"init"_s, u"-q"_s, u"-b"_s, u"main"_s});
        git({u"config"_s, u"user.name"_s, u"T"_s});
        git({u"config"_s, u"user.email"_s, u"t@example.org"_s});
        // a program named in the project's own settings must not run by looking
        git({u"config"_s, u"core.fsmonitor"_s, u"touch ../oops; false"_s});
        Window w;
        w.show();
        w.openFolder(QFileInfo(file).absolutePath());
        QTRY_COMPARE(w.git()->changes().size(), 1);
        w.git()->commit(u"first"_s);
        QTRY_VERIFY(git({u"-c"_s, u"core.fsmonitor=false"_s, u"log"_s, u"--format=%s"_s}).contains(u"first"));
        QTRY_COMPARE(w.git()->changes().size(), 0);
        auto f = w.openFile(file);
        f->document->insertText({0, 0}, u"changed "_s);
        f->document->documentSave();
        QTRY_COMPARE(w.git()->changes().value(file), QChar(u'M'));
        auto list = w.git()->findChild<QTreeWidget *>();
        Q_EMIT list->itemClicked(list->topLevelItem(0), 0);
        QTRY_VERIFY(w.current()->title.contains(u"changes"));
        QVERIFY(w.current()->document->text().contains(u"+changed one"));
        QVERIFY(!QFileInfo::exists(m_box.filePath(u"oops"_s)));
        QTest::qWait(300);
        shot(w, "git");
        w.close();
    }
    void snippetsBecomePlainText() { QCOMPARE(Smart::plain(u"for (${1:int i}; $2) {$0}"_s), u"for (int i; ) {}"_s); }
    void serversKnowTheCode_data()
    {
        QTest::addColumn<QString>("tool");
        QTest::addColumn<QString>("name");
        QTest::addColumn<QByteArray>("text");
        QTest::addColumn<QString>("typed"); // at the end of line 2
        QTest::addColumn<QString>("expected");
        QTest::newRow("python") << u"basedpyright-langserver"_s << u"a.py"_s << QByteArray("def helper(): return 'x'\nvalue = helper()\n\nprint(nothing)\n") << u"value.upp"_s << u"upper"_s;
        QTest::newRow("java") << u"jdtls"_s << u"Main.java"_s << QByteArray("public class Main { static String helper() { return \"x\"; }\n  static void go() { String value = helper();\n\n  Nothing n; } }\n") << u"value.toUpp"_s << u"toUpperCase"_s;
        QTest::newRow("c#") << u"csharp-ls"_s << u"Main.cs"_s << QByteArray("class P { static string Helper() { return \"x\"; }\n  static void Main() { var value = Helper();\n\n  Nothing n; } }\n") << u"value.ToUpp"_s << u"ToUpper"_s;
        QTest::newRow("c++") << u"clangd"_s << u"a.cpp"_s << QByteArray("struct S { int upper; }; S helper() { return {}; }\nint main() { S value = helper();\n\n  nothing(); }\n") << u"value.upp"_s << u"upper"_s;
        QTest::newRow("luau") << u"luau-lsp"_s << u"a.luau"_s << QByteArray("local function helper() end\nlocal value = { upper = 1 }; helper()\n\nlocal n: number = 'x'\n") << u"value.upp"_s << u"upper"_s;
        QTest::newRow("js") << u"typescript-language-server"_s << u"a.ts"_s << QByteArray("function helper() { return 'x' }\nconst value = helper()\n\nnothing()\n") << u"value.toUpp"_s << u"toUpperCase"_s;
    }
    void serversKnowTheCode()
    {
        QFETCH(QString, tool);
        QFETCH(QString, name);
        QFETCH(QByteArray, text);
        QFETCH(QString, typed);
        QFETCH(QString, expected);
        if (!have(tool.toLatin1().constData()) || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs the language server");
        Window w;
        w.resize(1300, 820);
        w.show();
        const auto place = u"server "_s + tool + u"/"_s;
        if (name.endsWith(u".cs"))
            put(place + u"P.csproj"_s, "<Project Sdk=\"Microsoft.NET.Sdk\"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>");
        const auto path = put(place + name, text);
        w.openFolder(QFileInfo(path).absolutePath());
        auto f = w.openFile(path);
        QVERIFY(f->server);
        QElapsedTimer t;
        t.start();
        QTRY_VERIFY_WITH_TIMEOUT(f->server && f->server->ready(), 45000);
        QTRY_VERIFY_WITH_TIMEOUT(std::any_of(f->problems->list().begin(), f->problems->list().end(), [](const Problem &p) { return p.line == 3; }), 45000);
        qInfo("knows the project after %lld ms", t.elapsed());
        // definition of helper, used on line 1
        f->view->setCursorPosition({1, int(f->document->line(1).lastIndexOf(u"helper", -1, Qt::CaseInsensitive)) + 2});
        w.definition();
        QTRY_COMPARE_WITH_TIMEOUT(f->view->cursorPosition().line(), 0, 15000);
        // suggestions while typing, and Enter takes the first
        f->view->setCursorPosition({2, 0});
        w.activateWindow();
        f->view->setFocus();
        QTRY_VERIFY(QApplication::focusWidget());
        for (const auto c : typed) {
            QTest::keyClick(QApplication::focusWidget(), c.toLatin1());
            QTest::qWait(60);
        }
        QTRY_VERIFY_WITH_TIMEOUT(f->view->isCompletionActive() && f->smart->rowCount() > 0, 15000);
        QTest::qWait(500);
        shot(w, ("suggest-" + tool.toLatin1()).constData());
        QTest::keyClick(QApplication::focusWidget(), Qt::Key_Return);
        QVERIFY2(f->document->line(2).contains(expected), qPrintable(f->document->line(2)));
        // rename helper everywhere
        f->document->removeLine(2);
        f->view->setCursorPosition({1, int(f->document->line(1).lastIndexOf(u"helper", -1, Qt::CaseInsensitive)) + 2});
        w.rename(u"assist"_s);
        QTRY_COMPARE_WITH_TIMEOUT(f->document->text().count(u"assist"), 2, 15000);
        QVERIFY(!f->document->text().contains(u"helper", Qt::CaseInsensitive));
        f->document->documentSave();
        w.close();
    }
    void remembersWithoutAProperQuit()
    {
        const auto a = put(u"cut/a.txt"_s, "a");
        Window w;
        w.openFolder(QFileInfo(a).absolutePath());
        w.openFile(a);
        Q_EMIT qApp->applicationStateChanged(Qt::ApplicationInactive);
        Window next; // the first one never closed
        next.reopenLast();
        QVERIFY(next.current());
        QCOMPARE(next.current()->document->url().toLocalFile(), a);
    }
    void refusesWhatIsNotText()
    {
        Window w;
        w.openFolder(m_box.path());
        QVERIFY(!w.openFile(put(u"x.bin"_s, QByteArray("a\0b", 3))));
        QVERIFY(!w.openFile(u"/no/such/file"_s));
    }
    void namesAreRanked()
    {
        const QStringList names{u"src/window.cpp"_s, u"docs/win.txt"_s, u"a/wxixn.md"_s, u"zebra"_s};
        QCOMPARE(Chooser::rank(names, u"win"_s), (QStringList{u"docs/win.txt"_s, u"src/window.cpp"_s, u"a/wxixn.md"_s}));
        QCOMPARE(Chooser::rank(names, {}).size(), 4);
    }
    void searchFinds()
    {
        if (!have("rg"))
            QSKIP("no rg");
        Window w;
        put(u"find/a.txt"_s, "é needle(\n");
        w.openFolder(m_box.filePath(u"find"_s));
        w.searchFor(u"needle("_s);
        QTreeWidget *tree = nullptr;
        QTRY_VERIFY_WITH_TIMEOUT(([&] {
            for (auto t : w.findChildren<QTreeWidget *>())
                if (t->topLevelItemCount() && t->topLevelItem(0)->childCount())
                    tree = t;
            return tree;
        })(), 8000);
        QCOMPARE(tree->topLevelItem(0)->child(0)->data(0, Qt::UserRole + 1).toInt(), 2);
        QTRY_COMPARE(w.names(), QStringList{u"a.txt"_s});
    }
    void runsAProgram()
    {
        if (!have("javac") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop with Java");
        Window w;
        const auto mark = m_box.filePath(u"ran.txt"_s);
        const auto path = put(u"shop/Shop.java"_s,
                              "import java.nio.file.*;\n\npublic class Shop {\n    public static void main(String[] args) throws Exception {\n"
                              "        // a second file in the same folder\n        int total = Cart.sum(3, 4);\n        System.out.println(\"Total: \" + total);\n"
                              "        Files.writeString(Path.of(\"../ran.txt\"), \"\" + total);\n    }\n}\n");
        put(u"shop/Cart.java"_s, "public class Cart {\n    static int sum(int a, int b) { return a + b; }\n}\n");
        w.openFolder(m_box.filePath(u"shop"_s));
        w.resize(1300, 820);
        w.show();
        w.openFile(path);
        w.run();
        QTRY_VERIFY_WITH_TIMEOUT(QFileInfo::exists(mark), 20000);
        QTest::qWait(900);
        shot(w, "run");
        auto bad = w.openFile(put(u"shop/Broken.java"_s, "public class Broken {\n    public static void main(String[] args) {\n        int count = 5\n        String name = 7;\n        System.out.println(count);\n    }\n}\n"));
        QTRY_VERIFY_WITH_TIMEOUT(!bad->problems->list().isEmpty(), 20000);
        QTest::qWait(400);
        shot(w, "problems");
        w.searchFor(u"total"_s);
        for (auto m : w.menuBar()->findChildren<QAction *>())
            if (m->text() == u"Search in all files")
                m->trigger();
        QTest::qWait(400);
        w.check(bad, true);
        QTRY_VERIFY_WITH_TIMEOUT(!bad->checking, 20000);
        shot(w, "search");
        for (auto t : w.findChildren<Terminal *>())
            t->end();
        w.close();
    }
    void programsCanAskForInput()
    {
        if (!have("python3") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop with Python");
        Window w;
        w.show();
        const auto mark = m_box.filePath(u"name.txt"_s);
        w.openFolder(m_box.path());
        w.openFile(put(u"C# and more/ask.py"_s, "import os\nname = input('Name? ')\nopen('../name.txt', 'w').write(name + str('/nix/store' in os.environ.get('QT_PLUGIN_PATH', '')))\n"));
        w.run();
        QTest::qWait(1200);
        for (auto t : w.findChildren<Terminal *>())
            t->type(u"Ada\r"_s);
        QTRY_VERIFY_WITH_TIMEOUT(QFileInfo(mark).size() > 0, 10000);
        QFile f(mark);
        QVERIFY(f.open(QIODevice::ReadOnly));
        QCOMPARE(f.readAll(), QByteArray("AdaFalse"));
        w.close();
    }
    void sharpRunsAndShowsErrors()
    {
        if (!have("dotnet") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop with .NET");
        Window w;
        w.show();
        const auto version = qEnvironmentVariable("GENESIS_DOTNET", u"10.0"_s);
        put(u"C# app/App.csproj"_s, u"<Project Sdk=\"Microsoft.NET.Sdk\"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net%1</TargetFramework></PropertyGroup></Project>"_s.arg(version).toUtf8());
        w.openFolder(m_box.filePath(u"C# app"_s));
        auto f = w.openFile(put(u"C# app/Program.cs"_s, "System.IO.File.WriteAllText(\"sharp.txt\", \"ran\");\n"));
        w.run();
        QTRY_VERIFY_WITH_TIMEOUT(QFileInfo::exists(m_box.filePath(u"C# app/sharp.txt"_s)), 45000);
        f->document->insertText({1, 0}, u"int x = nope;"_s);
        w.check(f, true);
        QTRY_VERIFY_WITH_TIMEOUT(!f->problems->list().isEmpty(), 45000);
        QCOMPARE(f->problems->list()[0].line, 1);
        w.close();
    }
    void claudeGetsTheFolderAndTheLines()
    {
        if (qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop");
        // a stand-in that writes down where it started and what was typed
        const auto stub = put(u"bin/claude"_s, "#!/usr/bin/env bash\npwd > ../claude.txt\nread -rsn10 typed\necho \"$typed\" >> ../claude.txt\nsleep 5\n");
        QFile::setPermissions(stub, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        const auto old = qgetenv("PATH");
        qputenv("PATH", (QFileInfo(stub).absolutePath() + u':').toUtf8() + old);
        Window w;
        w.show();
        const auto file = put(u"work/a.py"_s, "a = 1\nb = 2\nc = 3\n");
        w.openFolder(QFileInfo(file).absolutePath());
        w.openFile(file)->view->setSelection({0, 0, 1, 3});
        w.showClaude(true);
        QFile f(m_box.filePath(u"claude.txt"_s));
        const auto read = [&] { f.close(); return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString(); };
        QTRY_VERIFY_WITH_TIMEOUT(read().contains(u"@a.py#L1-2"), 10000);
        QVERIFY(read().startsWith(QFileInfo(file).absolutePath()));
        qputenv("PATH", old);
        w.close();
    }
};
QTEST_MAIN(Tests)
#include "tests.moc"
