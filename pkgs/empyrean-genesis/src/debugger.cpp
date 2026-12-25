#include "debugger.h"
#include "wire.h"
#include <QFileInfo>
#include <QAction>
#include <QInputDialog>
#include <QKeyEvent>
#include <QHeaderView>
#include <QLabel>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QProcess>
#include <QPushButton>
#include <QSplitter>
#include <QTcpSocket>
#include <QTimer>
#include <QTreeWidget>
#include <QTreeWidgetItemIterator>
#include <QVBoxLayout>
using namespace Qt::StringLiterals;

static const bool Trace = qEnvironmentVariableIsSet("GENESIS_TRACE");

// ── the talk with the debugger ──────────────────────────────────────────────
Debugger::~Debugger()
{
    if (m_device)
        m_device->disconnect(this);
    if (auto p = qobject_cast<QProcess *>(m_device.data()); p && p->state() != QProcess::NotRunning) {
        write({{u"type"_s, u"request"_s}, {u"command"_s, u"disconnect"_s}, {u"arguments"_s, QJsonObject{{u"terminateDebuggee"_s, true}}}});
        if (!p->waitForFinished(700)) {
            p->kill();
            p->waitForFinished(300);
        }
    }
}

void Debugger::set(State state)
{
    if (state != Paused) {
        m_frames.clear();
        m_frame = 0;
    }
    if (std::exchange(m_state, state) != state)
        Q_EMIT changed();
}

void Debugger::prepare()
{
    stop();
    set(Starting);
}

void Debugger::start(const QStringList &adapter, const QString &request, const QJsonObject &arguments)
{
    auto process = new QProcess(this);
    connect(process, &QProcess::errorOccurred, this, [this, process, name = adapter.first()](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart && process == m_device) {
            hangUp();
            Q_EMIT failed(name + u" could not be started."_s);
        }
    });
    connect(process, &QProcess::finished, this, [this, process] {
        if (process != m_device)
            return;
        const auto last = QString::fromUtf8(process->readAllStandardError()).trimmed().section(u'\n', -1).left(300);
        const bool early = m_state == Starting;
        hangUp();
        if (early)
            Q_EMIT failed(u"The debugger stopped by itself. "_s + last);
    });
    process->start(adapter.first(), adapter.mid(1));
    talk(process, request, arguments);
}

void Debugger::start(int port, const QString &request, const QJsonObject &arguments)
{
    auto socket = new QTcpSocket(this);
    connect(socket, &QTcpSocket::disconnected, this, [this, socket] {
        if (socket == m_device)
            hangUp();
    });
    connect(socket, &QTcpSocket::errorOccurred, this, [this, socket] {
        if (socket == m_device && m_state == Starting) {
            hangUp();
            Q_EMIT failed(u"The debugger cannot be reached."_s);
        }
    });
    socket->connectToHost(u"127.0.0.1"_s, quint16(port));
    talk(socket, request, arguments);
}

void Debugger::talk(QIODevice *to, const QString &request, const QJsonObject &arguments)
{
    hangUp();
    m_device = to;
    set(Starting);
    connect(to, &QIODevice::readyRead, this, &Debugger::read);
    const auto begin = [this, request, arguments] {
        ask(u"initialize"_s,
            {{u"clientID"_s, u"empyrean"_s}, {u"adapterID"_s, arguments[u"type"]}, {u"pathFormat"_s, u"path"_s}, {u"linesStartAt1"_s, true}, {u"columnsStartAt1"_s, true},
             {u"supportsVariableType"_s, true}, {u"supportsRunInTerminalRequest"_s, true}},
            [this, request, arguments](const QJsonObject &can, const QString &) {
                m_can = can;
                ask(request, arguments, [this](const QJsonObject &, const QString &error) {
                    if (error.isEmpty())
                        return;
                    stop();
                    Q_EMIT failed(error);
                });
            });
    };
    auto socket = qobject_cast<QTcpSocket *>(to);
    socket && socket->state() != QAbstractSocket::ConnectedState ? void(connect(socket, &QTcpSocket::connected, this, begin)) : begin();
}

