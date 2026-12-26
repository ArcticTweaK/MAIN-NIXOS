#include "window.h"
#include "chooser.h"
#include "debugger.h"
#include "explorer.h"
#include "git.h"
#include "problems.h"
#include "rojo.h"
#include "server.h"
#include "smart.h"
#include "terminal.h"
#include <KActionCollection>
#include <KConfigGroup>
#include <KLocalizedString>
#include <KSharedConfig>
#include <KSyntaxHighlighting/Repository>
#include <KTextEditor/Editor>
#include <KTextEditor/Message>
#include <QAbstractFileIconProvider>
#include <QAction>
#include <QApplication>
#include <QCloseEvent>
#include <QDir>
#include <QFileDialog>
#include <QFileSystemModel>
#include <QHeaderView>
#include <QInputDialog>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMenuBar>
#include <QMessageBox>
#include <QPushButton>
#include <QResizeEvent>
#include <QSplitter>
#include <QStackedWidget>
#include <QStandardPaths>
#include <QStatusBar>
#include <QStyleFactory>
#include <QTabWidget>
#include <QToolButton>
#include <QTreeView>
#include <QTreeWidget>
#include <QVBoxLayout>
#include <utility>

using KTextEditor::Cursor;
using namespace Qt::StringLiterals;

static KConfigGroup settings(const QString &group = u"Genesis"_s) { return KSharedConfig::openConfig()->group(group); }
static QString ownLanguages() { return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation) + u"/empyrean-genesis/languages.json"_s; }

// Ends a program without waiting for it and without hearing from it again.
static void drop(QProcess *&process, QObject *listener)
{
    if (auto p = std::exchange(process, nullptr)) {
        p->disconnect(listener);
        if (p->state() == QProcess::NotRunning)
            return p->deleteLater();
        p->setParent(nullptr);
        QObject::connect(p, &QProcess::finished, p, &QObject::deleteLater);
        p->kill();
    }
}

static QIcon drawn(const QString &name, const char *quiet = "#4a4e68")
{
    QFile file(u":/bar-"_s + name + u".svg"_s);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    const auto svg = file.readAll().replace("width=\"24\" height=\"24\"", "width=\"72\" height=\"72\"");
    const auto in = [&svg](const char *color) {
        QPixmap p;
        p.loadFromData(QByteArray(svg).replace("COLOR", color), "SVG");
        p.setDevicePixelRatio(3);
        return p;
    };
    QIcon icon(in(quiet));
    icon.addPixmap(in("#a9b1d6"), QIcon::Active);
    icon.addPixmap(in("#a9b1d6"), QIcon::Normal, QIcon::On);
    icon.addPixmap(in("#a9b1d6"), QIcon::Active, QIcon::On);
    icon.addPixmap(in("#3a4060"), QIcon::Disabled);
    return icon;
}

void Window::dress(QApplication &app)
{
    // How the engine should behave. Written only once, so your own changes stay.
    const auto first = [](const char *group, const char *key, const QVariant &value) {
        auto g = settings(QString::fromLatin1(group));
        if (!g.hasKey(key))
            g.writeEntry(key, value);
    };
    first("KTextEditor View", "Word Completion Minimal Word Length", 1);
    first("KTextEditor View", "Scroll Past End", true);
    first("KTextEditor Renderer", "Show Indentation Lines", true);
    first("KTextEditor Renderer", "Word Wrap Marker", true);
    first("KTextEditor Document", "Remove Spaces", 1); // on the lines you changed
    first("KTextEditor Document", "Newline at End of File", true);
    // What saves your typing from a crash belongs with us, not between your files.
    first("KTextEditor Document", "Swap File Mode", 2);
    first("KTextEditor Document", "Swap Directory", QStandardPaths::writableLocation(QStandardPaths::GenericStateLocation) + u"/empyrean-genesis/unsaved"_s);

    app.setStyle(QStyleFactory::create(u"Fusion"_s));
    QPalette p;
    const auto set = [&](QPalette::ColorRole role, const char *color) { p.setColor(role, QColor(QLatin1String(color))); };
    set(QPalette::Window, "#16161e");
    set(QPalette::Base, "#1a1b26");
    set(QPalette::AlternateBase, "#1c1d29");
    set(QPalette::Button, "#262838");
    set(QPalette::ToolTipBase, "#262838");
    for (auto role : {QPalette::WindowText, QPalette::Text, QPalette::ButtonText, QPalette::ToolTipText})
        set(role, "#e6e9ef");
    set(QPalette::Highlight, "#0060dc");
    set(QPalette::HighlightedText, "#ffffff");
    set(QPalette::PlaceholderText, "#8b93a1");
    set(QPalette::Link, "#5aa2ff");
    for (auto role : {QPalette::WindowText, QPalette::Text, QPalette::ButtonText})
        p.setColor(QPalette::Disabled, role, QColor(0x6c, 0x72, 0x80));
    app.setPalette(p);
    QIcon::setThemeName(u"Papirus-Dark"_s);
    QFile sheet(u":/style.qss"_s);
    if (sheet.open(QIODevice::ReadOnly))
        app.setStyleSheet(QString::fromUtf8(sheet.readAll()));
    app.setWindowIcon(QIcon(u":/empyrean-genesis.svg"_s));
    // Qt has read these by now. The Nix wrapper's entries are for this program only:
    // another Qt program started from the terminal would load the wrong plugins and crash.
    for (const char *name : {"QT_PLUGIN_PATH", "NIXPKGS_QT6_QML_IMPORT_PATH"}) {
        auto paths = qEnvironmentVariable(name).split(u':', Qt::SkipEmptyParts);
        paths.removeIf([](const QString &p) { return p.startsWith(u"/nix/store/"); });
        paths.isEmpty() ? qunsetenv(name) : qputenv(name, paths.join(u':').toLocal8Bit());
    }
}

Window::Window()
{
    QString trouble;
    m_languages = Languages::load(ownLanguages(), &trouble);
    m_size = qBound(8, settings().readEntry("size", 14), 40);

    m_debugger = new Debugger(this);
    m_middle = new QStackedWidget;
    m_middle->setObjectName(u"center"_s);
    m_middle->addWidget(welcome());
    m_middle->addWidget(m_tabs = new QTabWidget);
    m_tabs->setTabsClosable(true);
    m_tabs->setMovable(true);
    m_tabs->setDocumentMode(true);
    m_tabs->tabBar()->setExpanding(false);
    m_tabs->tabBar()->setDrawBase(false);
    m_tabs->setElideMode(Qt::ElideRight);
    m_tabs->tabBar()->installEventFilter(this);
    m_tabs->setIconSize({16, 16});
    m_runButton = new QToolButton;
    m_runButton->setObjectName(u"go"_s);
    m_runButton->setIcon(drawn(u"run"_s, "#71f79f"));
    m_runButton->setIconSize({20, 20});
    m_runButton->setToolTip(u"Run (F5)"_s);
    connect(m_runButton, &QToolButton::clicked, this, [this] { go(); });
    m_tabs->setCornerWidget(steps());
    connect(m_tabs, &QTabWidget::currentChanged, this, [this] {
        refresh();
        roblox();
        if (auto f = current(); f && f->title.isEmpty())
            m_tree->reveal(f->document->url().toLocalFile());
    });
    connect(m_tabs, &QTabWidget::tabCloseRequested, this, [this](int i) {
        for (auto f : std::as_const(m_files))
            if (f->view == m_tabs->widget(i)) {
                closeFile(f);
                break;
            }
    });

    m_down = new QSplitter(Qt::Vertical);
    m_down->addWidget(m_middle);
    m_down->addWidget(bottom());
    m_down->setStretchFactor(0, 1);
    m_down->setCollapsible(0, false);
    m_across = new QSplitter;
    m_across->addWidget(sidebar());
    m_across->addWidget(m_down);
    m_across->addWidget(m_claude = new Terminal(u"Claude is not running.\nPress Ctrl+Shift+A to start it."_s));
    m_across->setStretchFactor(1, 1);
    m_across->setCollapsible(1, false);
    for (auto s : {m_down, m_across}) {
        s->setHandleWidth(1);
        s->setChildrenCollapsible(false);
    }
    m_claude->setMinimumWidth(320);
    auto grow = m_claude->sizePolicy();
    grow.setVerticalStretch(1);
    m_claude->setSizePolicy(grow);
    connect(m_claude, &Terminal::changed, this, &Window::refresh, Qt::QueuedConnection);
    m_claude->hide();
    m_below->hide();
    auto whole = new QWidget;
    auto line = new QHBoxLayout(whole);
    line->setContentsMargins(0, 0, 0, 0);
    line->setSpacing(0);
    line->addWidget(bar());
    line->addWidget(m_across, 1);
    setCentralWidget(whole);
    m_across->setSizes({260, 900, 460});
    m_down->setSizes({600, 260});

    statusBar()->setSizeGripEnabled(false);
    statusBar()->addWidget(m_branch = new QPushButton);
    statusBar()->addWidget(m_troubles = new QPushButton);
    connect(m_branch, &QPushButton::clicked, this, [this] { page(2); });
    connect(m_troubles, &QPushButton::clicked, this, [this] { below(m_list); });
    statusBar()->addWidget(m_studio = new QPushButton);
    m_studio->hide();
    connect(m_studio, &QPushButton::clicked, this, [this] { sync(); });
    statusBar()->addWidget(m_message = new QLabel, 1);
    m_rojo = new Rojo(m_scratch.filePath(u"game.json"_s), this);
    connect(m_rojo, &Rojo::trouble, m_message, &QLabel::setText);
    connect(m_rojo, &Rojo::changed, this, [this] {
        if (m_rojo->port())
            m_message->setText(u"%1 is ready to sync. In Roblox Studio: Plugins, Rojo, Connect."_s.arg(Rojo::name(m_rojo->served())));
        roblox();
    });
    connect(m_rojo, &Rojo::mapped, this, [this] { mapped(); });
    connect(m_rojo, &Rojo::touched, this, [this](const QStringList &files) {
        for (auto s : std::as_const(m_servers))
            if (s->language().id == u"luau")
                s->touched(files);
    });
    statusBar()->addPermanentWidget(m_place = new QLabel);
    statusBar()->addPermanentWidget(m_kind = new QLabel);
    menus();
    resize(1400, 900);
    restoreGeometry(settings().readEntry("geometry", QByteArray()));
    // As in VS Code: your work is on disk before you look at it somewhere else.
    connect(qApp, &QApplication::applicationStateChanged, this, [this](Qt::ApplicationState state) {
        if (state == Qt::ApplicationInactive) {
            saveAll();
            remember(); // logging out may not leave time for it
        } else if (state == Qt::ApplicationActive) {
            m_git->refresh();
        }
    });
    fillRecent();
    refresh();
    if (!trouble.isEmpty())
        m_message->setText(u"languages.json: "_s + trouble);
}

Window::~Window()
{
    m_tabs->disconnect(this);
    m_debugger->disconnect();
    delete m_debugger;
    m_rojo->disconnect(this);
    drop(m_building, this);
    drop(m_naming, this);
    drop(m_searching, this);
    for (auto f : std::as_const(m_files)) {
        drop(f->checking, this);
        detach(f);
        f->view->unregisterInlineNoteProvider(f->problems);
        delete f->problems;
        delete f->document;
        delete f;
    }
    qDeleteAll(m_servers);
}

