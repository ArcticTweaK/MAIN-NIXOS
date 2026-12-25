#pragma once
#include "languages.h"
#include <KTextEditor/Document>
#include <KTextEditor/View>
#include <QMainWindow>
#include <QProcess>
#include <QTemporaryDir>
#include <QTimer>

class Problems;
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
class QTreeWidget;

// One open file.
struct File {
    KTextEditor::Document *document = nullptr;
    KTextEditor::View *view = nullptr;
    Problems *problems = nullptr;
    QProcess *checking = nullptr;
    QTimer *pause = nullptr; // runs out when you stop typing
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
    void run();
    void check(File *file, bool asked = false);
    void searchFor(const QString &words);
    void quickOpen();
    void showClaude(bool ask);
    File *current() const;
    QString folder() const { return m_folder; }
    QStringList names() const { return m_names; }
    static QStringList rank(const QStringList &names, const QString &typed, int most = 60);

protected:
    void closeEvent(QCloseEvent *event) override;

private:
    void menus();
    QWidget *sidebar();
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
    void zoom(int step);

    QString m_folder;
    QList<File *> m_files;
    QList<Language> m_languages;
    QStringList m_names;
    QTemporaryDir m_scratch;
    int m_count = 0;
    int m_size = 14;

    QFileSystemModel *m_model;
    QTreeView *m_tree;
    QLabel *m_title;
    QTabWidget *m_tabs, *m_below;
    QStackedWidget *m_middle, *m_side;
    QSplitter *m_across, *m_down;
    QTreeWidget *m_list, *m_found;
    QLineEdit *m_words;
    QLabel *m_foundNote, *m_message, *m_place, *m_kind;
    QListWidget *m_recent;
    Terminal *m_run, *m_shell, *m_claude;
    QProcess *m_searching = nullptr, *m_naming = nullptr;
    QPushButton *m_runButton;
};