void Debugger::hangUp()
{
    ++m_turn;
    m_in.clear();
    m_held.clear();
    m_can = {};
    m_configured = false;
    m_answers.clear();
    if (auto device = m_device.data()) {
        m_device = nullptr;
        device->disconnect(this);
        if (auto p = qobject_cast<QProcess *>(device); p && p->state() != QProcess::NotRunning) {
            // Closing its input asks it to leave. It gets a moment to end your program too.
            connect(p, &QProcess::finished, p, &QObject::deleteLater);
            QTimer::singleShot(2000, p, &QProcess::kill);
            p->closeWriteChannel();
        } else {
            device->deleteLater();
        }
    }
    set(Off);
}

void Debugger::stop()
{
    if (m_device)
        ask(u"disconnect"_s, {{u"terminateDebuggee"_s, true}});
    if (auto socket = qobject_cast<QTcpSocket *>(m_device.data()))
        socket->flush();
    hangUp();
}

void Debugger::write(QJsonObject message)
{
    if (!m_device)
        return;
    message[u"seq"_s] = ++m_seq;
    if (Trace)
        qInfo().noquote() << "debug <-" << QJsonDocument(message).toJson(QJsonDocument::Compact).left(700);
    m_device->write(Wire::pack(message));
}

void Debugger::ask(const QString &command, const QJsonObject &arguments, const Answer &answer)
{
    if (answer)
        m_answers[m_seq + 1] = answer;
    write({{u"type"_s, u"request"_s}, {u"command"_s, command}, {u"arguments"_s, arguments}});
}

void Debugger::read()
{
    if (m_device)
        m_in += m_device->readAll();
    while (m_device) {
        const auto message = Wire::take(m_in);
        if (!message)
            return;
        if (Trace)
            qInfo().noquote() << "debug ->" << QJsonDocument(*message).toJson(QJsonDocument::Compact).left(700);
        receive(*message);
    }
}

void Debugger::receive(const QJsonObject &m)
{
    const auto type = m[u"type"];
    const auto body = m[u"body"].toObject();
    if (type == u"event"_s)
        return event(m[u"event"].toString(), body);
    if (type == u"response"_s) {
        const auto answer = m_answers.take(m[u"request_seq"].toInt());
        if (!answer)
            return;
        QString error;
        if (!m[u"success"].toBool()) {
            const auto e = body[u"error"].toObject();
            error = e[u"format"].toString(m[u"message"].toString(u"It did not work."_s));
            const auto words = e[u"variables"].toObject();
            for (auto it = words.begin(); it != words.end(); ++it)
                error.replace(u'{' + it.key() + u'}', it.value().toString());
        }
        return answer(body, error);
    }
    if (type != u"request"_s)
        return;
    const bool known = m[u"command"] == u"runInTerminal"_s;
    if (known) {
        const auto a = m[u"arguments"].toObject();
        QStringList command;
        for (const auto &part : a[u"args"].toArray())
            command << part.toString();
        Q_EMIT terminal(command, a[u"cwd"].toString(), a[u"env"].toObject());
    }
    write({{u"type"_s, u"response"_s}, {u"request_seq"_s, m[u"seq"]}, {u"command"_s, m[u"command"]}, {u"success"_s, known}, {u"body"_s, QJsonObject()}});
}