// ── parts of the window ─────────────────────────────────────────────────────
QWidget *Window::welcome()
{
    auto page = new QWidget;
    auto outer = new QVBoxLayout(page);
    auto box = new QWidget;
    box->setMaximumWidth(560);
    auto inner = new QVBoxLayout(box);
    inner->setSpacing(14);
    auto hello = new QLabel(u"Empyrean Code Editor"_s);
    hello->setObjectName(u"hello"_s);
    auto words = new QLabel(u"Open a folder to begin. Your files stay where they are."_s);
    words->setObjectName(u"quiet"_s);
    auto open = new QPushButton(u"Open a folder"_s);
    open->setObjectName(u"primary"_s);
    connect(open, &QPushButton::clicked, this, [this] {
        const auto f = QFileDialog::getExistingDirectory(this, u"Open a folder"_s, m_folder.isEmpty() ? QDir::homePath() + u"/Documents"_s : m_folder);
        if (!f.isEmpty())
            openFolder(f);
    });
    m_recent = new QListWidget;
    m_recent->setStyleSheet(u"background: transparent;"_s);
    m_recent->setMaximumHeight(300);
    connect(m_recent, &QListWidget::itemActivated, this, [this](QListWidgetItem *i) { openFolder(i->data(Qt::UserRole).toString()); });
    connect(m_recent, &QListWidget::itemClicked, this, [this](QListWidgetItem *i) { openFolder(i->data(Qt::UserRole).toString()); });
    inner->addWidget(hello);
    inner->addWidget(words);
    inner->addWidget(open, 0, Qt::AlignLeft);
    inner->addWidget(m_recent);
    outer->addStretch();
    outer->addWidget(box, 0, Qt::AlignHCenter);
    outer->addStretch();
    return page;
}

void Window::fillRecent()
{
    m_recent->clear();
    for (const auto &f : settings().readEntry("recent", QStringList())) {
        if (!QFileInfo(f).isDir())
            continue;
        auto item = new QListWidgetItem(QFileInfo(f).fileName() + u"   "_s + QString(f).replace(QDir::homePath(), u"~"_s), m_recent);
        item->setData(Qt::UserRole, f);
    }
}

QWidget *Window::sidebar()
{
    m_side = new QStackedWidget;
    m_side->setObjectName(u"side"_s);
    m_side->setMinimumWidth(180);

    auto files = new QWidget;
    auto box = new QVBoxLayout(files);
    box->setContentsMargins(0, 0, 0, 0);
    box->setSpacing(0);
    auto top = new QHBoxLayout;
    top->setContentsMargins(0, 0, 8, 0);
    auto heading1 = new QLabel(u"Explorer"_s);
    heading1->setObjectName(u"sideTitle"_s);
    top->addWidget(heading1, 1);
    auto more = new QToolButton;
    more->setObjectName(u"more"_s);
    more->setText(u"⋯"_s);
    more->setToolTip(u"New file, new folder, close all folders"_s);
    more->setPopupMode(QToolButton::InstantPopup);
    auto menu = new QMenu(more);
    menu->addAction(u"New file…"_s, this, [this] { make(m_folder, false); });
    menu->addAction(u"New folder…"_s, this, [this] { make(m_folder, true); });
    menu->addAction(u"Close all folders"_s, this, [this] { m_tree->collapseAll(); });
    more->setMenu(menu);
    top->addWidget(more);
    box->addLayout(top);
    box->addWidget(m_title = new QToolButton);
    m_title->setObjectName(u"root"_s);
    m_title->setText(u"No folder open"_s);
    m_title->setToolButtonStyle(Qt::ToolButtonTextBesideIcon);
    m_title->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
    m_title->setIconSize({16, 16});
    m_git = new Git;
    m_model = new QFileSystemModel(this);
    m_model->setIconProvider(&FileIcons::all());
    m_model->setReadOnly(true);
    m_model->setFilter(QDir::AllEntries | QDir::Hidden | QDir::System | QDir::NoDotAndDotDot);
    box->addWidget(m_tree = new Explorer(m_model, m_git), 1);
    m_tree->setVisible(false);
    box->addStretch();
    connect(m_title, &QToolButton::clicked, this, [this] {
        if (m_folder.isEmpty())
            return;
        m_tree->setVisible(m_tree->isHidden());
        m_title->setIcon(drawn(m_tree->isHidden() ? u"shut"_s : u"open"_s, "#a9b1d6"));
    });
    connect(m_tree, &QTreeView::customContextMenuRequested, this, &Window::treeMenu);
    const auto open = [this](const QModelIndex &i) {
        if (!m_model->isDir(i))
            openFile(m_model->filePath(i));
    };
    connect(m_tree, &QTreeView::clicked, this, open);
    connect(m_tree, &QTreeView::activated, this, open);

    auto search = new QWidget;
    auto rows = new QVBoxLayout(search);
    rows->setContentsMargins(0, 0, 0, 0);
    auto heading = new QLabel(u"Search"_s);
    heading->setObjectName(u"sideTitle"_s);
    rows->addWidget(heading);
    auto inset = new QVBoxLayout;
    inset->setContentsMargins(12, 0, 12, 0);
    inset->addWidget(m_words = new QLineEdit);
    m_words->setPlaceholderText(u"Words to find"_s);
    m_words->setClearButtonEnabled(true);
    inset->addWidget(m_foundNote = new QLabel);
    m_foundNote->setObjectName(u"quiet"_s);
    m_foundNote->setWordWrap(true);
    rows->addLayout(inset);
    rows->addWidget(m_found = new QTreeWidget, 1);
    m_found->setHeaderHidden(true);
    m_found->setIndentation(12);
    connect(m_words, &QLineEdit::returnPressed, this, [this] { searchFor(m_words->text()); });
    const auto go = [this](QTreeWidgetItem *i) {
        if (i->parent())
            openFile(i->parent()->data(0, Qt::UserRole).toString(), i->data(0, Qt::UserRole).toInt(), i->data(0, Qt::UserRole + 1).toInt());
    };
    connect(m_found, &QTreeWidget::itemClicked, this, go);
    connect(m_found, &QTreeWidget::itemActivated, this, go);

    m_side->addWidget(files);
    m_side->addWidget(search);
    m_side->addWidget(m_git);
    m_side->addWidget(m_debugPage = new DebugPage(m_debugger));
    connect(m_debugPage, &DebugPage::go, this, [this] { debug(); });
    connect(m_debugPage, &DebugPage::open, this, [this](const QString &file, int line) { openFile(file, line); });
    connect(m_debugPage, &DebugPage::remove, this, [this](const QString &file, int line) {
        auto lines = m_debugger->breaks().value(file);
        lines.removeAll(line);
        m_debugger->setBreaks(file, lines);
        if (auto f = of(file))
            showBreaks(f);
    });
    connect(m_git, &Git::changed, this, [this] {
        m_branch->setText(m_git->branch());
        m_branch->setVisible(!m_git->branch().isEmpty());
        m_tree->viewport()->update();
        m_buttons[2]->setNumber(m_git->count());
    });
    connect(m_git, &Git::say, this, [this](const QString &t) { m_message->setText(t); });
    connect(m_git, &Git::diff, this, &Window::showText);
    m_found->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    return m_side;
}

QWidget *Window::bar()
{
    auto bar = new QWidget;
    bar->setObjectName(u"bar"_s);
    bar->setAttribute(Qt::WA_StyledBackground);
    bar->setFixedWidth(49);
    auto rows = new QVBoxLayout(bar);
    rows->setContentsMargins(0, 4, 0, 4);
    rows->setSpacing(0);
    const auto add = [&](const QString &icon, const QString &hint, auto act, bool page = false) {
        auto b = new BarButton(page);
        b->setIcon(drawn(icon));
        b->setIconSize({24, 24});
        b->setFixedSize(48, 48);
        b->setCheckable(true);
        b->setToolTip(hint);
        b->setAccessibleName(hint);
        connect(b, &QToolButton::clicked, this, act);
        rows->addWidget(b);
        m_buttons << b;
    };
    add(u"files"_s, u"Files (Ctrl+Shift+E)"_s, [this] { page(0); }, true);
    add(u"search"_s, u"Search (Ctrl+Shift+F)"_s, [this] { page(1); }, true);
    add(u"git"_s, u"Git (Ctrl+Shift+G)"_s, [this] { page(2); }, true);
    add(u"debug"_s, u"Run and Debug (Ctrl+Shift+D)"_s, [this] { page(3); }, true);
    add(u"claude"_s, u"Claude (Ctrl+Shift+A)"_s, [this] {
        if (m_claude->isVisible())
            m_claude->hide();
        else
            showClaude(false);
        refresh();
    });
    rows->addStretch();
    add(u"terminal"_s, u"Terminal (Ctrl+`)"_s, [this] { shell(); refresh(); });
    add(u"commands"_s, u"All commands (Ctrl+Shift+P)"_s, [this] { commands(); refresh(); });
    return bar;
}

void Window::page(int index)
{
    const bool same = m_side->isVisible() && m_side->currentIndex() == index;
    m_side->setCurrentIndex(index);
    m_side->setVisible(!same);
    if (!same && index == 1) {
        m_words->setFocus();
        m_words->selectAll();
    }
    if (!same && index == 2)
        m_git->refresh();
    refresh();
}

void Window::below(QWidget *what)
{
    const bool same = m_below->isVisible() && m_below->currentWidget() == what;
    m_below->setCurrentWidget(what);
    m_below->setVisible(!same);
    refresh();
}

QWidget *Window::bottom()
{
    m_below = new QTabWidget;
    m_below->setDocumentMode(true);
    m_below->setObjectName(u"below"_s);
    m_below->setMinimumHeight(120);
    m_below->tabBar()->setDrawBase(false);
    m_list = new QTreeWidget;
    m_list->setHeaderHidden(true);
    m_list->setRootIsDecorated(false);
    m_list->setColumnCount(2);
    m_list->header()->setStretchLastSection(false);
    m_list->header()->setSectionResizeMode(0, QHeaderView::Stretch);
    m_list->header()->setSectionResizeMode(1, QHeaderView::ResizeToContents);
    const auto go = [this](QTreeWidgetItem *i) {
        const auto file = i->data(0, Qt::UserRole).toString();
        if (!file.isEmpty())
            openFile(file, i->data(0, Qt::UserRole + 1).toInt(), i->data(0, Qt::UserRole + 2).toInt());
    };
    connect(m_list, &QTreeWidget::itemClicked, this, go);
    connect(m_list, &QTreeWidget::itemActivated, this, go);
    m_below->addTab(m_list, u"Problems"_s);
    m_below->addTab(m_run = new Terminal(u"Press F5 to run the open file."_s), u"Run"_s);
    m_below->addTab(m_shell = new Terminal(u"Press Ctrl+` to start a terminal."_s), u"Terminal"_s);
    m_below->addTab(m_console = new DebugConsole(m_debugger), u"Debug console"_s);
    auto hide = new QPushButton(u"Hide"_s);
    hide->setObjectName(u"flat"_s);
    connect(hide, &QPushButton::clicked, m_below, &QWidget::hide);
    m_below->setCornerWidget(hide);
    return m_below;
}

