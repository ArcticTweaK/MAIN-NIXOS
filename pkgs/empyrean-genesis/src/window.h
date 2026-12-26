#pragma once
#include "languages.h"
#include <KTextEditor/Document>
#include <KTextEditor/View>
#include <QMainWindow>
#include <QPointer>
#include <QProcess>
#include <QTemporaryDir>
#include <QTimer>

class BarButton;
class Chooser;
class DebugConsole;
class DebugPage;
class Debugger;
class Explorer;
class Git;
class Problems;
class Rojo;
class Server;
class Smart;
class Terminal;
class QApplication;
class QFileSystemModel;
class QLabel;
class QLineEdit;
class QListWidget;
class QPushButton;
class QSplitter;
class QStackedWidget;
class QTabWidget;
class QTreeView;
class QToolButton;
class QTreeWidget;

// One open file.
struct File {
    KTextEditor::Document *document = nullptr;
    KTextEditor::View *view = nullptr;
    Problems *problems = nullptr;
    QProcess *checking = nullptr;
    QTimer *pause = nullptr; // runs out when you stop typing
    Server *server = nullptr; // knows the language, when there is one
    Smart *smart = nullptr;
    QString title; // only for a page that is not a file, such as changes from Git
    bool conflict = false; // changed on disk while it has your unsaved work
};

class Window : public QMainWindow
{
    Q_OBJECT
public:
    Window();
    ~Window() override;
    static void dress(QApplication &app);

    void openPath(const QString &path); // folder, file, or file:line
    void openFolder(const QString &folder);
    File *openFile(const QString &path, int line = -1, int column = 0);
    void reopenLast();
    void go(); // F5: with breakpoints it debugs, without it just runs
    void run();
    void debug();
    void stop();
    void toggleBreak();
    Debugger *debugger() const { return m_debugger; }
    DebugPage *debugPage() const { return m_debugPage; }
    DebugConsole *console() const { return m_console; }
    void check(File *file, bool asked = false);
    void searchFor(const QString &words);
    void quickOpen();
    void commands();
    void definition();
    void references();
    void rename(const QString &name = {});
    void format();
    void symbols();
    void apply(const QJsonObject &workspaceEdit);
    void showText(const QString &title, const QString &text);
    Git *git() const { return m_git; }
    Rojo *rojo() const { return m_rojo; }
    void sync(); // choose what Roblox Studio may take over
    void showClaude(bool ask);
    File *current() const;
    QString folder() const { return m_folder; }
    QStringList names() const { return m_names; }

protected:
    void closeEvent(QCloseEvent *event) override;
    bool eventFilter(QObject *object, QEvent *event) override;

private:
    void menus();
    QWidget *sidebar();
    QWidget *bar();
    void page(int index);
    void below(QWidget *what);
    void attach(File *file);
    void detach(File *file);
    void keys(File *file);
    void look(File *file);
    void jump(const QJsonValue &location);
    void back();
    QWidget *welcome();
    QWidget *bottom();
    void fillRecent();
    bool closeFile(File *file);
    bool closeAll();
    void remember();
    void saveAll();
    void changedOnDisk(File *file, KTextEditor::Document::ModifiedOnDiskReason reason);
    void showProblems();
    void refresh();
    void listNames();
    void treeMenu(const QPoint &at);
    void make(const QString &folder, bool directory);
    QString askName(const QString &title, const QString &start = {});
    QString fresh(); // a new empty folder for build output
    File *of(const QString &path) const;
    void shell();
    void arrange();
    QStringList projects() const; // of Rojo, in this folder
    void roblox();
    void mapped();
    QJsonObject withMap(QJsonObject settings) const;
    File *program(const Language *&language); // what F5 means now
    QWidget *steps();
    void hold(const Language &language, const QMap<QString, QString> &vars);
    void explain(const QString &trouble);
    bool inTerminal(const QStringList &command, const QString &folder);
    void showBreaks(File *file);
    void stands(const QString &why);
    void zoom(int step);

    QString m_folder;
    QList<File *> m_files;
    QList<Language> m_languages;
    QStringList m_names;
    QTemporaryDir m_scratch;
    int m_count = 0;
    bool m_whole = false; // Claude has the place of the files
    QList<int> m_shares; // the widths from before that
    int m_size = 14;

    QFileSystemModel *m_model;
    Explorer *m_tree;
    QToolButton *m_title;
    QTabWidget *m_tabs, *m_below;
    QStackedWidget *m_middle, *m_side;
    QSplitter *m_across, *m_down;
    QTreeWidget *m_list, *m_found;
    QLineEdit *m_words;
    QLabel *m_foundNote, *m_message, *m_place, *m_kind;
    QListWidget *m_recent;
    Terminal *m_run, *m_shell, *m_claude;
    QProcess *m_searching = nullptr, *m_naming = nullptr;
    QToolButton *m_runButton;
    Git *m_git;
    Rojo *m_rojo;
    QList<BarButton *> m_buttons;
    QPushButton *m_branch, *m_troubles, *m_studio;
    QHash<QString, Server *> m_servers;
    QList<QAction *> m_actions;
    QList<QPair<QString, KTextEditor::Cursor>> m_before;
    QPointer<Chooser> m_chooser;
    Debugger *m_debugger;
    DebugPage *m_debugPage;
    DebugConsole *m_console;
    QWidget *m_steps;
    QList<QToolButton *> m_stepButtons;
    QProcess *m_building = nullptr;
    QString m_lastProgram;
    int m_attempt = 0; // so that what an ended session still wanted is not done
    bool m_looked = false; // the page has opened by itself in this session
};