void Debugger::event(const QString &name, const QJsonObject &body)
{
    if (name == u"initialized") {
        m_configured = true;
        for (auto it = m_breaks.cbegin(); it != m_breaks.cend(); ++it)
            sendBreaks(it.key());
        QJsonArray filters; // stop where an error is about to end the program
        for (const auto &f : m_can[u"exceptionBreakpointFilters"].toArray())
            if (const auto id = f[u"filter"].toString(); id == u"uncaught" || id == u"user-unhandled")
                filters << id;
        ask(u"setExceptionBreakpoints"_s, {{u"filters"_s, filters}});
        ask(u"configurationDone"_s, {});
        set(Running);
    } else if (name == u"stopped") {
        const int thread = body[u"threadId"].toInt();
        m_held.removeAll(thread);
        m_held << thread;
        const auto reason = body[u"reason"].toString();
        m_why = reason == u"exception" ? body[u"text"].toString(body[u"description"].toString()) : QString();
        if (reason == u"exception" && m_can[u"supportsExceptionInfoRequest"].toBool()) {
            ask(u"exceptionInfo"_s, {{u"threadId"_s, thread}}, [this](const QJsonObject &info, const QString &error) {
                if (error.isEmpty()) {
                    const auto id = info[u"exceptionId"].toString(), text = info[u"description"].toString();
                    m_why = text.contains(id) ? text : id + u": "_s + text;
                }
                showThread();
            });
            return;
        }
        showThread();
    } else if (name == u"thread" && body[u"reason"] == u"exited"_s) {
        m_held.removeAll(body[u"threadId"].toInt());
    } else if (name == u"output") {
        const auto kind = body[u"category"].toString();
        if (kind != u"telemetry")
            Q_EMIT output(body[u"output"].toString(), kind == u"stderr" || kind == u"important");
    } else if (name == u"terminated") {
        stop();
    }
}

void Debugger::showThread()
{
    if (m_held.isEmpty())
        return set(Running);
    ask(u"stackTrace"_s, {{u"threadId"_s, m_held.last()}, {u"startFrame"_s, 0}, {u"levels"_s, 80}}, [this, turn = ++m_turn](const QJsonObject &body, const QString &) {
        if (turn != m_turn)
            return;
        QList<Frame> frames;
        for (const auto &v : body[u"stackFrames"].toArray()) {
            const auto path = v[u"source"][u"path"].toString();
            frames.append({v[u"id"].toInt(), v[u"name"].toString(), QFileInfo(path).isFile() ? QFileInfo(path).canonicalFilePath() : QString(), qMax(0, v[u"line"].toInt() - 1)});
        }
        m_state = Paused;
        m_frames = frames;
        m_frame = 0;
        while (m_frame < frames.size() - 1 && frames[m_frame].file.isEmpty())
            ++m_frame; // into your code
        if (!frames.isEmpty() && frames[m_frame].file.isEmpty())
            m_frame = 0;
        Q_EMIT changed();
        Q_EMIT stopped(m_why);
        Q_EMIT chosen();
    });
}

void Debugger::choose(int frame)
{
    if (frame < 0 || frame >= m_frames.size())
        return;
    m_frame = frame;
    Q_EMIT chosen();
}

void Debugger::resume(const QString &how)
{
    if (m_state != Paused || m_held.isEmpty())
        return;
    const int thread = m_held.takeLast();
    ++m_turn;
    set(Running);
    ask(how, {{u"threadId"_s, thread}}, [this, how](const QJsonObject &body, const QString &error) {
        if (!error.isEmpty())
            Q_EMIT output(error + u'\n', true);
        // Java holds each thread by itself: another one may still be waiting for you.
        if (body[u"allThreadsContinued"].toBool(true))
            m_held.clear();
        else if (how == u"continue" && !m_held.isEmpty())
            showThread();
    });
}

void Debugger::pause()
{
    if (m_state != Running)
        return;
    ask(u"threads"_s, {}, [this](const QJsonObject &body, const QString &) {
        const auto threads = body[u"threads"].toArray();
        if (threads.isEmpty())
            return;
        auto thread = threads.first();
        for (const auto &t : threads)
            if (t[u"name"].toString().compare(u"main"_s, Qt::CaseInsensitive) == 0 || t[u"name"].toString() == u"MainThread")
                thread = t;
        ask(u"pause"_s, {{u"threadId"_s, thread[u"id"]}});
    });
}

void Debugger::evaluate(const QString &expression, const QString &why, const Answer &answer)
{
    if (m_state != Paused || m_frames.isEmpty())
        return answer({}, u"The program has to stand still for that."_s);
    ask(u"evaluate"_s, {{u"expression"_s, expression}, {u"frameId"_s, m_frames[m_frame].id}, {u"context"_s, why}}, answer);
}

void Debugger::setBreaks(const QString &file, const QList<int> &lines)
{
    if (m_breaks.value(file) == lines)
        return;
    lines.isEmpty() ? void(m_breaks.remove(file)) : void(m_breaks.insert(file, lines));
    if (m_configured)
        sendBreaks(file);
    Q_EMIT breaksChanged();
}