void Window::menus()
{
    const auto add = [this](QMenu *menu, const QString &text, const QKeySequence &key, auto what) {
        auto a = menu->addAction(text, this, what);
        a->setShortcut(key);
        return a;
    };
    // The editor's own commands: they belong to the view and have their own keys.
    const auto editor = [this](QMenu *menu, const QList<QPair<QString, QString>> &rows) {
        connect(menu, &QMenu::aboutToShow, this, [this, menu, rows] {
            menu->clear();
            for (const auto &[name, text] : rows) {
                if (name.isEmpty()) {
                    menu->addSeparator();
                    continue;
                }
                auto file = current();
                auto real = file ? file->view->action(name) : nullptr;
                auto shown = menu->addAction(text);
                shown->setEnabled(real && real->isEnabled());
                if (!real)
                    continue;
                // Shown as text only. A second real shortcut would make the key ambiguous.
                shown->setText(text + u'\t' + real->shortcut().toString(QKeySequence::NativeText));
                connect(shown, &QAction::triggered, real, &QAction::trigger);
            }
        });
        menu->addAction(QString()); // an empty menu does not open
    };
    auto file = menuBar()->addMenu(u"File"_s);
    add(file, u"Open a folder…"_s, QKeySequence(u"Ctrl+K, Ctrl+O"_s), [this] {
        const auto f = QFileDialog::getExistingDirectory(this, u"Open a folder"_s, m_folder.isEmpty() ? QDir::homePath() + u"/Documents"_s : m_folder);
        if (!f.isEmpty())
            openFolder(f);
    });
    add(file, u"Go to a file…"_s, QKeySequence(u"Ctrl+P"_s), [this] { quickOpen(); });
    add(file, u"New file…"_s, QKeySequence(u"Ctrl+N"_s), [this] {
        const auto f = current();
        make(f ? QFileInfo(f->document->url().toLocalFile()).absolutePath() : m_folder, false);
    });
    add(file, u"All commands…"_s, QKeySequence(u"Ctrl+Shift+P"_s), [this] { commands(); });
    file->addSeparator();
    // Ctrl+S belongs to the editor itself.
    file->addAction(u"Save all"_s, this, [this] { saveAll(); });
    add(file, u"Close file"_s, QKeySequence(u"Ctrl+W"_s), [this] { if (auto f = current()) closeFile(f); });
    file->addSeparator();
    for (const int step : {1, -1})
        add(file, step > 0 ? u"Next tab"_s : u"Previous tab"_s, QKeySequence(step > 0 ? u"Ctrl+Tab"_s : u"Ctrl+Shift+Tab"_s), [this, step] {
            if (const int n = m_tabs->count())
                m_tabs->setCurrentIndex((m_tabs->currentIndex() + step + n) % n);
        });
    add(file, u"Quit"_s, QKeySequence(u"Ctrl+Q"_s), [this] { close(); });

    editor(menuBar()->addMenu(u"Edit"_s),
           {{u"edit_undo"_s, u"Undo"_s}, {u"edit_redo"_s, u"Redo"_s}, {{}, {}}, {u"edit_cut"_s, u"Cut"_s}, {u"edit_copy"_s, u"Copy"_s},
            {u"edit_paste"_s, u"Paste"_s}, {u"edit_select_all"_s, u"Select all"_s}, {{}, {}}, {u"edit_find"_s, u"Find"_s},
            {u"edit_replace"_s, u"Replace"_s}, {u"go_goto_line"_s, u"Go to line"_s}, {{}, {}}, {u"tools_toggle_comment"_s, u"Comment or uncomment"_s},
            {u"tools_indent"_s, u"Indent"_s}, {u"tools_unindent"_s, u"Unindent"_s}, {{}, {}}, {u"edit_find_multicursor_next_occurrence"_s, u"Also select the next same word"_s},
            {u"edit_find_multicursor_all_occurrences"_s, u"Select every same word"_s}, {u"tools_scripts_moveLinesUp"_s, u"Move line up"_s},
            {u"tools_scripts_moveLinesDown"_s, u"Move line down"_s}, {u"delete_line"_s, u"Delete line"_s}, {{}, {}}, {u"file_save"_s, u"Save"_s}});

    auto go = menuBar()->addMenu(u"Go"_s);
    add(go, u"Back"_s, QKeySequence(u"Alt+Left"_s), [this] { back(); });
    add(go, u"To where it is defined"_s, QKeySequence(Qt::Key_F12), [this] { definition(); });
    add(go, u"Everywhere it is used"_s, QKeySequence(u"Shift+F12"_s), [this] { references(); });
    add(go, u"To a class or method in this file…"_s, QKeySequence(u"Ctrl+Shift+O"_s), [this] { symbols(); });
    go->addSeparator();
    add(go, u"Rename everywhere…"_s, QKeySequence(Qt::Key_F2), [this] { rename(); });
    add(go, u"Format this file"_s, QKeySequence(u"Ctrl+Shift+I"_s), [this] { format(); });

    auto run = menuBar()->addMenu(u"Run"_s);
    add(run, u"Start or continue"_s, QKeySequence(Qt::Key_F5), [this] { this->go(); });
    add(run, u"Run without debugging"_s, QKeySequence(u"Ctrl+F5"_s), [this] { this->run(); });
    run->addAction(u"Debug this file"_s, this, [this] { debug(); });
    add(run, u"Stop"_s, QKeySequence(u"Shift+F5"_s), [this] { stop(); });
    add(run, u"Restart debugging"_s, QKeySequence(u"Ctrl+Shift+F5"_s), [this] { debug(); });
    run->addSeparator();
    add(run, u"Breakpoint on this line"_s, QKeySequence(Qt::Key_F9), [this] { toggleBreak(); });
    add(run, u"Step over"_s, QKeySequence(Qt::Key_F10), [this] { m_debugger->resume(u"next"_s); });
    add(run, u"Step into"_s, QKeySequence(Qt::Key_F11), [this] { m_debugger->resume(u"stepIn"_s); });
    add(run, u"Step out"_s, QKeySequence(u"Shift+F11"_s), [this] { m_debugger->resume(u"stepOut"_s); });
    add(run, u"Pause"_s, QKeySequence(Qt::Key_F6), [this] { m_debugger->pause(); });
    run->addSeparator();
    add(run, u"Check for problems"_s, QKeySequence(Qt::Key_F7), [this] { if (auto f = current()) check(f, true); });
    run->addSeparator();
    run->addAction(u"Change how languages run…"_s, this, [this] {
        const auto path = ownLanguages();
        if (!QFileInfo::exists(path)) {
            QDir().mkpath(QFileInfo(path).absolutePath());
            QFile::copy(u":/languages.json"_s, path);
            QFile::setPermissions(path, QFile::ReadOwner | QFile::WriteOwner);
        }
        openFile(path);
        m_message->setText(u"Your changes count after you start the editor again."_s);
    });

    auto roblox = menuBar()->addMenu(u"Roblox"_s);
    roblox->addAction(u"Sync with Roblox Studio…"_s, this, [this] { sync(); });
    roblox->addAction(u"Stop syncing"_s, this, [this] {
        m_message->setText(m_rojo->served().isEmpty() ? u"Nothing is syncing."_s : u"Syncing stopped. What is in Studio stays there."_s);
        m_rojo->stop();
    });

    auto view = menuBar()->addMenu(u"View"_s);
    add(view, u"Files"_s, QKeySequence(u"Ctrl+Shift+E"_s), [this] { page(0); });
    add(view, u"Search in all files"_s, QKeySequence(u"Ctrl+Shift+F"_s), [this] {
        if (auto f = current(); f && f->view->selection() && !f->view->selectionText().contains(u'\n'))
            m_words->setText(f->view->selectionText());
        m_side->hide(); // so that this never closes it
        page(1);
    });
    add(view, u"Git"_s, QKeySequence(u"Ctrl+Shift+G"_s), [this] { page(2); });
    add(view, u"Run and Debug"_s, QKeySequence(u"Ctrl+Shift+D"_s), [this] { page(3); });
    add(view, u"Side bar"_s, QKeySequence(u"Ctrl+B"_s), [this] { page(m_side->currentIndex()); });
    add(view, u"Problems"_s, QKeySequence(u"Ctrl+Shift+M"_s), [this] { below(m_list); });
    add(view, u"Terminal"_s, QKeySequence(u"Ctrl+`"_s), [this] { shell(); });
    view->addSeparator();
    add(view, u"Bigger text"_s, QKeySequence(u"Ctrl+="_s), [this] { zoom(1); });
    add(view, u"Smaller text"_s, QKeySequence(u"Ctrl+-"_s), [this] { zoom(-1); });

    auto claude = menuBar()->addMenu(u"Claude"_s);
    add(claude, u"Show or hide"_s, QKeySequence(u"Ctrl+Shift+A"_s), [this] {
        if (m_claude->isVisible())
            m_claude->hide();
        else
            showClaude(false);
        refresh();
    });
    add(claude, u"Ask about this code"_s, QKeySequence(u"Alt+K"_s), [this] { showClaude(true); });

    // Everything in the menus is also in the command list and beats the engine's own keys.
    for (auto menu : menuBar()->findChildren<QMenu *>())
        for (auto a : menu->actions())
            if (!a->isSeparator() && !a->text().isEmpty())
                m_actions << a;
}

// ── folders and files ───────────────────────────────────────────────────────
void Window::openPath(const QString &path)
{
    if (QFileInfo(path).isDir())
        return openFolder(path);
    static const QRegularExpression place(u"^(.*?):(\\d+)(?::(\\d+))?$"_s);
    const auto m = place.match(path);
    if (!QFileInfo::exists(path) && m.hasMatch())
        openFile(m.captured(1), m.captured(2).toInt() - 1, qMax(0, m.captured(3).toInt() - 1));
    else
        openFile(path);
}

void Window::openFolder(const QString &path)
{
    const auto folder = QDir(path).canonicalPath();
    if (folder.isEmpty() || folder == m_folder || !closeAll())
        return;
    stop();
    for (const auto &file : m_debugger->breaks().keys())
        m_debugger->setBreaks(file, {});
    m_names.clear();
    m_folder = folder;
    m_rojo->stop();
    m_rojo->follow({});
    roblox();
    m_lastProgram.clear();
    for (const auto &entry : settings(u"Breakpoints"_s).readEntry(folder, QStringList())) {
        const auto path = folder + u'/' + entry.section(u':', 0, -2);
        if (QFileInfo(path).isFile())
            m_debugger->setBreaks(path, m_debugger->breaks().value(path) << entry.section(u':', -1).toInt());
    }
    m_run->end();
    m_shell->end();
    m_claude->end();
    m_before.clear();
    m_git->setFolder(folder);
    m_tree->setFolder(folder);
    m_tree->show();
    m_title->setIcon(drawn(u"open"_s, "#a9b1d6"));
    m_title->setText(QFileInfo(folder).fileName());
    m_title->setToolTip(folder);
    m_found->clear();
    m_foundNote->clear();
    auto store = settings();
    auto recent = store.readEntry("recent", QStringList());
    recent.removeAll(folder);
    recent.prepend(folder);
    store.writeEntry("recent", recent.mid(0, 8));
    fillRecent();
    listNames();
    const auto saved = settings(u"Open files"_s);
    for (const auto &f : saved.readEntry(folder, QStringList()))
        if (QFileInfo(f).isFile())
            openFile(f);
    if (auto f = of(settings(u"Last file"_s).readEntry(folder, QString())))
        m_tabs->setCurrentWidget(f->view);
    remember();
    refresh();
}

void Window::reopenLast()
{
    const auto recent = settings().readEntry("recent", QStringList());
    if (!recent.isEmpty() && QFileInfo(recent.first()).isDir())
        openFolder(recent.first());
}

File *Window::of(const QString &path) const
{
    for (auto f : m_files)
        if (f->document->url().toLocalFile() == path)
            return f;
    return nullptr;
}

File *Window::current() const
{
    for (auto f : m_files)
        if (f->view == m_tabs->currentWidget())
            return f;
    return nullptr;
}

