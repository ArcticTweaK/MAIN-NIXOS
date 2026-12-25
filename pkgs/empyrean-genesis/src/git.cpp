#include "git.h"
#include <QDir>
#include <QFile>
#include <QHeaderView>
#include <QLabel>
#include <QMenu>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QTreeWidget>
#include <QVBoxLayout>
using namespace Qt::StringLiterals;

Git::Git(QWidget *parent) : QWidget(parent)
{
    auto rows = new QVBoxLayout(this);
    rows->setContentsMargins(0, 0, 0, 0);
    auto title = new QLabel(u"Source Control"_s);
    title->setObjectName(u"sideTitle"_s);
    rows->addWidget(title);
    auto inset = new QVBoxLayout;
    inset->setContentsMargins(12, 0, 12, 0);
    inset->addWidget(m_head = new QLabel);
    m_head->setObjectName(u"quiet"_s);
    m_head->setWordWrap(true);
    inset->addWidget(m_message = new QPlainTextEdit);
    m_message->setPlaceholderText(u"What did you change?"_s);
    m_message->setFixedHeight(64);
    m_message->setTabChangesFocus(true);
    auto buttons = new QHBoxLayout;
    buttons->addWidget(m_commit = new QPushButton(u"Commit"_s), 1);
    m_commit->setObjectName(u"primary"_s);
    buttons->addWidget(m_pull = new QPushButton(u"Pull"_s));
    buttons->addWidget(m_push = new QPushButton(u"Push"_s));
    inset->addLayout(buttons);
    rows->addLayout(inset);
    rows->addWidget(m_list = new QTreeWidget, 1);
    m_list->setHeaderHidden(true);
    m_list->setRootIsDecorated(false);
    m_list->setColumnCount(2);
    m_list->header()->setStretchLastSection(false);
    m_list->header()->setSectionResizeMode(0, QHeaderView::Stretch);
    m_list->header()->setSectionResizeMode(1, QHeaderView::ResizeToContents);
    m_list->setContextMenuPolicy(Qt::CustomContextMenu);

    connect(m_commit, &QPushButton::clicked, this, [this] { commit(m_message->toPlainText().trimmed()); });
    connect(m_push, &QPushButton::clicked, this, [this] { work({u"push"_s}, u"Pushed."_s); });
    connect(m_pull, &QPushButton::clicked, this, [this] { work({u"pull"_s, u"--ff-only"_s}, u"Up to date."_s); });
    connect(m_list, &QTreeWidget::itemChanged, this, [this](QTreeWidgetItem *item, int column) {
        if (m_filling || column)
            return;
        const auto path = m_changes[item->data(0, Qt::UserRole).toInt()].path;
        run(item->checkState(0) == Qt::Checked ? QStringList{u"add"_s, u"--"_s, path} : QStringList{u"reset"_s, u"-q"_s, u"--"_s, path}, [this](int code, const QByteArray &, const QString &error) {
            if (code)
                Q_EMIT say(error);
            refresh();
        });
    });
    connect(m_list, &QTreeWidget::itemClicked, this, [this](QTreeWidgetItem *item) {
        const auto c = m_changes[item->data(0, Qt::UserRole).toInt()];
        const bool fresh = c.work == u'?';
        auto what = QStringList{u"diff"_s, u"--no-ext-diff"_s, u"--no-textconv"_s};
        what << (fresh ? QStringList{u"--no-index"_s, u"--"_s, u"/dev/null"_s, c.path} : QStringList{u"HEAD"_s, u"--"_s, c.path});
        run(what, [this, c](int, const QByteArray &out, const QString &) { Q_EMIT diff(QFileInfo(c.path).fileName() + u" (changes)"_s, QString::fromUtf8(out.left(4'000'000))); });
    });
    connect(m_list, &QWidget::customContextMenuRequested, this, [this](const QPoint &at) {
        const auto item = m_list->itemAt(at);
        if (!item)
            return;
        const auto c = m_changes[item->data(0, Qt::UserRole).toInt()];
        QMenu menu;
        menu.addAction(u"Throw these changes away…"_s, this, [this, c] { discard(c); });
        menu.exec(m_list->viewport()->mapToGlobal(at));
    });
}

Git::~Git()
{
    // What still runs may finish, but has nobody to report to.
    for (auto p : findChildren<QProcess *>()) {
        p->disconnect(this);
        p->setParent(nullptr);
        connect(p, &QProcess::finished, p, &QObject::deleteLater);
    }
}

void Git::run(const QStringList &arguments, const Done &done)
{
    auto p = new QProcess(this);
    p->setWorkingDirectory(m_root.isEmpty() ? m_folder : m_root);
    auto environment = QProcessEnvironment::systemEnvironment();
    environment.insert(u"GIT_TERMINAL_PROMPT"_s, u"0"_s); // it has no terminal to ask in
    environment.insert(u"GIT_OPTIONAL_LOCKS"_s, u"0"_s);
    environment.insert(u"LC_ALL"_s, u"C.UTF-8"_s);
    p->setProcessEnvironment(environment);
    connect(p, &QProcess::finished, this, [p, done](int code) {
        done(code, p->readAllStandardOutput(), QString::fromUtf8(p->readAllStandardError()).trimmed());
        p->deleteLater();
    });
    // A folder from someone else may name a program here. Looking must not run it.
    p->start(u"git"_s, QStringList{u"-c"_s, u"core.fsmonitor=false"_s} + arguments);
}

void Git::setFolder(const QString &folder)
{
    m_folder = folder;
    m_root.clear();
    m_message->clear();
    run({u"rev-parse"_s, u"--show-toplevel"_s}, [this, folder](int code, const QByteArray &out, const QString &) {
        if (folder != m_folder)
            return;
        m_root = code ? QString() : QString::fromUtf8(out).chopped(1);
        refresh();
    });
}