void Debugger::sendBreaks(const QString &file)
{
    QJsonArray lines;
    for (const int line : m_breaks.value(file))
        lines << QJsonObject{{u"line"_s, line + 1}};
    ask(u"setBreakpoints"_s, {{u"source"_s, QJsonObject{{u"name"_s, QFileInfo(file).fileName()}, {u"path"_s, file}}}, {u"breakpoints"_s, lines}});
}

// ── the page ────────────────────────────────────────────────────────────────
enum { Reference = Qt::UserRole, Path, Holder, Expression };

static QTreeWidget *tree(int stretch)
{
    auto t = new QTreeWidget;
    t->setHeaderHidden(true);
    t->setColumnCount(2);
    t->setIndentation(14);
    t->header()->setStretchLastSection(stretch == 1);
    t->header()->setSectionResizeMode(stretch == 0 ? 1 : 0, QHeaderView::ResizeToContents);
    if (stretch == 0)
        t->header()->setSectionResizeMode(0, QHeaderView::Stretch);
    t->setVerticalScrollMode(QAbstractItemView::ScrollPerPixel);
    return t;
}

DebugPage::DebugPage(Debugger *debugger) : m_debugger(debugger)
{
    auto box = new QVBoxLayout(this);
    box->setContentsMargins(0, 0, 0, 0);
    box->setSpacing(0);
    auto title = new QLabel(u"Run and Debug"_s);
    title->setObjectName(u"sideTitle"_s);
    box->addWidget(title);

    m_idle = new QWidget;
    auto idle = new QVBoxLayout(m_idle);
    idle->setContentsMargins(14, 4, 14, 14);
    idle->setSpacing(10);
    auto start = new QPushButton(u"Run and Debug"_s);
    start->setObjectName(u"primary"_s);
    connect(start, &QPushButton::clicked, this, &DebugPage::go);
    idle->addWidget(start);
    auto words = new QLabel(u"Click left of a line number to set a red dot. The program stops there and you can look into it."_s);
    words->setObjectName(u"quiet"_s);
    words->setWordWrap(true);
    idle->addWidget(words);
    box->addWidget(m_idle);

    auto parts = new QSplitter(Qt::Vertical);
    parts->setHandleWidth(1);
    parts->setChildrenCollapsible(false);
    const auto part = [](const QString &name, QWidget *what, QWidget *more = nullptr) {
        auto w = new QWidget;
        auto rows = new QVBoxLayout(w);
        rows->setContentsMargins(0, 0, 0, 0);
        rows->setSpacing(0);
        auto head = new QLabel(name);
        head->setObjectName(u"part"_s);
        rows->addWidget(head);
        rows->addWidget(what, 1);
        if (more)
            rows->addWidget(more);
        return w;
    };
    auto field = new QLineEdit;
    field->setPlaceholderText(u"Expression to watch"_s);
    connect(field, &QLineEdit::returnPressed, this, [this, field] {
        watch(field->text().trimmed());
        field->clear();
    });
    m_busy = new QSplitter(Qt::Vertical);
    auto busy = static_cast<QSplitter *>(m_busy);
    busy->setHandleWidth(1);
    busy->setChildrenCollapsible(false);
    busy->addWidget(part(u"Variables"_s, m_variables = tree(1)));
    busy->addWidget(part(u"Watch"_s, m_watch = tree(1), field));
    busy->addWidget(part(u"Call stack"_s, m_calls = tree(0)));
    busy->setSizes({300, 130, 130});
    parts->addWidget(m_busy);
    parts->addWidget(part(u"Breakpoints"_s, m_breaks = tree(0)));
    parts->setSizes({500, 130});
    parts->setStretchFactor(0, 1);
    box->addWidget(parts, 1);
    m_calls->setRootIsDecorated(false);
    m_breaks->setRootIsDecorated(false);
    m_busy->hide();

    for (auto t : {m_variables, m_watch}) {
        connect(t, &QTreeWidget::itemExpanded, this, &DebugPage::unfold);
        connect(t, &QTreeWidget::itemCollapsed, this, [this](QTreeWidgetItem *i) { m_unfolded.remove(i->data(0, Path).toString()); });
    }
    connect(m_variables, &QTreeWidget::itemDoubleClicked, this, [this](QTreeWidgetItem *i) { // another value
        if (!i->data(0, Holder).toInt() || i->data(0, Reference).toInt())
            return;
        bool yes = false;
        const auto value = QInputDialog::getText(this, i->text(0), u"New value"_s, QLineEdit::Normal, i->text(1), &yes);
        if (yes)
            m_debugger->ask(u"setVariable"_s, {{u"variablesReference"_s, i->data(0, Holder).toInt()}, {u"name"_s, i->text(0)}, {u"value"_s, value}},
                            [this](const QJsonObject &, const QString &error) { error.isEmpty() ? fill() : Q_EMIT m_debugger->output(error + u'\n', true); });
    });
    auto forget = new QAction(m_watch);
    forget->setShortcut(QKeySequence::Delete);
    forget->setShortcutContext(Qt::WidgetShortcut);
    m_watch->addAction(forget);
    connect(forget, &QAction::triggered, this, [this] {
        if (auto i = m_watch->currentItem(); i && !i->parent())
            delete i;
    });
    connect(m_calls, &QTreeWidget::itemClicked, this, [this](QTreeWidgetItem *i) { m_debugger->choose(m_calls->indexOfTopLevelItem(i)); });
    connect(m_breaks, &QTreeWidget::itemClicked, this, [this](QTreeWidgetItem *i) { Q_EMIT open(i->data(0, Path).toString(), i->data(0, Reference).toInt()); });
    auto clear = new QAction(m_breaks);
    clear->setShortcut(QKeySequence::Delete);
    clear->setShortcutContext(Qt::WidgetShortcut);
    m_breaks->addAction(clear);
    connect(clear, &QAction::triggered, this, [this] {
        if (auto i = m_breaks->currentItem())
            Q_EMIT remove(i->data(0, Path).toString(), i->data(0, Reference).toInt());
    });
    connect(debugger, &Debugger::breaksChanged, this, &DebugPage::listBreaks);
    connect(debugger, &Debugger::chosen, this, &DebugPage::fill);
    connect(debugger, &Debugger::changed, this, [this] {
        const auto state = m_debugger->state();
        m_idle->setVisible(state == Debugger::Off);
        m_busy->setVisible(state != Debugger::Off);
        if (state == Debugger::Off) {
            m_now.clear();
            m_unfolded.clear();
        }
        if (state == Debugger::Paused)
            return;
        ++m_turn;
        m_calls->clear();
        // While it runs for a moment, as in a step, the old values stay: no flicker.
        QTimer::singleShot(state == Debugger::Off ? 0 : 250, this, [this, turn = m_turn] {
            if (turn != m_turn)
                return;
            m_variables->clear();
            for (int i = 0; i < m_watch->topLevelItemCount(); ++i) {
                qDeleteAll(m_watch->topLevelItem(i)->takeChildren());
                m_watch->topLevelItem(i)->setText(1, {});
            }
        });
    });
}