static void indentLike(KTextEditor::Document *d)
{
    int width = 4;
    bool tabs = false;
    if (d->url().fileName().endsWith(u".nix") || d->url().fileName().endsWith(u".html") || d->url().fileName().endsWith(u".json"))
        width = 2;
    for (int i = 0; i < qMin(400, d->lines()); ++i) { // the file itself knows best
        const auto line = d->line(i);
        int n = 0;
        while (n < line.size() && line[n] == u' ')
            ++n;
        if (line.startsWith(u'\t')) {
            tabs = true;
            break;
        }
        if (n >= 2 && n <= 8 && n < line.size() && line[n] != u'*') {
            width = n;
            break;
        }
    }
    d->setConfigValue(u"replace-tabs"_s, !tabs);
    d->setConfigValue(u"tab-width"_s, tabs ? 4 : width);
    d->setConfigValue(u"indent-width"_s, tabs ? 4 : width);
}

void Window::look(File *file)
{
    // Text wraps, code does not, as in your VS Code. Edit > commands: "dynamic word wrap" turns it over.
    static const QStringList texts{u"md"_s, u"markdown"_s, u"txt"_s, u""_s};
    const bool prose = file->title.isEmpty() && texts.contains(QFileInfo(file->document->url().toLocalFile()).suffix().toLower());
    const QMap<QString, QVariant> looks{{u"line-numbers"_s, true}, {u"icon-bar"_s, true}, {u"folding-bar"_s, true}, {u"dynamic-word-wrap"_s, prose},
                                        {u"theme"_s, u"Empyrean Code Editor"_s}, {u"font"_s, QFont(u"JetBrainsMonoNL Nerd Font"_s, m_size)}, {u"auto-brackets"_s, true},
                                        {u"scrollbar-minimap"_s, false}, {u"scrollbar-preview"_s, false}};
    const auto known = file->view->configKeys();
    for (auto it = looks.cbegin(); it != looks.cend(); ++it)
        if (known.contains(it.key()))
            file->view->setConfigValue(it.key(), it.value());
    file->view->setContextMenu(file->view->defaultContextMenu());
    file->view->setStatusBarEnabled(false);
}

File *Window::openFile(const QString &given, int line, int column)
{
    const QFileInfo info(given);
    if (!info.isFile()) {
        m_message->setText(u"There is no file "_s + given);
        return nullptr;
    }
    const auto path = info.canonicalFilePath();
    if (m_folder.isEmpty())
        openFolder(info.canonicalPath());
    auto file = of(path);
    if (!file) {
        QFile look(path);
        if (!look.open(QIODevice::ReadOnly)) {
            m_message->setText(u"You may not read "_s + info.fileName());
            return nullptr;
        }
        if (info.size() > 32 * 1024 * 1024 || look.read(8000).contains('\0')) {
            m_message->setText(info.fileName() + u" is not a text file, or very large. Open it from your file manager."_s);
            return nullptr;
        }
        file = new File;
        file->document = KTextEditor::Editor::instance()->createDocument(this);
        file->document->setModifiedOnDiskWarning(false); // changedOnDisk() handles it
        if (!file->document->openUrl(QUrl::fromLocalFile(path))) {
            delete file->document;
            delete file;
            return nullptr;
        }
        indentLike(file->document);
        file->view = file->document->createView(this);
        file->problems = new Problems(file->document);
        file->view->registerInlineNoteProvider(file->problems);
        file->pause = new QTimer(file->view);
        file->pause->setSingleShot(true);
        file->pause->setInterval(900);
        this->look(file);
        m_files << file;
        m_tabs->addTab(file->view, FileIcons::all().file(info.fileName()), info.fileName());
        keys(file);
        attach(file);
        connect(file->pause, &QTimer::timeout, this, [this, file] { check(file); });
        connect(file->document, &KTextEditor::Document::textChanged, this, [file] { file->pause->start(); });
        connect(file->document, &KTextEditor::Document::modifiedChanged, this, &Window::refresh);
        connect(file->document, &KTextEditor::Document::documentUrlChanged, this, &Window::refresh);
        connect(file->document, &KTextEditor::Document::documentSavedOrUploaded, this, [this, file] {
            file->conflict = false;
            check(file);
            listNames();
            m_git->refresh();
        });
        connect(file->document, &KTextEditor::Document::modifiedOnDisk, this,
                [this, file](KTextEditor::Document *, bool, KTextEditor::Document::ModifiedOnDiskReason why) { changedOnDisk(file, why); });
        connect(file->view, &KTextEditor::View::cursorPositionChanged, this, &Window::refresh);
        if (const auto language = Languages::find(m_languages, path); language && !language->debug.isEmpty()) {
            using D = KTextEditor::Document;
            file->document->setEditableMarks(D::BreakpointActive); // a click left of the line numbers
            file->document->setMarkDescription(D::BreakpointActive, u"Breakpoint"_s);
            file->document->setMarkIcon(D::BreakpointActive, drawn(u"breakpoint"_s, "#db4b4b"));
            file->document->setMarkIcon(D::Execution, drawn(u"here"_s, "#e2bd3a"));
            showBreaks(file);
            connect(file->document, &D::marksChanged, this, [this, file](D *d) {
                QList<int> lines;
                const auto marks = d->marks();
                for (auto it = marks.cbegin(); it != marks.cend(); ++it)
                    if (it.value()->type & D::BreakpointActive)
                        lines << it.key();
                std::sort(lines.begin(), lines.end());
                m_debugger->setBreaks(d->url().toLocalFile(), lines);
            });
        }
        check(file);
    }
    m_middle->setCurrentIndex(1);
    m_tabs->setCurrentWidget(file->view);
    if (line >= 0)
        file->view->setCursorPosition(Cursor(line, column));
    file->view->setFocus();
    refresh();
    return file;
}

void Window::changedOnDisk(File *file, KTextEditor::Document::ModifiedOnDiskReason reason)
{
    if (reason == KTextEditor::Document::OnDiskUnmodified)
        return;
    const auto name = file->document->url().fileName();
    if (reason == KTextEditor::Document::OnDiskDeleted) {
        file->conflict = true;
        m_message->setText(name + u" was deleted on disk. Save to bring it back, or close it."_s);
        return;
    }
    if (!file->document->isModified()) { // Claude or git changed it, and you have nothing to lose
        file->document->documentReload();
        return;
    }
    if (file->conflict)
        return;
    file->conflict = true;
    auto message = new KTextEditor::Message(name.toHtmlEscaped() + u" changed on disk while you were editing it. Automatic saving is off until you choose."_s, KTextEditor::Message::Warning);
    auto mine = new QAction(u"Keep mine"_s), theirs = new QAction(u"Use the one on disk"_s);
    connect(mine, &QAction::triggered, this, [file] {
        file->document->setModifiedOnDisk(KTextEditor::Document::OnDiskUnmodified);
        file->conflict = false;
        file->document->documentSave();
    });
    connect(theirs, &QAction::triggered, this, [file] {
        file->document->setModified(false);
        file->conflict = false;
        file->document->documentReload();
    });
    message->addAction(mine);
    message->addAction(theirs);
    message->setView(file->view);
    file->document->postMessage(message);
}

void Window::saveAll()
{
    for (auto f : std::as_const(m_files))
        if (f->document->isModified() && !f->conflict && f->title.isEmpty())
            f->document->documentSave();
}

bool Window::closeFile(File *file)
{
    // Closing takes the marks away, but a breakpoint also counts in a closed file.
    const auto path = file->document->url().toLocalFile();
    const auto breaks = m_debugger->breaks().value(path);
    const bool closed = file->document->closeUrl(); // asks when there is unsaved work
    if (file->title.isEmpty())
        m_debugger->setBreaks(path, breaks);
    if (!closed)
        return false;
    m_files.removeOne(file);
    drop(file->checking, this);
    detach(file);
    file->view->unregisterInlineNoteProvider(file->problems);
    delete file->problems;
    file->problems = nullptr;
    file->pause->stop();
    m_tabs->removeTab(m_tabs->indexOf(file->view));
    file->document->disconnect(this);
    file->document->deleteLater();
    delete file;
    if (m_files.isEmpty())
        m_middle->setCurrentIndex(0);
    showProblems();
    refresh();
    return true;
}

void Window::remember()
{
    if (m_folder.isEmpty())
        return;
    QStringList open;
    for (int i = 0; i < m_tabs->count(); ++i)
        for (auto f : std::as_const(m_files))
            if (f->view == m_tabs->widget(i) && f->title.isEmpty())
                open << f->document->url().toLocalFile();
    settings(u"Open files"_s).writeEntry(m_folder, open);
    settings(u"Last file"_s).writeEntry(m_folder, current() ? current()->document->url().toLocalFile() : QString());
    QStringList breaks;
    for (auto it = m_debugger->breaks().cbegin(); it != m_debugger->breaks().cend(); ++it)
        for (const int line : it.value())
            if (it.key().startsWith(m_folder + u'/'))
                breaks << it.key().mid(m_folder.size() + 1) + u':' + QString::number(line);
    settings(u"Breakpoints"_s).writeEntry(m_folder, breaks);
    settings().writeEntry("geometry", saveGeometry());
    KSharedConfig::openConfig()->syncNow();
}

bool Window::closeAll()
{
    remember();
    while (!m_files.isEmpty())
        if (!closeFile(m_files.last()))
            return false;
    return true;
}

void Window::closeEvent(QCloseEvent *event)
{
    if (!closeAll())
        event->ignore();
}

// With no file open, Claude gets the whole middle, as in VS Code. Opening a file
// puts it back at the side, as wide as it was.
void Window::arrange()
{
    const bool whole = m_files.isEmpty() && m_claude->running() && !m_claude->isHidden();
    if (whole == m_whole)
        return;
    m_whole = whole;
    const bool typing = m_claude->isAncestorOf(QApplication::focusWidget());
    const bool hidden = m_claude->isHidden();
    if (whole) {
        m_shares = m_across->sizes();
        const auto rows = m_down->sizes();
        m_down->insertWidget(0, m_claude);
        m_middle->hide();
        m_down->setSizes({rows[0], 0, rows[1] ? rows[1] : 260}); // a hidden one says 0
    } else {
        const auto rows = m_down->sizes();
        m_across->addWidget(m_claude);
        m_middle->show();
        m_down->setSizes({rows[0], rows[2] ? rows[2] : 260});
        const int all = m_shares[0] + m_shares[1] + m_shares[2];
        if (!m_shares[2]) // it was not there before
            m_shares = {m_shares[0], all - m_shares[0] - all * 2 / 5, all * 2 / 5};
        m_shares[0] = m_across->sizes()[0]; // the file list may have changed since
        m_across->setSizes(m_shares);
    }
    m_claude->setHidden(hidden);
    if (!hidden && (typing || whole))
        m_claude->setFocus();
}

