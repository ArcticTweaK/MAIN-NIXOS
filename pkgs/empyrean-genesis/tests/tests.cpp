#include "problems.h"
#include "terminal.h"
#include "window.h"
#include <QAction>
#include <QMenuBar>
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
        QStandardPaths::setTestModeEnabled(true);
        QCoreApplication::setApplicationName(u"genesis-tests"_s);
        Window::dress(*qApp);
        QString trouble;
        m_all = Languages::load(QString(), &trouble);
        QVERIFY2(trouble.isEmpty(), qPrintable(trouble));
        QCOMPARE(m_all.size(), 10);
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
        QCOMPARE(Window::rank(names, u"win"_s), (QStringList{u"docs/win.txt"_s, u"src/window.cpp"_s, u"a/wxixn.md"_s}));
        QCOMPARE(Window::rank(names, {}).size(), 4);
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