static QColor colorOf(const QString &value)
{
    if (value.startsWith(u'"') || value.startsWith(u'\''))
        return {0x9e, 0xce, 0x6a};
    if (!value.isEmpty() && (value[0].isDigit() || (value.size() > 1 && value[0] == u'-' && value[1].isDigit())))
        return {0xff, 0x9e, 0x64};
    static const QStringList words{u"true"_s, u"false"_s, u"True"_s, u"False"_s, u"null"_s, u"None"_s};
    return words.contains(value) ? QColor(0xff, 0x9e, 0x64) : QColor(0xa9, 0xb1, 0xd6);
}

void DebugPage::add(QTreeWidget *tree, QTreeWidgetItem *under, const QJsonObject &v, const QString &path)
{
    const auto name = v[u"name"].toString(), value = v[u"value"].toString();
    auto item = under ? new QTreeWidgetItem(under) : new QTreeWidgetItem(tree);
    item->setText(0, name);
    item->setText(1, value.left(500).replace(u'\n', u' '));
    item->setForeground(0, QColor(0x7d, 0xcf, 0xff));
    item->setForeground(1, colorOf(value));
    item->setToolTip(1, (v[u"type"].toString() + u'\n' + value.left(2000)).trimmed());
    item->setData(0, Reference, v[u"variablesReference"].toInt());
    item->setData(0, Path, path);
    m_now[path] = value;
    if (m_before.contains(path) && m_before[path] != value) // the last step changed it
        item->setBackground(1, QColor(0x3d, 0x59, 0xa1, 110));
    if (v[u"variablesReference"].toInt()) {
        item->setChildIndicatorPolicy(QTreeWidgetItem::ShowIndicator);
        if (m_unfolded.contains(path))
            item->setExpanded(true);
    }
}