void Window::refresh()
{
    arrange();
    auto file = current();
    for (auto f : std::as_const(m_files))
        m_tabs->setTabText(m_tabs->indexOf(f->view), !f->title.isEmpty() ? f->title : f->document->url().fileName() + (f->document->isModified() ? u" •"_s : QString()));
    const auto language = file ? Languages::find(m_languages, file->document->url().toLocalFile()) : nullptr;
    m_runButton->setEnabled(language && !language->run.isEmpty());
    m_kind->setText(file && file->server ? file->server->language().name + (file->server->ready() ? u""_s : u" (starting…)"_s) : language ? language->name : file ? file->document->mode() : QString());
    const auto at = file ? file->view->cursorPosition() : Cursor();
    m_place->setText(file ? u"Ln %1, Col %2"_s.arg(at.line() + 1).arg(at.column() + 1) : QString());
    const bool open[] = {m_side->isVisible() && m_side->currentIndex() == 0, m_side->isVisible() && m_side->currentIndex() == 1, m_side->isVisible() && m_side->currentIndex() == 2,
                         m_side->isVisible() && m_side->currentIndex() == 3, m_claude->isVisible(), m_below->isVisible() && m_below->currentWidget() == m_shell, false};
    for (int i = 0; i < m_buttons.size(); ++i)
        m_buttons[i]->setChecked(open[i]);
    if (file && file->problems && file->problems->list().size())
        m_message->setText(file->problems->at(at.line()));
    setWindowTitle(m_folder.isEmpty() ? u"Empyrean Code Editor"_s : (file ? file->document->url().fileName() + u" — "_s : QString()) + QFileInfo(m_folder).fileName() + u" — Empyrean Code Editor"_s);
}

QString Window::askName(const QString &title, const QString &start)
{
    const auto name = QInputDialog::getText(this, title, u"Name"_s, QLineEdit::Normal, start).trimmed();
    if (name.isEmpty())
        return {};
    if (name.startsWith(u'/') || name.split(u'/').contains(u".."_s)) {
        QMessageBox::information(this, title, u"The name has to stay inside this folder."_s);
        return {};
    }
    return name;
}

void Window::make(const QString &folder, bool directory)
{
    if (folder.isEmpty())
        return;
    const auto name = askName(directory ? u"New folder"_s : u"New file"_s);
    if (name.isEmpty())
        return;
    const QFileInfo path(folder + u'/' + name);
    if (path.exists()) {
        m_message->setText(name + u" is already there."_s);
        return;
    }
    if (directory) {
        QDir().mkpath(path.absoluteFilePath());
        return;
    }
    QDir().mkpath(path.absolutePath());
    QFile file(path.absoluteFilePath());
    if (!file.open(QIODevice::WriteOnly | QIODevice::NewOnly)) {
        m_message->setText(u"It could not be made there."_s);
        return;
    }
    static const QRegularExpression word(u"^[A-Za-z_]\\w*$"_s);
    const auto start = path.completeBaseName();
    if (path.suffix() == u"java" && word.match(start).hasMatch())
        file.write(u"public class %1 {\n    public static void main(String[] args) {\n        \n    }\n}\n"_s.arg(start).toUtf8());
    file.close();
    listNames();
    openFile(path.absoluteFilePath(), path.suffix() == u"java" ? 2 : 0, path.suffix() == u"java" ? 8 : 0);
}

void Window::treeMenu(const QPoint &at)
{
    const auto index = m_tree->indexAt(at);
    const auto path = index.isValid() ? m_model->filePath(index) : m_folder;
    const auto place = QFileInfo(path).isDir() ? path : QFileInfo(path).absolutePath();
    QMenu menu;
    menu.addAction(u"New file…"_s, this, [=, this] { make(place, false); });
    menu.addAction(u"New folder…"_s, this, [=, this] { make(place, true); });
    if (index.isValid()) {
        menu.addSeparator();
        menu.addAction(u"Rename…"_s, this, [=, this] {
            const auto name = askName(u"Rename"_s, QFileInfo(path).fileName());
            const auto target = QFileInfo(path).absolutePath() + u'/' + name;
            if (name.isEmpty() || target == path)
                return;
            for (auto f : QList<File *>(m_files)) {
                const auto open = f->document->url().toLocalFile();
                if ((open == path || open.startsWith(path + u'/')) && !closeFile(f))
                    return;
            }
            if (QFileInfo::exists(target) || !QFile::rename(path, target))
                m_message->setText(u"It could not be renamed. Is there something with that name already?"_s);
            else if (QFileInfo(target).isFile())
                openFile(target);
            listNames();
        });
        menu.addAction(u"Move to the trash"_s, this, [=, this] {
            if (QMessageBox::question(this, u"Move to the trash"_s, u"Move “%1” to the trash?"_s.arg(QFileInfo(path).fileName())) != QMessageBox::Yes)
                return;
            for (auto f : QList<File *>(m_files)) {
                const auto open = f->document->url().toLocalFile();
                if ((open == path || open.startsWith(path + u'/')) && !closeFile(f))
                    return;
            }
            if (!QFile::moveToTrash(path))
                m_message->setText(u"It could not be moved to the trash."_s);
            listNames();
        });
    }
    menu.exec(m_tree->viewport()->mapToGlobal(at));
}

// ── finding ─────────────────────────────────────────────────────────────────
void Window::listNames()
{
    if (m_folder.isEmpty() || m_folder == QDir::homePath() || (m_naming && m_naming->state() != QProcess::NotRunning))
        return;
    drop(m_naming, this);
    m_naming = new QProcess(this);
    m_naming->setWorkingDirectory(m_folder);
    connect(m_naming, &QProcess::finished, this, [this] {
        m_names = QString::fromUtf8(m_naming->readAllStandardOutput()).split(u'\0', Qt::SkipEmptyParts).mid(0, 50000);
        m_names.sort();
        roblox();
    });
    m_naming->start(u"rg"_s, {u"--files"_s, u"--null"_s, u"--no-messages"_s});
}

void Window::quickOpen()
{
    QList<Choice> all;
    for (const auto &n : std::as_const(m_names))
        all.append({n, {}, [this, n] { openFile(m_folder + u'/' + n); }});
    m_chooser = new Chooser(this, u"Go to a file"_s, all);
}

void Window::commands()
{
    QList<Choice> all;
    for (auto a : std::as_const(m_actions))
        all.append({QString(a->text()).remove(u'…'), a->shortcut().toString(QKeySequence::NativeText), [a] { a->trigger(); }});
    if (auto f = current())
        for (auto a : f->view->actionCollection()->actions()) {
            const auto text = KLocalizedString::removeAcceleratorMarker(a->text());
            if (a->isEnabled() && !a->menu() && !text.isEmpty() && std::none_of(all.cbegin(), all.cend(), [&](const Choice &c) { return c.text == text; }))
                all.append({text, a->shortcut().toString(QKeySequence::NativeText), [a = QPointer<QAction>(a)] { if (a) a->trigger(); }});
        }
    m_chooser = new Chooser(this, u"Type what you want to do"_s, all);
}

void Window::searchFor(const QString &words)
{
    m_found->clear();
    drop(m_searching, this);
    if (words.isEmpty() || m_folder.isEmpty()) {
        m_foundNote->setText(m_folder.isEmpty() ? u"Open a folder first."_s : QString());
        return;
    }
    saveAll(); // it looks at the disk
    m_foundNote->setText(u"Looking…"_s);
    auto process = m_searching = new QProcess(this);
    process->setWorkingDirectory(m_folder);
    connect(process, &QProcess::finished, this, [this, process] {
        int count = 0;
        const auto lines = process->readAllStandardOutput().split('\n');
        QTreeWidgetItem *top = nullptr;
        for (const auto &line : lines) {
            const auto o = QJsonDocument::fromJson(line).object();
            if (o[u"type"] != u"match"_s)
                continue;
            const auto d = o[u"data"].toObject();
            const auto path = QDir::cleanPath(m_folder + u'/' + d[u"path"].toObject()[u"text"].toString());
            if (!top || top->data(0, Qt::UserRole) != path) {
                top = new QTreeWidgetItem(m_found, {QDir(m_folder).relativeFilePath(path)});
                top->setData(0, Qt::UserRole, path);
                top->setExpanded(true);
            }
            const auto text = d[u"lines"].toObject()[u"text"].toString();
            const int number = d[u"line_number"].toInt();
            auto item = new QTreeWidgetItem(top, {QString::number(number) + u"  "_s + text.trimmed().left(200)});
            item->setData(0, Qt::UserRole, number - 1);
            // rg counts bytes, the editor counts letters
            const int bytes = d[u"submatches"].toArray().at(0).toObject()[u"start"].toInt();
            item->setData(0, Qt::UserRole + 1, int(QString::fromUtf8(text.toUtf8().left(bytes)).size()));
            if (++count == 1000)
                break;
        }
        m_foundNote->setText(count == 0 ? u"Nothing found."_s : count == 1000 ? u"The first 1000 places."_s : count == 1 ? u"1 place"_s : u"%1 places"_s.arg(count));
    });
    process->start(u"rg"_s, {u"--json"_s, u"--fixed-strings"_s, u"--smart-case"_s, u"--max-count"_s, u"200"_s, u"--max-filesize"_s, u"4M"_s, u"--sort"_s, u"path"_s, u"--"_s, words, u"."_s});
}

// ── problems and running ────────────────────────────────────────────────────
QString Window::fresh()
{
    const auto path = m_scratch.filePath(QString::number(++m_count));
    QDir().mkpath(path + u"/live"_s);
    return path;
}

void Window::check(File *file, bool asked)
{
    const auto path = file->document->url().toLocalFile();
    const auto language = Languages::find(m_languages, path);
    if (file->server && file->server->ready() && !asked)
        return; // it already tells us, and knows more
    if (!language || language->check.isEmpty() || (!language->live && !asked)) {
        if (asked)
            m_message->setText(u"There is no check for this kind of file."_s);
        return;
    }
    if (asked)
        saveAll();
    drop(file->checking, this);
    const auto out = fresh();
    const auto text = file->document->text();
    const auto vars = Languages::variables(path, m_folder, out, text);
    if (language->check.contains(u"$PROJECT") && vars[u"PROJECT"_s].isEmpty()) {
        m_message->setText(u"There is no .csproj project around this file."_s);
        return;
    }
    // A copy, so the check sees what you typed and not what was saved.
    QFile copy(vars[u"LIVE"_s]);
    if (!copy.open(QIODevice::WriteOnly))
        return;
    copy.write(text.toUtf8());
    copy.close();
    auto process = file->checking = new QProcess(this);
    auto environment = QProcessEnvironment::systemEnvironment();
    for (auto it = vars.cbegin(); it != vars.cend(); ++it)
        environment.insert(it.key(), it.value());
    environment.insert(u"LC_ALL"_s, u"C.UTF-8"_s);
    process->setProcessEnvironment(environment);
    process->setWorkingDirectory(vars[u"DIR"_s]);
    process->setProcessChannelMode(QProcess::MergedChannels);
    const auto done = [this, file, process, out, vars, language = *language, asked] {
        file->problems->set({});
        QList<Problem> here;
        const auto output = QString::fromUtf8(process->readAll());
        const auto all = Languages::problems(language, output, vars);
        for (const auto &p : all) {
            if (p.file == vars[u"FILE"_s])
                here << p;
        }
        if (here.isEmpty() && !all.isEmpty()) // the trouble is in a file this one uses
            for (auto p : all) {
                p.text = QFileInfo(p.file).fileName() + u", line "_s + QString::number(p.line + 1) + u": "_s + p.text;
                p.file = vars[u"FILE"_s];
                p.line = 0;
                p.column = -1;
                here << p;
            }
        file->problems->set(here);
        QDir(out).removeRecursively();
        file->checking = nullptr;
        process->deleteLater();
        showProblems();
        refresh();
        if (asked) {
            m_below->setCurrentIndex(0);
            m_below->show();
            if (here.isEmpty() && process->exitCode() != 0)
                m_message->setText(u"The check did not work: "_s + output.trimmed().section(u'\n', -1).left(200));
        }
    };
    connect(process, &QProcess::finished, this, done);
    connect(process, &QObject::destroyed, [out] { QDir(out).removeRecursively(); });
    QTimer::singleShot(60000, process, &QProcess::kill);
    process->start(u"bash"_s, {u"-c"_s, language->check});
    process->closeWriteChannel();
}