void Git::refresh()
{
    const int turn = ++m_turn;
    if (m_root.isEmpty())
        return show({});
    run({u"status"_s, u"--porcelain=v1"_s, u"-z"_s, u"-b"_s, u"--untracked-files=all"_s, u"--ignored=matching"_s}, [this, turn](int code, const QByteArray &out, const QString &) {
        if (turn == m_turn && !code)
            show(out);
    });
}

QList<Git::Change> Git::parse(const QByteArray &status, QString *branch)
{
    QList<Change> all;
    auto parts = status.split('\0');
    while (!parts.isEmpty()) {
        const auto line = QString::fromUtf8(parts.takeFirst());
        if (line.startsWith(u"## ")) {
            *branch = line.mid(3).section(u"..."_s, 0, 0);
            const auto far = line.indexOf(u" [");
            if (far > 0)
                *branch += u"  "_s + line.mid(far + 2).chopped(1);
        } else if (line.size() > 3) {
            all.append({line.mid(3), line[0], line[1]});
            if (line[0] == u'R' || line[0] == u'C')
                parts.takeFirst(); // the old name
        }
    }
    return all;
}

void Git::show(const QByteArray &status)
{
    m_branch.clear();
    m_changes = parse(status, &m_branch);
    m_letters.clear();
    m_ignored.clear();
    for (const auto &c : std::as_const(m_changes))
        if (c.staged == u'!')
            m_ignored << m_root + u'/' + (c.path.endsWith(u'/') ? c.path.chopped(1) : c.path);
    m_changes.removeIf([](const Change &c) { return c.staged == u'!'; });
    m_filling = true;
    m_list->clear();
    for (int i = 0; i < qMin(2000, int(m_changes.size())); ++i) {
        const auto &c = m_changes[i];
        const auto letter = c.work == u'?' ? QChar(u'U') : c.work != u' ' ? c.work : c.staged;
        m_letters[m_root + u'/' + c.path] = letter;
        auto item = new QTreeWidgetItem(m_list, {c.path, QString(letter)});
        item->setToolTip(0, c.path);
        item->setData(0, Qt::UserRole, i);
        const bool in = c.staged != u' ' && c.staged != u'?';
        item->setCheckState(0, in ? (c.work == u' ' ? Qt::Checked : Qt::PartiallyChecked) : Qt::Unchecked);
        item->setForeground(1, QColor(letter == u'U' || letter == u'A' ? 0x449dab : letter == u'D' ? 0x914c54 : 0x6183bb));
    }
    m_filling = false;
    const bool here = !m_root.isEmpty();
    m_head->setText(!here ? u"This folder is not in Git."_s : m_changes.isEmpty() ? m_branch + u"\nNothing changed."_s : m_branch + u"\nTick what goes in. No ticks means everything."_s);
    for (QWidget *w : std::initializer_list<QWidget *>{m_message, m_commit, m_push, m_pull})
        w->setVisible(here);
    m_commit->setEnabled(!m_changes.isEmpty());
    Q_EMIT changed();
}

void Git::work(const QStringList &arguments, const QString &after)
{
    Q_EMIT say(u"Working…"_s);
    m_push->setEnabled(false);
    m_pull->setEnabled(false);
    run(arguments, [this, after](int code, const QByteArray &, const QString &error) {
        m_push->setEnabled(true);
        m_pull->setEnabled(true);
        Q_EMIT say(code ? error.section(u'\n', -1) : after);
        if (code)
            QMessageBox::information(this, u"Git"_s, error.left(1500));
        refresh();
    });
}

void Git::commit(const QString &message)
{
    if (message.isEmpty()) {
        Q_EMIT say(u"First write what you changed."_s);
        m_message->setFocus();
        return;
    }
    const bool some = std::any_of(m_changes.cbegin(), m_changes.cend(), [](const Change &c) { return c.staged != u' ' && c.staged != u'?'; });
    const auto go = [this, message] {
        run({u"commit"_s, u"-m"_s, message}, [this](int code, const QByteArray &out, const QString &error) {
            if (code)
                QMessageBox::information(this, u"Commit"_s, (error.isEmpty() ? QString::fromUtf8(out) : error).left(1500));
            else
                m_message->clear();
            Q_EMIT say(code ? u"Nothing was committed."_s : u"Committed."_s);
            refresh();
        });
    };
    if (some)
        return go();
    run({u"add"_s, u"-A"_s}, [this, go](int code, const QByteArray &, const QString &error) { code ? Q_EMIT say(error) : go(); });
}

void Git::discard(const Change &c)
{
    const bool fresh = c.work == u'?';
    if (QMessageBox::warning(this, u"Throw changes away"_s,
                             fresh ? u"“%1” is new. Move it to the trash?"_s.arg(c.path) : u"Put “%1” back to the last commit? Your changes to it cannot be brought back."_s.arg(c.path),
                             QMessageBox::Yes | QMessageBox::Cancel, QMessageBox::Cancel)
        != QMessageBox::Yes)
        return;
    if (fresh) {
        if (!QFile::moveToTrash(m_root + u'/' + c.path))
            Q_EMIT say(u"It could not be moved to the trash."_s);
        return refresh();
    }
    run({u"restore"_s, u"--staged"_s, u"--worktree"_s, u"--source=HEAD"_s, u"--"_s, c.path}, [this](int code, const QByteArray &, const QString &error) {
        if (code)
            Q_EMIT say(error);
        refresh();
    });
}