void DebugPage::unfold(QTreeWidgetItem *item)
{
    const int reference = item->data(0, Reference).toInt();
    const auto path = item->data(0, Path).toString();
    m_unfolded << path;
    if (!reference || item->childCount())
        return;
    m_debugger->ask(u"variables"_s, {{u"variablesReference"_s, reference}}, [this, tree = item->treeWidget(), reference, path, turn = m_turn](const QJsonObject &body, const QString &) {
        if (turn != m_turn)
            return;
        QTreeWidgetItem *item = nullptr; // it may have been replaced meanwhile
        for (QTreeWidgetItemIterator i(tree); *i && !item; ++i)
            if ((*i)->data(0, Path) == path)
                item = *i;
        if (!item || item->childCount())
            return;
        int count = 0;
        for (const auto &v : body[u"variables"].toArray()) {
            if (++count > 1000)
                break;
            add(tree, item, v.toObject(), path + u'/' + v[u"name"].toString());
            item->child(item->childCount() - 1)->setData(0, Holder, reference);
        }
    });
}

void DebugPage::fill()
{
    const int turn = ++m_turn;
    m_before = std::exchange(m_now, {});
    m_calls->clear();
    const auto &frames = m_debugger->frames();
    for (int i = 0; i < frames.size(); ++i) {
        const auto &f = frames[i];
        auto item = new QTreeWidgetItem(m_calls, {f.name, f.file.isEmpty() ? QString() : QFileInfo(f.file).fileName() + u':' + QString::number(f.line + 1)});
        for (int c : {0, 1})
            item->setForeground(c, f.file.isEmpty() ? QColor(0x5d, 0x65, 0x8a) : c ? QColor(0x78, 0x7c, 0x99) : QColor(0xa9, 0xb1, 0xd6));
        if (i == m_debugger->frame())
            m_calls->setCurrentItem(item);
    }
    if (frames.isEmpty())
        return;
    m_debugger->ask(u"scopes"_s, {{u"frameId"_s, frames[m_debugger->frame()].id}}, [this, turn](const QJsonObject &body, const QString &) {
        if (turn != m_turn)
            return;
        m_variables->clear();
        bool first = true;
        for (const auto &s : body[u"scopes"].toArray()) {
            const auto name = s[u"name"].toString();
            if (std::exchange(first, false))
                m_unfolded << name;
            add(m_variables, nullptr, {{u"name"_s, name}, {u"variablesReference"_s, s[u"variablesReference"]}}, name);
            auto item = m_variables->topLevelItem(m_variables->topLevelItemCount() - 1);
            item->setFirstColumnSpanned(true);
            item->setForeground(0, QColor(0xa9, 0xb1, 0xd6));
        }
    });
    lookAtWatched();
}

void DebugPage::lookAtWatched()
{
    for (const auto &e : watched())
        m_debugger->evaluate(e, u"watch"_s, [this, e, turn = m_turn](const QJsonObject &body, const QString &error) {
            if (turn != m_turn)
                return;
            for (int i = 0; i < m_watch->topLevelItemCount(); ++i)
                if (auto old = m_watch->topLevelItem(i); old->data(0, Expression) == e) {
                    delete old;
                    add(m_watch, nullptr, {{u"name"_s, e}, {u"value"_s, error.isEmpty() ? body[u"result"].toString() : u"not known here"_s}, {u"type"_s, body[u"type"]}, {u"variablesReference"_s, body[u"variablesReference"]}}, u"watch/"_s + e);
                    auto item = m_watch->takeTopLevelItem(m_watch->topLevelItemCount() - 1);
                    item->setData(0, Expression, e);
                    m_watch->insertTopLevelItem(i, item);
                    if (m_unfolded.contains(u"watch/"_s + e))
                        item->setExpanded(true);
                    return;
                }
        });
}