void Window::showProblems()
{
    m_list->clear();
    int count = 0, errors = 0;
    for (auto f : std::as_const(m_files)) {
        if (!f->problems)
            continue;
        for (const auto &p : f->problems->list()) {
            auto item = new QTreeWidgetItem(m_list, {p.text, QFileInfo(p.file).fileName() + u", line "_s + QString::number(p.line + 1)});
            item->setForeground(0, p.error ? QColor(0xff, 0x8a, 0xa1) : QColor(0xfd, 0xbc, 0x4b));
            item->setData(0, Qt::UserRole, p.file);
            item->setData(0, Qt::UserRole + 1, p.line);
            item->setData(0, Qt::UserRole + 2, qMax(0, p.column));
            ++count;
            errors += p.error;
        }
    }
    if (!count)
        new QTreeWidgetItem(m_list, {u"No problems found in the open files."_s});
    m_troubles->setText(count ? (errors == 1 ? u"1 error"_s : u"%1 errors"_s.arg(errors)) + (count == errors ? QString() : count - errors == 1 ? u", 1 warning"_s : u", %1 warnings"_s.arg(count - errors)) : u"No problems"_s);
    m_below->setTabText(0, count ? u"Problems (%1)"_s.arg(count) : u"Problems"_s);
}

File *Window::program(const Language *&language)
{
    auto file = current();
    language = file ? Languages::find(m_languages, file->document->url().toLocalFile()) : nullptr;
    // From a Java file that cannot be started by itself: the one you started before.
    static const QRegularExpression start(u"\\bvoid\\s+main\\s*\\("_s);
    if (language && language->name == u"Java" && !file->document->text().contains(start))
        if (auto last = of(m_lastProgram))
            file = last;
    if (!language || language->run.isEmpty()) {
        m_message->setText(u"The editor does not know how to run this kind of file."_s);
        return nullptr;
    }
    if (file->conflict) {
        m_message->setText(u"First choose which version of this file to keep."_s);
        return nullptr;
    }
    m_lastProgram = file->document->url().toLocalFile();
    saveAll();
    return file;
}

// Starts it in the Run tab, which stays open until you have read the end. $0 is
// src/foreground.cpp: without it no key can be read after Python's debugger.
bool Window::inTerminal(const QStringList &command, const QString &folder)
{
    m_below->setCurrentWidget(m_run);
    m_below->show();
    const bool started = m_run->start(QStringList{u"bash"_s, u"-c"_s,
                                      u"exec 3>&2 2>/dev/null\n\"$@\" 2>&3\ncode=$?\n\"$0\"\n" // bash itself keeps quiet about a stopped program
                                      "if [ $code = 0 ]; then printf '\\n\\033[32mFinished.\\033[0m Press a key to close.'\n"
                                      "elif [ $code = 137 ] || [ $code = 143 ]; then printf '\\nStopped. Press a key to close.'\n"
                                      "else printf '\\n\\033[31mStopped with code %s.\\033[0m Press a key to close.' $code; fi\nread -rsn1"_s, QCoreApplication::applicationDirPath() + u"/genesis-foreground"_s} + command, folder);
    if (!started)
        m_message->setText(u"The terminal could not be opened."_s);
    return started;
}

static QStringList with(const QMap<QString, QString> &vars, const QString &script)
{
    QStringList command{u"env"_s};
    for (auto it = vars.cbegin(); it != vars.cend(); ++it)
        command << it.key() + u'=' + it.value();
    return command << u"bash"_s << u"-c"_s << script;
}

void Window::run()
{
    const Language *language = nullptr;
    auto file = program(language);
    if (!file)
        return;
    stop();
    const auto vars = Languages::variables(m_lastProgram, m_folder, fresh(), file->document->text());
    if (language->run.contains(u"$PROJECT") && vars[u"PROJECT"_s].isEmpty()) {
        m_message->setText(u"There is no .csproj project around this file."_s);
        return;
    }
    inTerminal(with(vars, language->run), vars[u"DIR"_s]);
}

// ── debugging ───────────────────────────────────────────────────────────────
void Window::go()
{
    if (m_debugger->state() == Debugger::Paused)
        return m_debugger->resume();
    if (m_debugger->state() != Debugger::Off)
        return;
    const auto file = current();
    const auto language = file ? Languages::find(m_languages, file->document->url().toLocalFile()) : nullptr;
    language && !language->debug.isEmpty() && !m_debugger->breaks().isEmpty() ? debug() : run();
}

void Window::stop()
{
    ++m_attempt;
    drop(m_building, this);
    if (m_debugger->state() == Debugger::Off)
        return m_run->end();
    m_debugger->stop();
}

void Window::toggleBreak()
{
    using D = KTextEditor::Document;
    auto file = current();
    if (!file || !(file->document->editableMarks() & D::BreakpointActive)) {
        m_message->setText(u"This kind of file cannot be debugged here."_s);
        return;
    }
    const int line = file->view->cursorPosition().line();
    file->document->mark(line) & D::BreakpointActive ? file->document->removeMark(line, D::BreakpointActive) : file->document->addMark(line, D::BreakpointActive);
}

void Window::showBreaks(File *file)
{
    using D = KTextEditor::Document;
    const auto lines = m_debugger->breaks().value(file->document->url().toLocalFile());
    for (int i = 0; i < file->document->lines(); ++i)
        if (file->document->mark(i) & D::BreakpointActive && !lines.contains(i))
            file->document->removeMark(i, D::BreakpointActive);
    for (const int line : lines)
        if (line < file->document->lines())
            file->document->addMark(line, D::BreakpointActive);
}

void Window::explain(const QString &trouble)
{
    m_debugger->stop();
    m_message->setText(trouble);
    m_console->say(trouble + u'\n', "#f7768e");
    m_below->setCurrentWidget(m_console);
    m_below->show();
}

void Window::debug()
{
    const Language *language = nullptr;
    auto file = program(language);
    if (!file)
        return;
    if (language->debug.isEmpty())
        return run();
    stop();
    m_run->end();
    const auto vars = Languages::variables(m_lastProgram, m_folder, fresh(), file->document->text());
    if (language->build.contains(u"$PROJECT") && vars[u"PROJECT"_s].isEmpty()) {
        m_message->setText(u"There is no .csproj project around this file."_s);
        return;
    }
    m_console->clear();
    m_looked = false;
    m_debugger->prepare();
    m_message->setText(u"Starting…"_s);
    if (language->build.isEmpty())
        return hold(*language, vars);
    auto process = m_building = new QProcess(this);
    process->setProcessChannelMode(QProcess::MergedChannels);
    process->setWorkingDirectory(vars[u"DIR"_s]);
    connect(process, &QProcess::finished, this, [this, process, language = *language, vars, file = QPointer(file->document)](int code) {
        m_building = nullptr;
        process->deleteLater();
        if (code == 0)
            return hold(language, vars);
        const auto output = QString::fromUtf8(process->readAll());
        m_console->say(output);
        explain(u"It has errors, so it was not started."_s);
        for (const auto &p : Languages::problems(language, output, vars))
            if (p.error) {
                openFile(p.file, p.line, qMax(0, p.column));
                break;
            }
    });
    const auto command = with(vars, language->build);
    process->start(command.first(), command.mid(1));
    process->closeWriteChannel();
}

void Window::hold(const Language &language, const QMap<QString, QString> &vars)
{
    if (language.debug == u"python") {
        const QFileInfo own(vars[u"ROOT"_s] + u"/.venv/bin/python"_s); // the project's own Python
        return m_debugger->start({u"debugpy-adapter"_s}, u"launch"_s,
                                 {{u"type"_s, u"python"_s}, {u"name"_s, u"Python"_s}, {u"program"_s, vars[u"FILE"_s]}, {u"cwd"_s, vars[u"DIR"_s]}, {u"python"_s, QJsonArray{own.isExecutable() ? own.filePath() : u"python3"_s}},
                                  {u"console"_s, u"integratedTerminal"_s}, {u"justMyCode"_s, true}});
    }

    if (language.debug == u"dotnet") {
        // It starts in the terminal and waits there until the debugger holds it (data/wait.cs).
        auto own = vars;
        const auto note = vars[u"OUT"_s] + u"/number"_s;
        own[u"GENESIS_WAIT"_s] = note;
        own[u"DOTNET_STARTUP_HOOKS"_s] = QString::fromLatin1(GENESIS_SHARP_WAIT);
        if (!inTerminal(with(own, language.start), vars[u"DIR"_s]))
            return m_debugger->stop();
        auto look = new QTimer(this);
        look->setInterval(30);
        connect(look, &QTimer::timeout, this, [this, look, note, attempt = m_attempt, tries = 0]() mutable {
            QFile file(note);
            const bool there = file.open(QIODevice::ReadOnly);
            if (attempt == m_attempt && !there && ++tries < 700)
                return;
            look->deleteLater();
            look->stop();
            if (attempt != m_attempt)
                return;
            if (!there)
                return explain(u"The program did not start."_s);
            m_debugger->start({u"netcoredbg"_s, u"--interpreter=vscode"_s}, u"attach"_s,
                              {{u"type"_s, u"coreclr"_s}, {u"processId"_s, file.readAll().trimmed().toInt()}, {u"justMyCode"_s, true}});
        });
        return look->start();
    }

    // Java: the language server has the debugger inside.
    Server *server = nullptr;
    for (auto f : std::as_const(m_files))
        if (f->server && f->server->language().debug == language.debug)
            server = f->server;
    if (!server)
        return explain(u"Debugging Java needs its language support, and that is not running for this folder."_s);
    const auto start = [this, server, vars, attempt = m_attempt] {
        const QJsonObject launch{{u"type"_s, u"java"_s}, {u"name"_s, u"Java"_s}, {u"mainClass"_s, vars[u"CLASS"_s]}, {u"classPaths"_s, QJsonArray{vars[u"OUT"_s]}}, {u"modulePaths"_s, QJsonArray()},
                                 {u"sourcePaths"_s, QJsonArray{vars[u"SRC"_s]}}, {u"cwd"_s, vars[u"DIR"_s]}, {u"console"_s, u"integratedTerminal"_s},
                                 {u"javaExec"_s, QStandardPaths::findExecutable(u"java"_s)}, {u"shortenCommandLine"_s, u"none"_s},
                                 {u"stepFilters"_s, QJsonObject{{u"skipClasses"_s, QJsonArray{u"$JDK"_s}}, {u"skipSynthetics"_s, true}}}};
        server->ask(u"workspace/executeCommand"_s, {{u"command"_s, u"vscode.java.startDebugSession"_s}, {u"arguments"_s, QJsonArray()}}, [this, launch, attempt](const QJsonValue &port) {
            if (attempt != m_attempt)
                return;
            port.toInt() ? m_debugger->start(port.toInt(), u"launch"_s, launch) : explain(u"The Java debugger did not start."_s);
        });
    };
    if (server->ready())
        return start();
    m_message->setText(u"Java is still reading your project. It starts right after."_s);
    connect(server, &Server::changed, m_debugger, [this, server, start, attempt = m_attempt] {
        if (attempt == m_attempt && server->ready())
            start();
    }, Qt::SingleShotConnection);
}

