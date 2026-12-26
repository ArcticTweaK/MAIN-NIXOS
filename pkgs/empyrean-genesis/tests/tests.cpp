#include "chooser.h"
#include "debugger.h"
#include "explorer.h"
#include "git.h"
#include "problems.h"
#include "rojo.h"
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
#include <QPushButton>
#include <QSignalSpy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QStandardPaths>
#include <QTest>
#include <QTreeWidget>
#include <QTreeWidgetItemIterator>
using namespace Qt::StringLiterals;
using KTextEditor::Cursor;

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
        qputenv("XDG_STATE_HOME", m_box.filePath(u".state"_s).toUtf8());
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
        QVERIFY(count(f, 0x9a7ecc) < 90); // only the brackets themselves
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
    void bracketsHaveColoursAndHeadersStay()
    {
        Window w;
        w.resize(900, 640);
        w.show();
        w.openFolder(m_box.path());
        QByteArray code = "package a;\n\nclass Shop {\n    int total(int[] prices) {\n        int sum = 0;\n        for (int p : prices) {\n";
        for (int i = 0; i < 60; ++i)
            code += "            sum += list.get(at(p[" + QByteArray::number(i) + "])); // ) not me (\n";
        code += "        }\n        return sum;\n    }\n\n    void other() {\n";
        for (int i = 0; i < 60; ++i)
            code += "        step(" + QByteArray::number(i) + ");\n";
        code += "    }\n}\n";
        auto f = w.openFile(put(u"brackets/Shop.java"_s, code));
        QVERIFY(QTest::qWaitForWindowExposed(&w));
        QWidget *inner = nullptr;
        for (auto c : f->view->findChildren<QWidget *>())
            if (c->inherits("KateViewInternal"))
                inner = c;
        QVERIFY(inner);
        const auto wait = [] { QTest::qWait(350); };
        // Letters have soft edges, so look for pixels close to a colour.
        const auto count = [&](QColor color, const QRect &where) {
            const auto image = inner->grab(where).toImage();
            int n = 0;
            for (int y = 0; y < image.height(); ++y)
                for (int x = 0; x < image.width(); ++x) {
                    const auto c = image.pixelColor(x, y);
                    n += qAbs(c.red() - color.red()) + qAbs(c.green() - color.green()) + qAbs(c.blue() - color.blue()) < 24;
                }
            return n;
        };
        const auto row = [&](int line) { return QRect(0, f->view->cursorToCoordinate({line, 0}).y() - inner->mapTo(f->view, QPoint()).y(), inner->width(), f->view->cursorToCoordinate({1, 0}).y() - f->view->cursorToCoordinate({0, 0}).y()); };
        wait();
        shot(w, "brackets");
        QVERIFY(count(0x698cd6, row(2)) > 3); // class {
        QVERIFY(count(0x68b3de, row(3)) > 3); // method ( [ {
        const auto deep = count(0x25aac2, row(6));
        QVERIFY(deep > 3); // the fourth level
        QCOMPARE(count(0xdb4b4b, row(6)), 0); // the note is left alone
        f->document->insertText({1, 0}, u"("_s); // everything below is one deeper now
        wait();
        QVERIFY(count(0x68b3de, row(2)) > 3);
        f->view->action(u"edit_undo"_s)->trigger();
        wait();
        QCOMPARE(count(0x25aac2, row(6)), deep);
        f->document->insertText({1, 0}, u")"_s); // has no partner
        wait();
        QVERIFY(count(0xdb4b4b, row(1)) > 3);
        f->view->action(u"edit_undo"_s)->trigger();

        const int h = row(0).height();
        const auto click = [&](int line) { QTest::mouseClick(inner, Qt::LeftButton, {}, {80, line * h + h / 2}); };
        const auto top = [&] { return f->view->firstDisplayedLine(); };
        f->view->setCursorPosition({40, 0});
        f->view->setScrollPosition({20, 0});
        wait();
        shot(w, "headers");
        QCOMPARE(top(), 20);
        QCOMPARE(inner->cursor().shape(), Qt::IBeamCursor);
        QTest::mouseMove(inner, {80, h / 2});
        QTRY_COMPARE(inner->cursor().shape(), Qt::PointingHandCursor);
        // the third pinned row is the "for" line
        click(2);
        wait();
        QCOMPARE(f->view->cursorPosition(), Cursor(5, 8));
        QCOMPARE(top(), 0); // it jumps like any other jump: in the middle, or as near as it gets
        shot(w, "headers-jump");
        f->view->setScrollPosition({90, 0}); // in the other method
        wait();
        click(1);
        wait();
        QCOMPARE(f->view->cursorPosition(), Cursor(70, 4));
        // walking up never hides the caret behind a header
        f->view->setCursorPosition({100, 0});
        wait();
        w.activateWindow();
        f->view->setFocus();
        for (int i = 0; i < 45; ++i) {
            QTest::keyClick(QApplication::focusWidget(), Qt::Key_Up);
            const int line = f->view->cursorPosition().line();
            const int pinned = line > 70 ? 2 : line > 67 ? 1 : line > 65 ? 2 : 3;
            const int at = (f->view->cursorToCoordinate({line, 0}).y() - inner->mapTo(f->view, QPoint()).y()) / h;
            QVERIFY2(at >= qMin(pinned, line), qPrintable(u"line %1 in row %2"_s.arg(line).arg(at)));
        }
        f->view->setScrollPosition({0, 0});
        wait();
        click(0);
        QCOMPARE(f->view->cursorPosition().line(), 0); // nothing pinned at the start
        f = w.openFile(put(u"brackets/Allman.cs"_s, "namespace A\n{\n    class B\n    {\n        void C(int a,\n               int b)\n        {\n" + QByteArray("            D();\n").repeated(80) + "        }\n    }\n}\n"));
        f->view->setScrollPosition({30, 0});
        wait();
        shot(w, "headers-allman");
        // A language without helpers in the background, so that only the painting counts.
        w.resize(1920, 1160);
        for (const bool brackets : {true, false}) {
            auto many = "class Shop {\n    fun total() {\n" + QByteArray("        sum += list.get(at(p[3])) + max(a[1], b(2)) // note\n").repeated(200) + "    }\n}\n";
            if (!brackets)
                for (const char c : QByteArray("()[]"))
                    many.replace(c, '.');
            f = w.openFile(put(brackets ? u"brackets/A.kt"_s : u"brackets/B.kt"_s, many));
            for (auto c : f->view->findChildren<QWidget *>())
                if (c->inherits("KateViewInternal"))
                    inner = c;
            f->view->setScrollPosition({30, 0});
            wait();
            QElapsedTimer t;
            t.start();
            for (int i = 0; i < 200; ++i)
                inner->grab();
            qInfo("a full screen %s brackets: %.2f ms", brackets ? "with" : "without", t.nsecsElapsed() / 200e6);
        }
        f->document->setModified(false);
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
    void findsTheProjectOfAFile()
    {
        const QStringList all{u"/w/games/b/default.project.json"_s, u"/w/games/a/place.project.json"_s, u"/w/games/a/default.project.json"_s, u"/w/kit/lab/default.project.json"_s};
        bool above = false;
        QCOMPARE(Rojo::nearest(all, u"/w/games/a/src/x.luau"_s, &above), all[2]);
        QVERIFY(above);
        QCOMPARE(Rojo::nearest(all, u"/w/kit/src/x.luau"_s, &above), all[3]);
        QVERIFY(!above);
        QCOMPARE(Rojo::nearest({}, u"/w/x.luau"_s, &above), QString());
        QCOMPARE(Rojo::name(all[0]), u"b"_s);
        QCOMPARE(Rojo::name(all[1]), u"place"_s);
    }
    QByteArray game(int port, const char *more = "")
    {
        return "{\"name\": \"x\", \"servePort\": " + QByteArray::number(port) + ", \"tree\": {\"$className\": \"DataModel\", \"ReplicatedStorage\": {\"Kit\": {\"$path\": \"../kit\"}}" + more + "}}";
    }
    static bool answers(int port)
    {
        QTcpSocket s;
        s.connectToHost(u"127.0.0.1"_s, port);
        return s.waitForConnected(500);
    }
    static int freePort()
    {
        QTcpServer s;
        return s.listen(QHostAddress::LocalHost) ? s.serverPort() : 0;
    }
    void syncsOnlyWhenAsked()
    {
        if (!have("rojo") || !have("rg"))
            QSKIP("needs rojo");
        const int one = freePort(), two = freePort();
        QVERIFY(one && two && one != two && one != 34872 && two != 34872);
        const auto a = put(u"sync/alpha/default.project.json"_s, game(one));
        const auto b = put(u"sync/beta/default.project.json"_s, game(two));
        const auto code = put(u"sync/kit/Bank.luau"_s, "--!strict\nreturn { gold = 5 }\n");
        Window w;
        w.show();
        w.openFolder(m_box.filePath(u"sync"_s));
        QVERIFY(w.openFile(code));
        QTRY_COMPARE(w.names().size(), 3);
        QPushButton *button = nullptr;
        for (auto x : w.findChildren<QPushButton *>())
            if (x->text().startsWith(u"Rojo"))
                button = x;
        QVERIFY(button && button->isVisible());
        QTest::qWait(700);
        QVERIFY(w.rojo()->served().isEmpty() && !answers(one) && !answers(two)); // never by itself
        button->click();
        auto box = w.findChild<Chooser *>();
        QVERIFY(box);
        QTest::qWait(100);
        box->grab().save(qEnvironmentVariable("GENESIS_PICTURES") + u"/rojo-choose.png"_s);
        QVERIFY(!answers(one) && !answers(two)); // asking what to sync is not syncing
        QTest::keyClicks(QApplication::focusWidget(), u"beta"_s);
        QTest::keyClick(QApplication::focusWidget(), Qt::Key_Return);
        QTRY_COMPARE_WITH_TIMEOUT(w.rojo()->port(), two, 8000);
        QCOMPARE(w.rojo()->served(), b);
        QVERIFY(answers(two) && !answers(one));
        QCOMPARE(button->text(), u"Rojo: beta"_s);
        QTest::qWait(100);
        shot(w, "rojo-on");
        // A second one takes its place, and stopping stops it.
        w.rojo()->serve(a);
        QTRY_COMPARE_WITH_TIMEOUT(w.rojo()->port(), one, 8000);
        QVERIFY(!answers(two));
        w.rojo()->stop();
        QVERIFY(!answers(one));
        QCOMPARE(button->text(), u"Rojo: off"_s);
        // The place is taken: it says so.
        QTcpServer other;
        QVERIFY(other.listen(QHostAddress::LocalHost, one));
        QSignalSpy trouble(w.rojo(), &Rojo::trouble);
        w.rojo()->serve(a);
        QTRY_COMPARE_WITH_TIMEOUT(trouble.size(), 1, 8000);
        QVERIFY2(trouble[0][0].toString().contains(u"alpha is not syncing: Could not start the Rojo server"), qPrintable(trouble[0][0].toString()));
        QVERIFY(w.rojo()->served().isEmpty());
        // Another folder: nothing goes on behind your back.
        w.rojo()->serve(b);
        QTRY_COMPARE_WITH_TIMEOUT(w.rojo()->port(), two, 8000);
        QDir().mkpath(m_box.filePath(u"sync-empty"_s));
        w.openFolder(m_box.filePath(u"sync-empty"_s));
        QVERIFY(!answers(two));
        QVERIFY(!button->isVisible());
        w.close();
    }
    void knowsTheGame()
    {
        if (!have("rojo") || !have("luau-lsp") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs the language server");
        const auto project = put(u"game/place/default.project.json"_s, game(freePort(), ", \"ServerScriptService\": {\"Server\": {\"$path\": \"src\"}}"));
        const auto bank = put(u"game/kit/Bank.luau"_s, "--!strict\nreturn { gold = 5 }\n");
        const auto main = put(u"game/place/src/main.server.luau"_s, "--!strict\nlocal Kit = game:GetService('ReplicatedStorage').Kit\nlocal n: string = require(Kit.Bank).gold\nprint(n)\n");
        Window w;
        w.resize(1300, 820);
        w.show();
        w.openFolder(m_box.filePath(u"game"_s));
        auto f = w.openFile(main);
        const auto has = [f](const QString &words) { return std::any_of(f->problems->list().begin(), f->problems->list().end(), [&](const Problem &p) { return p.text.contains(words); }); };
        QTRY_VERIFY_WITH_TIMEOUT(f->server && f->server->ready(), 30000);
        QTRY_COMPARE_WITH_TIMEOUT(w.rojo()->followed(), project, 5000);
        // It follows the module into the other folder and knows what is in it.
        QTRY_VERIFY_WITH_TIMEOUT(has(u"number"_s), 20000);
        QCOMPARE(f->problems->list().size(), 1);
        QVERIFY(!QFileInfo::exists(m_box.filePath(u"game/sourcemap.json"_s)));
        const auto type = [&](const QString &text) {
            f->document->clear();
            f->document->setText(u"local Kit = game:GetService('ReplicatedStorage').Kit\nlocal bank = require(Kit.Bank)\nlocal p = Instance.new('Part')\n\n"_s);
            f->view->setCursorPosition({3, 0});
            w.activateWindow();
            f->view->setFocus();
            for (const auto c : text) {
                QTest::keyClick(QApplication::focusWidget(), c.toLatin1());
                QTest::qWait(60);
            }
        };
        const auto offered = [f](const QString &name) {
            for (int i = 0; i < f->smart->rowCount(); ++i)
                if (f->smart->data(f->smart->index(i, KTextEditor::CodeCompletionModel::Name), Qt::DisplayRole).toString() == name)
                    return true;
            return false;
        };
        type(u"p.Anch"_s);
        QTRY_VERIFY_WITH_TIMEOUT(offered(u"Anchored"_s), 15000);
        type(u"Kit.Ba"_s);
        QTRY_VERIFY_WITH_TIMEOUT(offered(u"Bank"_s), 15000);
        // Typing leaves nothing between your files, but it is kept in case of a crash.
        QCOMPARE(QDir(m_box.filePath(u"game/place/src"_s)).entryList(QDir::Files | QDir::Hidden), QStringList{u"main.server.luau"_s});
        QTRY_VERIFY(!QDir(m_box.filePath(u".state/empyrean-genesis/unsaved"_s)).isEmpty());
        QTest::qWait(300);
        shot(w, "rojo-suggest");
        // Someone else, such as Claude, changes the module and adds another.
        f->document->setText(u"--!strict\nlocal Kit = game:GetService('ReplicatedStorage').Kit\nlocal n: string = require(Kit.Bank).gold\nprint(n)\n"_s);
        QTRY_VERIFY_WITH_TIMEOUT(has(u"number"_s), 15000);
        put(u"game/kit/Bank.luau"_s, "--!strict\nreturn { gold = 'many' }\n");
        QTRY_COMPARE_WITH_TIMEOUT(f->problems->list().size(), 0, 15000);
        put(u"game/kit/Shop.luau"_s, "return { open = 1 }\n");
        QTest::qWait(1500);
        type(u"Kit.Sh"_s);
        QTRY_VERIFY_WITH_TIMEOUT(offered(u"Shop"_s), 15000);
        // Shared code stays with the game you came from; without Luau files the map rests.
        QVERIFY(w.openFile(bank));
        QCOMPARE(w.rojo()->followed(), project);
        QVERIFY(w.rojo()->served().isEmpty());
        for (auto x : {main, bank}) {
            w.openFile(x)->document->documentSave();
            for (auto a : w.findChildren<QAction *>())
                if (a->text() == u"Close file")
                    a->trigger();
        }
        QTRY_COMPARE(w.rojo()->followed(), QString());
        w.close();
    }
    void aMissingLibraryIsOneNote()
    {
        if (!have("clangd") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs the language server");
        const auto path = put(u"blind/a.cpp"_s, "#include \"a.h\"\n#include <QLabel>\nQLabel *a = new QLabel;\nQWidget b;\n");
        put(u"blind/a.h"_s, "#include <QMap>\nQMap<int, int> m;\n");
        Window w;
        w.show();
        w.openFolder(QFileInfo(path).absolutePath());
        auto f = w.openFile(path);
        QTRY_VERIFY_WITH_TIMEOUT(f->server && f->server->ready(), 20000);
        QTRY_VERIFY_WITH_TIMEOUT(f->problems->list().size() == 1 && f->problems->list()[0].text.contains(u"was not found"), 10000);
        QTest::qWait(1500);
        QCOMPARE(f->problems->list().size(), 1);
        QVERIFY(!f->problems->list()[0].error);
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
    void namesUnderTheMouse()
    {
        const auto line = u"  total += shop.cart[i].size() + 12;"_s;
        QCOMPARE(Smart::nameAt(line, 4), u"total"_s);
        QCOMPARE(Smart::nameAt(line, 12), u"shop"_s);
        QCOMPARE(Smart::nameAt(line, 18), u"shop.cart"_s);
        QCOMPARE(Smart::nameAt(line, 21), u"i"_s);
        QCOMPARE(Smart::nameAt(line, 34), QString()); // a number says it itself
        QCOMPARE(Smart::nameAt(line, 99), QString());
    }
    void breakpointsStay()
    {
        const auto path = put(u"dots/a.py"_s, "a = 1\nb = 2\nc = 3\nd = 4\n");
        {
            Window w;
            w.show();
            w.openFolder(QFileInfo(path).absolutePath());
            auto f = w.openFile(path);
            f->view->setCursorPosition({2, 0});
            w.toggleBreak();
            QCOMPARE(w.debugger()->breaks().value(path), QList<int>{2});
            f->document->insertLine(0, u"z = 0"_s); // they move with their line
            QCOMPARE(w.debugger()->breaks().value(path), QList<int>{3});
            f->document->documentSave();
            // a click beside the line numbers
            QWidget *border = nullptr;
            for (auto c : f->view->findChildren<QWidget *>())
                if (c->inherits("KateIconBorder"))
                    border = c;
            QVERIFY(border);
            QTest::qWait(100);
            const int h = f->view->cursorToCoordinate({1, 0}).y() - f->view->cursorToCoordinate({0, 0}).y();
            QTest::mouseClick(border, Qt::LeftButton, {}, {6, h + h / 2});
            QCOMPARE(w.debugger()->breaks().value(path), (QList<int>{1, 3}));
            QTest::mouseClick(border, Qt::LeftButton, {}, {6, h + h / 2});
            QCOMPARE(w.debugger()->breaks().value(path), QList<int>{3});
            w.close();
        }
        Window w;
        w.show();
        w.openFolder(QFileInfo(path).absolutePath());
        QCOMPARE(w.debugger()->breaks().value(path), QList<int>{3});
        QVERIFY(w.openFile(path)->document->mark(3) & KTextEditor::Document::BreakpointActive);
        w.close();
    }
    void debugs_data()
    {
        QTest::addColumn<QString>("name");
        QTest::addColumn<QByteArray>("code");
        QTest::addColumn<QString>("tool");
        QTest::addColumn<QString>("sum");
        // The lines count: 2 is in the helper, 7 calls it, 8 asks, 9 writes the proof.
        QTest::newRow("python") << u"Main.py"_s << QByteArray("def add(a, b):\n    total = 0\n    total = a + b\n    return total\n\nwords = ['one', 'two']\nfirst = 5\nresult = add(first, 7)\nname = input('Name? ')\nopen('proof.txt', 'w').write(name + str(result))\n") << u"debugpy-adapter"_s << u"first + result"_s;
        QTest::newRow("java") << u"Main.java"_s << QByteArray("import java.nio.file.*; public class Main { static int add(int a, int b) {\n    int total = 0;\n    total = a + b;\n    return total; }\n  public static void main(String[] args) throws Exception {\n    String[] words = {\"one\", \"two\"};\n    int first = 5;\n    int result = add(first, 7);\n    String name = System.console().readLine();\n    Files.writeString(Path.of(\"proof.txt\"), name + result); } }\n") << u"jdtls"_s << u"first + result"_s;
        QTest::newRow("c#") << u"Main.cs"_s << QByteArray("class P { static int Add(int a, int b) {\n    int total = 0;\n    total = a + b;\n    return total; }\n  static void Main() {\n    string[] words = {\"one\", \"two\"};\n    int first = 5;\n    int result = Add(first, 7);\n    var name = System.Console.ReadLine();\n    System.IO.File.WriteAllText(\"proof.txt\", name + result); } }\n") << u"netcoredbg"_s << u"first + result"_s;
    }
    void debugs()
    {
        QFETCH(QString, name);
        QFETCH(QByteArray, code);
        QFETCH(QString, tool);
        QFETCH(QString, sum);
        if (QStandardPaths::findExecutable(tool).isEmpty() || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop with the debuggers");
        const auto tag = QString::fromLatin1(QTest::currentDataTag());
        const auto folder = u"debug "_s + tag;
        if (name.endsWith(u".cs"))
            put(folder + u"/App.csproj"_s, "<Project Sdk=\"Microsoft.NET.Sdk\"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>");
        const auto path = put(folder + u'/' + name, code);
        Window w;
        w.resize(1300, 860);
        w.show();
        w.openFolder(QFileInfo(path).absolutePath());
        auto f = w.openFile(path);
        auto d = w.debugger();
        QString trouble;
        connect(d, &Debugger::failed, this, [&](const QString &why) { trouble = why; });
        const auto line = [&] { return d->frames().value(d->frame()).line; };
        const auto paused = [&](int at) { return QTest::qWaitFor([&] { return !trouble.isEmpty() || (d->state() == Debugger::Paused && line() == at); }, 60000) && trouble.isEmpty(); };
        const auto value = [&](const QString &what) {
            QString all;
            for (QTreeWidgetItemIterator i(w.debugPage()->variables()); *i; ++i)
                if ((*i)->text(0) == what)
                    all = (*i)->text(1);
            return all;
        };
        f->view->setCursorPosition({7, 0});
        w.toggleBreak();
        w.go();
        QVERIFY2(paused(7), qPrintable(trouble + w.console()->text()));
        QCOMPARE(w.current()->view->cursorPosition().line(), 7);
        QVERIFY(f->document->mark(7) & KTextEditor::Document::Execution);
        QTRY_COMPARE_WITH_TIMEOUT(value(u"first"_s), u"5"_s, 8000);
        QString words;
        for (QTreeWidgetItemIterator i(w.debugPage()->variables()); *i; ++i)
            if ((*i)->text(0) == u"words")
                (*i)->setExpanded(true);
        QTRY_VERIFY_WITH_TIMEOUT([&] {
            for (QTreeWidgetItemIterator i(w.debugPage()->variables()); *i; ++i)
                if ((*i)->text(1).contains(u"two") && (*i)->parent() && (*i)->parent()->text(0) == u"words")
                    return true;
            return false;
        }(), 8000);
        w.debugPage()->watch(u"first + 1"_s);
        QTest::qWait(500);
        shot(w, qPrintable(u"debug-"_s + tag.left(1)));
        d->resume(u"stepIn"_s);
        QVERIFY2(QTest::qWaitFor([&] { return d->state() == Debugger::Paused && line() < 4; }, 15000), "into");
        QVERIFY(d->frames().size() >= 2);
        while (line() < 2) { // C# stops at the bracket first
            const int before = line();
            d->resume(u"next"_s);
            QVERIFY2(QTest::qWaitFor([&] { return d->state() == Debugger::Paused && line() != before; }, 15000), "over");
        }
        QTRY_COMPARE_WITH_TIMEOUT(value(u"total"_s), u"0"_s, 8000);
        d->resume(u"next"_s);
        QVERIFY(paused(3));
        QTRY_COMPARE_WITH_TIMEOUT(value(u"total"_s), u"12"_s, 8000);
        d->choose(1); // who called it
        QCOMPARE(line(), 7);
        QTRY_COMPARE_WITH_TIMEOUT(value(u"first"_s), u"5"_s, 8000);
        d->resume(u"stepOut"_s);
        QVERIFY(paused(7));
        d->resume(u"next"_s);
        QVERIFY(paused(8));
        QString answer;
        d->evaluate(sum, u"repl"_s, [&](const QJsonObject &body, const QString &error) { answer = error + body[u"result"].toString(); });
        QTRY_COMPARE_WITH_TIMEOUT(answer, u"17"_s, 8000);
        d->resume();
        QTRY_COMPARE(d->state(), Debugger::Running);
        QVERIFY(!(f->document->mark(7) & KTextEditor::Document::Execution));
        QTest::qWait(700);
        for (auto t : w.findChildren<Terminal *>())
            t->type(u"Ada\r"_s);
        const auto proof = QFileInfo(path).absolutePath() + u"/proof.txt"_s;
        QTRY_VERIFY_WITH_TIMEOUT(QFileInfo(proof).size() > 0, 10000);
        QFile file(proof);
        QVERIFY(file.open(QIODevice::ReadOnly));
        QCOMPARE(file.readAll().trimmed(), QByteArray("Ada12"));
        QTRY_COMPARE_WITH_TIMEOUT(d->state(), Debugger::Off, 10000);
        QVERIFY(trouble.isEmpty());
        QTest::qWait(700);
        const auto terminals = w.findChildren<Terminal *>();
        QVERIFY(std::any_of(terminals.begin(), terminals.end(), [](Terminal *t) { return t->running(); })); // its output stays
        // again, and stopped in the middle: nothing may stay behind
        QFile::remove(proof);
        w.go();
        QVERIFY2(paused(7), qPrintable(trouble));
        w.stop();
        QCOMPARE(d->state(), Debugger::Off);
        QTest::qWait(1500);
        QVERIFY(!QFileInfo::exists(proof));
        shot(w, qPrintable(u"debug-end-"_s + tag.left(1)));
        w.close();
    }
    void theDebugKeysWork()
    {
        if (!have("debugpy-adapter") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop with the debuggers");
        const auto path = put(u"keys/test.py"_s, "total = 0\nfor number in [5, 10, 20]:\n    total = total + number\n    print(\"Total is\", total)\nname = input(\"Your name? \")\nprint(\"Hi\", name)\n");
        Window w;
        w.resize(1300, 860);
        w.show();
        w.openFolder(QFileInfo(path).absolutePath());
        auto f = w.openFile(path);
        w.activateWindow();
        QTRY_VERIFY(QApplication::focusWidget());
        auto d = w.debugger();
        const auto key = [](Qt::Key k) { QTest::keyClick(QApplication::focusWidget(), k); };
        const auto at = [&](int line, const char *total) {
            return QTest::qWaitFor([&] {
                if (d->state() != Debugger::Paused || d->frames().value(d->frame()).line != line)
                    return false;
                for (QTreeWidgetItemIterator i(w.debugPage()->variables()); *i; ++i)
                    if ((*i)->text(0) == u"total" && (*i)->text(1) == QLatin1String(total))
                        return true;
                return false;
            }, 20000);
        };
        f->view->setCursorPosition({2, 4});
        key(Qt::Key_F9);
        QCOMPARE(d->breaks().value(path), QList<int>{2});
        key(Qt::Key_F5);
        QVERIFY(at(2, "0"));
        key(Qt::Key_F10);
        QVERIFY(at(3, "5"));
        shot(w, "keys-step");
        key(Qt::Key_F10);
        QVERIFY(at(1, "5"));
        key(Qt::Key_F5); // round the loop, to the dot again
        QVERIFY(at(2, "5"));
        key(Qt::Key_F9);
        QVERIFY(d->breaks().isEmpty());
        key(Qt::Key_F5);
        QTRY_COMPARE(d->state(), Debugger::Running);
        QTest::qWait(1000);
        QCOMPARE(d->state(), Debugger::Running); // it waits for the name
        for (auto t : w.findChildren<Terminal *>())
            t->type(u"Arctic\r"_s);
        QTRY_COMPARE_WITH_TIMEOUT(d->state(), Debugger::Off, 10000);
        QTest::qWait(700);
        shot(w, "keys-end");
        const auto open = [&] {
            int n = 0;
            for (auto t : w.findChildren<Terminal *>())
                n += t->running();
            return n;
        };
        QCOMPARE(open(), 1); // what it printed stays until you press a key
        for (auto t : w.findChildren<Terminal *>())
            t->type(u"x"_s);
        QTRY_COMPARE(open(), 0);
        w.close();
    }
    void debuggerExplainsErrors()
    {
        if (!have("debugpy-adapter") || qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop with the debuggers");
        const auto path = put(u"crash/crash.py"_s, "a = 1\nb = 0\nprint(a / b)\n");
        Window w;
        w.show();
        w.openFolder(QFileInfo(path).absolutePath());
        w.openFile(path);
        w.debug();
        QTRY_COMPARE_WITH_TIMEOUT(w.debugger()->state(), Debugger::Paused, 20000);
        QCOMPARE(w.debugger()->frames().value(w.debugger()->frame()).line, 2);
        QTRY_VERIFY_WITH_TIMEOUT(w.console()->text().contains(u"ZeroDivisionError"), 5000);
        w.stop();
        if (!have("javac"))
            return;
        const auto bad = put(u"crash/Bad.java"_s, "public class Bad {\n  public static void main(String[] a) {\n    int x = \"y\";\n  }\n}\n");
        w.openFile(bad)->view->setCursorPosition({0, 0});
        w.debug();
        QTRY_VERIFY_WITH_TIMEOUT(w.console()->text().contains(u"incompatible types"), 20000);
        QCOMPARE(w.debugger()->state(), Debugger::Off);
        QCOMPARE(w.current()->view->cursorPosition().line(), 2);
        w.close();
    }
    void claudeFillsTheEmptyMiddle()
    {
        if (qEnvironmentVariableIsSet("NIX_BUILD_TOP"))
            QSKIP("needs a desktop");
        const auto stub = put(u"bin/claude"_s, "#!/usr/bin/env bash\necho I am Claude\nread -r x\n");
        QFile::setPermissions(stub, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
        const auto old = qgetenv("PATH");
        qputenv("PATH", (QFileInfo(stub).absolutePath() + u':').toUtf8() + old);
        Window w;
        w.resize(1400, 900);
        w.show();
        const auto file = put(u"middle/a.py"_s, "a = 1\n");
        w.openFolder(QFileInfo(file).absolutePath());
        const auto press = [&w](const QString &what) {
            for (auto a : w.findChildren<QAction *>())
                if (a->text() == what)
                    return a->trigger();
            QFAIL("no such action");
        };
        auto middle = w.findChild<QWidget *>(u"center"_s);
        w.showClaude(false);
        Terminal *claude = nullptr;
        for (auto t : w.findChildren<Terminal *>())
            if (t->isVisible())
                claude = t;
        QVERIFY(claude && claude->running());
        QTest::qWait(300);
        shot(w, "claude-whole");
        QVERIFY(!middle->isVisible());
        QVERIFY(claude->width() > 1000 && claude->height() > 750);
        QVERIFY(claude->isAncestorOf(QApplication::focusWidget()));
        press(u"Terminal"_s); // below it
        QTest::qWait(300);
        shot(w, "claude-whole-terminal");
        QVERIFY(claude->width() > 1000 && claude->height() > 400 && claude->height() < 700);
        press(u"Terminal"_s);
        // A file takes the middle, Claude goes to the side and is still the same one.
        auto f = w.openFile(file);
        QTest::qWait(100);
        shot(w, "claude-side");
        QVERIFY(middle->isVisible() && middle->width() > 400 && middle->height() > 750);
        QVERIFY(claude->isVisible() && claude->running() && claude->width() > 319 && claude->width() < 700);
        QVERIFY(claude->mapTo(&w, QPoint()).x() > middle->mapTo(&w, QPoint()).x());
        QVERIFY(f->view->isAncestorOf(QApplication::focusWidget()));
        const int wide = claude->width();
        press(u"Close file"_s);
        QVERIFY(!middle->isVisible() && claude->isVisible());
        w.openFile(file);
        QTest::qWait(50);
        QVERIFY(qAbs(claude->width() - wide) < 3);
        press(u"Close file"_s);
        // Hidden or ended: the start page is back.
        press(u"Show or hide"_s);
        QVERIFY(middle->isVisible() && !claude->isVisible());
        press(u"Show or hide"_s);
        QVERIFY(!middle->isVisible() && claude->isVisible() && claude->running());
        claude->type(u"bye\n"_s);
        QTRY_VERIFY_WITH_TIMEOUT(middle->isVisible(), 5000);
        qputenv("PATH", old);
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