void DebugPage::watch(const QString &expression)
{
    if (expression.isEmpty() || watched().contains(expression))
        return;
    auto item = new QTreeWidgetItem(m_watch, {expression});
    item->setData(0, Expression, expression);
    item->setForeground(0, QColor(0x7d, 0xcf, 0xff));
    if (m_debugger->state() == Debugger::Paused)
        lookAtWatched();
}

QStringList DebugPage::watched() const
{
    QStringList all;
    for (int i = 0; i < m_watch->topLevelItemCount(); ++i)
        all << m_watch->topLevelItem(i)->data(0, Expression).toString();
    return all;
}

void DebugPage::listBreaks()
{
    m_breaks->clear();
    const auto &all = m_debugger->breaks();
    for (auto it = all.cbegin(); it != all.cend(); ++it)
        for (const int line : it.value()) {
            auto item = new QTreeWidgetItem(m_breaks, {u"●  "_s + QFileInfo(it.key()).fileName(), QString::number(line + 1)});
            item->setForeground(0, QColor(0xdb, 0x4b, 0x4b));
            item->setForeground(1, QColor(0x78, 0x7c, 0x99));
            item->setData(0, Path, it.key());
            item->setData(0, Reference, line);
            item->setToolTip(0, it.key());
        }
}

// ── the console ─────────────────────────────────────────────────────────────
DebugConsole::DebugConsole(Debugger *debugger)
{
    auto box = new QVBoxLayout(this);
    box->setContentsMargins(0, 0, 0, 0);
    box->setSpacing(0);
    box->addWidget(m_text = new QPlainTextEdit);
    m_text->setObjectName(u"console"_s);
    m_text->setReadOnly(true);
    m_text->setMaximumBlockCount(5000);
    m_text->setPlaceholderText(u"While your program stands still, type an expression below to see its value."_s);
    box->addWidget(m_field = new QLineEdit);
    m_field->setObjectName(u"console"_s);
    m_field->setPlaceholderText(u"›"_s);
    m_field->installEventFilter(this);
    connect(debugger, &Debugger::output, this, [this](const QString &text, bool error) { say(text, error ? "#f7768e" : "#a9b1d6"); });
    connect(m_field, &QLineEdit::returnPressed, this, [this, debugger] {
        const auto what = m_field->text().trimmed();
        if (what.isEmpty())
            return;
        m_asked << what;
        m_at = m_asked.size();
        m_field->clear();
        say(u"› "_s + what + u'\n', "#787c99");
        debugger->evaluate(what, u"repl"_s, [this](const QJsonObject &body, const QString &error) {
            const auto text = error.isEmpty() ? body[u"result"].toString() : error;
            if (!text.isEmpty())
                say(text + u'\n', error.isEmpty() ? "#a9b1d6" : "#f7768e");
        });
    });
}

bool DebugConsole::eventFilter(QObject *object, QEvent *event)
{
    if (object == m_field && event->type() == QEvent::KeyPress) {
        const int key = static_cast<QKeyEvent *>(event)->key();
        if ((key == Qt::Key_Up || key == Qt::Key_Down) && !m_asked.isEmpty()) {
            m_at = qBound(0, m_at + (key == Qt::Key_Up ? -1 : 1), int(m_asked.size()));
            m_field->setText(m_asked.value(m_at));
            return true;
        }
    }
    return QWidget::eventFilter(object, event);
}

void DebugConsole::clear() { m_text->clear(); }
QString DebugConsole::text() const { return m_text->toPlainText(); }

void DebugConsole::say(const QString &text, const char *color)
{
    QTextCharFormat format;
    format.setForeground(QColor(QLatin1String(color)));
    QTextCursor end(m_text->document());
    end.movePosition(QTextCursor::End);
    end.insertText(text, format);
    m_text->setTextCursor(end);
}