// The buttons beside the green one while something is held.
QWidget *Window::steps()
{
    auto all = new QWidget;
    all->setObjectName(u"steps"_s);
    auto row = new QHBoxLayout(all);
    row->setContentsMargins(0, 0, 0, 0);
    row->setSpacing(0);
    const auto add = [&](const QString &icon, const char *color, const QString &hint, auto act) {
        auto b = new QToolButton;
        b->setIcon(drawn(icon, color));
        b->setIconSize({18, 18});
        b->setToolTip(hint);
        b->setAccessibleName(hint);
        b->setFocusPolicy(Qt::NoFocus);
        connect(b, &QToolButton::clicked, this, act);
        row->addWidget(b);
        b->hide();
        m_stepButtons << b;
    };
    add(u"continue"_s, "#7aa2f7", u"Continue (F5)"_s, [this] { go(); });
    add(u"pause"_s, "#7aa2f7", u"Pause (F6)"_s, [this] { m_debugger->pause(); });
    add(u"over"_s, "#7aa2f7", u"Step over (F10)"_s, [this] { m_debugger->resume(u"next"_s); });
    add(u"into"_s, "#7aa2f7", u"Step into (F11)"_s, [this] { m_debugger->resume(u"stepIn"_s); });
    add(u"out"_s, "#7aa2f7", u"Step out (Shift+F11)"_s, [this] { m_debugger->resume(u"stepOut"_s); });
    add(u"restart"_s, "#9ece6a", u"Restart (Ctrl+Shift+F5)"_s, [this] { debug(); });
    add(u"stop"_s, "#f7768e", u"Stop (Shift+F5)"_s, [this] { stop(); });
    row->addWidget(m_runButton);

    connect(m_debugger, &Debugger::terminal, this, [this](const QStringList &command, const QString &folder, const QJsonObject &environment) {
        QStringList whole{u"env"_s};
        for (auto it = environment.begin(); it != environment.end(); ++it)
            if (it.value().isString())
                whole << it.key() + u'=' + it.value().toString();
        inTerminal(whole + command, folder.isEmpty() ? m_folder : folder);
    });
    connect(m_debugger, &Debugger::failed, this, &Window::explain);
    connect(m_debugger, &Debugger::stopped, this, &Window::stands);
    connect(m_debugger, &Debugger::chosen, this, [this] {
        const auto frame = m_debugger->frames().value(m_debugger->frame());
        for (auto f : std::as_const(m_files))
            if (f->title.isEmpty())
                for (const auto m : f->document->marks().values())
                    if (m->type & KTextEditor::Document::Execution)
                        f->document->removeMark(m->line, KTextEditor::Document::Execution);
        if (frame.file.isEmpty())
            return;
        if (auto f = openFile(frame.file, frame.line, 0)) {
            f->view->setCursorPosition({frame.line, qMax(0, int(f->document->line(frame.line).size() - f->document->line(frame.line).trimmed().size()))});
            f->document->addMark(frame.line, KTextEditor::Document::Execution);
        }
    });
    connect(m_debugger, &Debugger::changed, this, [this, all] {
        const auto state = m_debugger->state();
        for (int i = 0; i < m_stepButtons.size(); ++i) {
            m_stepButtons[i]->setVisible(state != Debugger::Off && (i != (state == Debugger::Paused ? 1 : 0)));
            m_stepButtons[i]->setEnabled(i > 4 || state == Debugger::Paused || (i == 1 && state == Debugger::Running));
        }
        m_runButton->setVisible(state == Debugger::Off);
        // The tab row does not notice by itself that its corner has another size.
        all->adjustSize();
        QResizeEvent again(m_tabs->size(), m_tabs->size());
        QCoreApplication::sendEvent(m_tabs, &again);
        if (state != Debugger::Paused)
            for (auto f : std::as_const(m_files))
                for (const auto m : f->document->marks().values())
                    if (m->type & KTextEditor::Document::Execution)
                        f->document->removeMark(m->line, KTextEditor::Document::Execution);
        m_message->setText(state == Debugger::Starting ? u"Starting…"_s : state == Debugger::Running ? u"Running"_s : state == Debugger::Paused ? u"Paused"_s : QString());
        if (state == Debugger::Running)
            m_run->setFocus(); // so that you can answer when it asks for input
        refresh();
    });
    return all;
}

void Window::stands(const QString &why)
{
    if (!std::exchange(m_looked, true)) {
        m_side->setCurrentIndex(3);
        m_side->show();
        refresh();
    }
    if (!why.isEmpty()) {
        m_console->say(why + u'\n', "#f7768e");
        m_below->setCurrentWidget(m_console);
        m_below->show();
    }
    m_message->setText(why.isEmpty() ? u"Paused"_s : why.section(u'\n', 0, 0).left(200));
    activateWindow();
}

void Window::shell()
{
    if (m_below->isVisible() && m_below->currentWidget() == m_shell && m_shell->running())
        return m_below->hide();
    m_below->setCurrentWidget(m_shell);
    m_below->show();
    if (!m_shell->running())
        m_shell->start({qEnvironmentVariable("SHELL", u"bash"_s)}, m_folder.isEmpty() ? QDir::homePath() : m_folder);
    m_shell->setFocus();
}

void Window::showClaude(bool ask)
{
    if (m_folder.isEmpty()) {
        m_message->setText(u"Open a folder first. Claude works in that folder."_s);
        return;
    }
    if (QStandardPaths::findExecutable(u"claude"_s).isEmpty()) {
        m_message->setText(u"Claude Code is not installed."_s);
        return;
    }
    saveAll();
    const bool started = !m_claude->running();
    m_claude->show();
    if (started)
        m_claude->start({u"claude"_s}, m_folder);
    refresh();
    m_claude->setFocus();
    auto file = current();
    if (!ask || !file)
        return;
    auto about = u'@' + QDir(m_folder).relativeFilePath(file->document->url().toLocalFile());
    const auto range = file->view->selection() ? file->view->selectionRange() : KTextEditor::Range(file->view->cursorPosition(), file->view->cursorPosition());
    about += u"#L%1-%2 "_s.arg(range.start().line() + 1).arg(range.end().line() + 1);
    // It needs a moment before it listens. You write the question and press Enter yourself.
    QTimer::singleShot(started ? 2500 : 0, m_claude, [this, about] { m_claude->type(about); });
}

// ── what the language servers know ───────────────────────────────────────────
static bool yours(const QString &folder)
{
    const auto home = QDir::homePath();
    return folder.startsWith(home + u'/') && !folder.startsWith(home + u"/Downloads"_s);
}

// ── Roblox ──────────────────────────────────────────────────────────────────
QStringList Window::projects() const
{
    QStringList all;
    for (const auto &n : m_names)
        if (n.endsWith(u".project.json"))
            all << m_folder + u'/' + n;
    return all;
}

// Keeps the map of the game and the button in the status bar right.
void Window::roblox()
{
    const auto all = projects();
    const auto served = m_rojo->served();
    m_studio->setVisible(!all.isEmpty() || !served.isEmpty());
    m_studio->setText(served.isEmpty() ? u"Rojo: off"_s : (m_rojo->port() ? u"Rojo: %1"_s : u"Rojo: %1 (starting…)"_s).arg(Rojo::name(served)));
    m_studio->setToolTip(served.isEmpty() ? u"Sync a project with Roblox Studio"_s : u"%1\nPort %2"_s.arg(served).arg(m_rojo->port()));
    m_studio->setProperty("on", m_rojo->port() > 0);
    m_studio->style()->polish(m_studio);
    const auto file = current();
    if (std::none_of(m_files.cbegin(), m_files.cend(), [](File *f) { return f->server && f->server->language().id == u"luau"; }))
        return m_rojo->follow({}); // nobody asks for the map
    if (!file || !file->server || file->server->language().id != u"luau")
        return;
    bool above = false;
    const auto mine = Rojo::nearest(all, file->document->url().toLocalFile(), &above);
    // Code that several games share belongs to the one you were just in.
    if (!mine.isEmpty() && (above || !all.contains(m_rojo->followed())))
        m_rojo->follow(mine);
}

QJsonObject Window::withMap(QJsonObject settings) const
{
    if (!QFileInfo::exists(m_rojo->map()))
        return settings;
    auto luau = settings[u"luau-lsp"_s].toObject();
    auto map = luau[u"sourcemap"_s].toObject();
    map[u"sourcemapFile"_s] = m_rojo->map();
    luau[u"sourcemap"_s] = map;
    settings[u"luau-lsp"_s] = luau;
    return settings;
}

void Window::mapped()
{
    for (auto s : std::as_const(m_servers))
        if (s->language().id == u"luau")
            s->configure(withMap(s->language().settings));
}

void Window::sync()
{
    QList<Choice> all;
    const auto served = m_rojo->served();
    if (!served.isEmpty())
        all.append({u"Stop syncing "_s + Rojo::name(served), {}, [this] {
            m_rojo->stop();
            m_message->setText(u"Syncing stopped. What is in Studio stays there."_s);
        }});
    for (const auto &p : projects())
        if (p != served)
            all.append({u"Sync "_s + Rojo::name(p), p.mid(m_folder.size() + 1), [this, p] { m_rojo->serve(p); }});
    if (all.isEmpty()) {
        m_message->setText(u"There is no Rojo project (default.project.json) in this folder."_s);
        return;
    }
    m_chooser = new Chooser(this, u"Roblox Studio takes over what is in the project you choose"_s, all);
}

void Window::attach(File *file)
{
    const auto language = Languages::find(m_languages, file->document->url().toLocalFile());
    if (!language || language->server.isEmpty() || m_folder.isEmpty() || m_folder == QDir::homePath())
        return;
    // Understanding a C# or Java project runs its build files. Never for something just downloaded.
    if (language->project && !yours(m_folder))
        return;
    auto &server = m_servers[language->server];
    if (!server) {
        auto own = *language;
        if (own.debug == u"java" && QFileInfo::exists(QString::fromLatin1(GENESIS_JAVA_DEBUG)))
            own.settings[u"bundles"_s] = QJsonArray{QString::fromLatin1(GENESIS_JAVA_DEBUG)};
        if (own.id == u"luau")
            own.settings = withMap(own.settings);
        server = new Server(own, m_folder, this);
        connect(server, &Server::changed, this, [this, s = server] {
            for (auto f : std::as_const(m_files))
                if (f->server == s)
                    drop(f->checking, this);
            refresh();
        });
        connect(server, &Server::problems, this, [this](const QString &path, const QList<Problem> &list) {
            if (auto f = of(path); f && f->server) {
                auto here = list;
                for (auto &p : here)
                    p.file = path;
                f->problems->set(here);
                showProblems();
                refresh();
            }
        });
        connect(server, &Server::edit, this, &Window::apply);
        connect(server, &Server::stopped, this, [this, s = server, name = language->name] {
            for (auto f : std::as_const(m_files))
                if (f->server == s) {
                    delete f->smart;
                    f->smart = nullptr;
                    f->server = nullptr;
                    f->pause->start(); // back to the simple check
                }
            m_servers.remove(m_servers.key(s));
            s->deleteLater();
            m_message->setText(u"Suggestions for %1 stopped working. Open the file again to restart them."_s.arg(name));
        });
    }
    file->server = server;
    server->add(file->document);
    file->smart = new Smart(file->view, server, file->problems);
    file->smart->value = [this](const QString &name, const std::function<void(const QString &)> &answer) {
        if (m_debugger->state() != Debugger::Paused)
            return false;
        m_debugger->evaluate(name, u"hover"_s, [answer](const QJsonObject &body, const QString &error) { answer(error.isEmpty() ? body[u"result"].toString() : QString()); });
        return true;
    };
}

void Window::detach(File *file)
{
    delete file->smart;
    file->smart = nullptr;
    auto server = std::exchange(file->server, nullptr);
    if (!server)
        return;
    server->remove(file->document);
    if (std::none_of(m_files.cbegin(), m_files.cend(), [server](File *f) { return f->server == server; })) {
        m_servers.remove(m_servers.key(server)); // nobody needs its memory now
        delete server;
    }
}

void Window::jump(const QJsonValue &place)
{
    const auto uri = QUrl(place[u"uri"].toString(place[u"targetUri"].toString()));
    if (!uri.isLocalFile()) {
        m_message->setText(u"That is inside a library, not in your files."_s);
        return;
    }
    if (auto f = current())
        m_before.append({f->document->url().toLocalFile(), f->view->cursorPosition()});
    const auto at = Server::cursor((place[u"range"].isObject() ? place[u"range"] : place[u"targetSelectionRange"])[u"start"]);
    openFile(uri.toLocalFile(), at.line(), at.column());
}

void Window::back()
{
    if (m_before.isEmpty())
        return;
    const auto [path, at] = m_before.takeLast();
    openFile(path, at.line(), at.column());
}

// Runs what with the open file, or says why it cannot.
static File *asks(File *file, QLabel *say)
{
    if (file && file->server && file->server->ready())
        return file;
    say->setText(file && file->server ? u"Still reading your project. Try again in a moment."_s : u"This needs language support, and this file has none."_s);
    return nullptr;
}

void Window::definition()
{
    if (auto f = asks(current(), m_message))
        f->server->ask(u"textDocument/definition"_s, f->document, f->view->cursorPosition(), [this](const QJsonValue &r) {
            const auto place = r.isArray() ? r.toArray().at(0) : r;
            place.isObject() ? jump(place) : m_message->setText(u"No definition found."_s);
        });
}

void Window::references()
{
    auto f = asks(current(), m_message);
    if (!f)
        return;
    f->server->ask(u"textDocument/references"_s, f->document, f->view->cursorPosition(), [this](const QJsonValue &r) {
        m_found->clear();
        QMap<QString, QTreeWidgetItem *> tops;
        for (const auto &v : r.toArray()) {
            const auto path = QUrl(v[u"uri"].toString()).toLocalFile();
            auto &top = tops[path];
            if (!top) {
                top = new QTreeWidgetItem(m_found, {QDir(m_folder).relativeFilePath(path)});
                top->setData(0, Qt::UserRole, path);
                top->setExpanded(true);
            }
            const auto at = Server::cursor(v[u"range"][u"start"]);
            QString text;
            if (auto open = of(path))
                text = open->document->line(at.line());
            else if (QFile file(path); file.open(QIODevice::ReadOnly))
                text = QString::fromUtf8(file.readAll().split('\n').value(at.line()));
            auto item = new QTreeWidgetItem(top, {QString::number(at.line() + 1) + u"  "_s + text.trimmed().left(200)});
            item->setData(0, Qt::UserRole, at.line());
            item->setData(0, Qt::UserRole + 1, at.column());
        }
        m_foundNote->setText(u"Used in %1 places"_s.arg(r.toArray().size()));
        m_side->setCurrentIndex(1);
        m_side->show();
        refresh();
    }, {{u"context"_s, QJsonObject{{u"includeDeclaration"_s, true}}}});
}

void Window::rename(const QString &given)
{
    auto f = asks(current(), m_message);
    if (!f)
        return;
    const auto at = f->view->cursorPosition();
    const auto old = f->document->wordAt(at);
    const auto name = given.isEmpty() ? QInputDialog::getText(this, u"Rename everywhere"_s, u"New name for “%1”"_s.arg(old), QLineEdit::Normal, old).trimmed() : given;
    if (name.isEmpty() || name == old)
        return;
    f->server->ask(u"textDocument/rename"_s, f->document, at, [this](const QJsonValue &r) {
        r.isObject() ? apply(r.toObject()) : m_message->setText(u"That cannot be renamed."_s);
    }, {{u"newName"_s, name}});
}

static void edit(KTextEditor::Document *document, const QJsonArray &edits)
{
    QList<QPair<KTextEditor::Range, QString>> all;
    for (const auto &e : edits)
        all.append({Server::range(e[u"range"]), e[u"newText"].toString()});
    std::stable_sort(all.begin(), all.end(), [](const auto &a, const auto &b) { return a.first.start() > b.first.start(); });
    KTextEditor::Document::EditingTransaction together(document);
    for (const auto &[range, text] : std::as_const(all))
        document->replaceText(range, text);
}

void Window::apply(const QJsonObject &change)
{
    QMap<QString, QJsonArray> files;
    const auto plain = change[u"changes"].toObject();
    for (auto it = plain.begin(); it != plain.end(); ++it)
        files[QUrl(it.key()).toLocalFile()] = it.value().toArray();
    for (const auto &d : change[u"documentChanges"].toArray())
        if (d[u"edits"].isArray())
            files[QUrl(d[u"textDocument"][u"uri"].toString()).toLocalFile()] = d[u"edits"].toArray();
    auto before = current();
    int count = 0;
    for (auto it = files.cbegin(); it != files.cend(); ++it) {
        // Only your own files, whatever the server says. They open, so you see it and can undo it.
        if (!it.key().startsWith(m_folder + u'/'))
            continue;
        if (auto f = openFile(it.key())) {
            edit(f->document, it.value());
            count += it.value().size();
        }
    }
    if (before)
        m_tabs->setCurrentWidget(before->view);
    m_message->setText(u"Changed %1 places in %2 files."_s.arg(count).arg(files.size()));
}

void Window::format()
{
    auto f = asks(current(), m_message);
    if (!f)
        return;
    f->server->ask(u"textDocument/formatting"_s, f->document, KTextEditor::Cursor::invalid(), [this, document = QPointer(f->document), revision = f->document->revision()](const QJsonValue &r) {
        if (!document || document->revision() != revision)
            return;
        r.isArray() ? edit(document, r.toArray()) : m_message->setText(u"This language has no formatter here."_s);
    }, {{u"options"_s, Server::options(f->document->configValue(u"indent-width"_s).toInt(), f->document->configValue(u"replace-tabs"_s).toBool())}});
}

void Window::symbols()
{
    auto f = asks(current(), m_message);
    if (!f)
        return;
    f->server->ask(u"textDocument/documentSymbol"_s, f->document, KTextEditor::Cursor::invalid(), [this, path = f->document->url().toLocalFile()](const QJsonValue &r) {
        QList<Choice> all;
        const auto walk = [&](const auto &self, const QJsonArray &list, int depth) -> void {
            for (const auto &s : list) {
                const auto at = Server::cursor((s[u"selectionRange"].isObject() ? s[u"selectionRange"] : s[u"location"][u"range"])[u"start"]);
                all.append({QString(depth * 3, u' ') + s[u"name"].toString(), QString::number(at.line() + 1), [this, path, at] { openFile(path, at.line(), at.column()); }});
                self(self, s[u"children"].toArray(), depth + 1);
            }
        };
        walk(walk, r.toArray(), 0);
        m_chooser = new Chooser(this, u"Go to a class or method"_s, all);
    });
}

void Window::showText(const QString &title, const QString &text)
{
    File *file = nullptr;
    for (auto f : std::as_const(m_files))
        if (f->title == title)
            file = f;
    if (!file) {
        file = new File;
        file->title = title;
        file->document = KTextEditor::Editor::instance()->createDocument(this);
        file->view = file->document->createView(this);
        file->problems = new Problems(file->document);
        file->view->registerInlineNoteProvider(file->problems);
        file->pause = new QTimer(file->view);
        look(file);
        m_files << file;
        m_tabs->addTab(file->view, drawn(u"git"_s), title);
        keys(file);
    }
    file->document->setReadWrite(true);
    file->document->setText(text);
    file->document->setModified(false);
    file->document->setHighlightingMode(u"Diff"_s);
    file->document->setReadWrite(false);
    m_middle->setCurrentIndex(1);
    m_tabs->setCurrentWidget(file->view);
    refresh();
}

// The keys you know from VS Code. Where the window uses a key, the engine lets go of it.
void Window::keys(File *file)
{
    static const QMap<QString, QString> same{
        {u"tools_toggle_comment"_s, u"Ctrl+/"_s}, {u"edit_find_multicursor_next_occurrence"_s, u"Ctrl+D"_s}, {u"edit_find_multicursor_all_occurrences"_s, u"Ctrl+Shift+L"_s},
        {u"delete_line"_s, u"Ctrl+Shift+K"_s}, {u"tools_scripts_duplicateLinesDown"_s, u"Shift+Alt+Down"_s}, {u"tools_scripts_duplicateLinesUp"_s, u"Shift+Alt+Up"_s}, {u"tools_scripts_moveLinesUp"_s, u"Alt+Up"_s}, {u"tools_scripts_moveLinesDown"_s, u"Alt+Down"_s}, {u"edit_create_multi_cursor_up"_s, u"Ctrl+Alt+Up"_s},
        {u"edit_create_multi_cursor_down"_s, u"Ctrl+Alt+Down"_s}, {u"edit_replace"_s, u"Ctrl+H"_s}, {u"go_goto_line"_s, u"Ctrl+G"_s}, {u"tools_invoke_code_completion"_s, u"Ctrl+Space"_s},
        {u"tools_indent"_s, u"Ctrl+]"_s}, {u"tools_unindent"_s, u"Ctrl+["_s}, {u"newline_below"_s, u"Ctrl+Return"_s}, {u"newline_above"_s, u"Ctrl+Shift+Return"_s},
        {u"to_matching_bracket"_s, u"Ctrl+Shift+\\"_s}, {u"file_save"_s, u"Ctrl+S"_s}, {u"edit_undo"_s, u"Ctrl+Z"_s}, {u"edit_find"_s, u"Ctrl+F"_s}};
    QSet<QKeySequence> taken;
    for (auto a : std::as_const(m_actions))
        if (!a->shortcut().isEmpty())
            taken << a->shortcut();
    for (const auto &k : same)
        taken << QKeySequence(k);
    for (auto a : file->view->actionCollection()->actions()) {
        auto now = a->shortcuts();
        now.removeIf([&](const QKeySequence &k) { return taken.contains(k) || (k[0].keyboardModifiers() == Qt::ControlModifier && k[0].key() == Qt::Key_K); });
        if (same.contains(a->objectName()))
            now.prepend(QKeySequence(same[a->objectName()]));
        a->setShortcuts(now);
    }
    // Ctrl+click goes to the definition.
    for (auto w : file->view->findChildren<QWidget *>())
        if (w->inherits("KateViewInternal"))
            w->installEventFilter(this);
}

bool Window::eventFilter(QObject *object, QEvent *event)
{
    if (event->type() == QEvent::MouseButtonRelease) {
        const auto mouse = static_cast<QMouseEvent *>(event);
        if (object == m_tabs->tabBar() && mouse->button() == Qt::MiddleButton) {
            if (const int i = m_tabs->tabBar()->tabAt(mouse->pos()); i >= 0)
                Q_EMIT m_tabs->tabCloseRequested(i);
        } else if (object->inherits("KateViewInternal") && mouse->button() == Qt::LeftButton && mouse->modifiers() == Qt::ControlModifier) {
            QTimer::singleShot(0, this, [this] {
                if (auto f = current(); f && !f->view->selection())
                    definition();
            });
        }
    }
    return QMainWindow::eventFilter(object, event);
}

void Window::zoom(int step)
{
    m_size = qBound(8, m_size + step, 40);
    settings().writeEntry("size", m_size);
    for (auto f : std::as_const(m_files))
        f->view->setConfigValue(u"font"_s, QFont(u"JetBrainsMonoNL Nerd Font"_s, m_size));
}
