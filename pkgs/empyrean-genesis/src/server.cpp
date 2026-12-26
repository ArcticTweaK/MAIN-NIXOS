#include "server.h"
#include "wire.h"
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QStandardPaths>
using namespace Qt::StringLiterals;
using KTextEditor::Cursor;

static const bool Trace = qEnvironmentVariableIsSet("GENESIS_TRACE"); // to see why a server is quiet

Server::Server(const Language &language, const QString &folder, QObject *parent) : QObject(parent), m_language(language), m_folder(folder)
{
    const auto name = QString::fromLatin1(QCryptographicHash::hash(folder.toUtf8(), QCryptographicHash::Sha1).toHex().left(16));
    const auto data = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation) + u"/empyrean-genesis/"_s + language.id + u'-' + name;
    QDir().mkpath(data);
    auto environment = QProcessEnvironment::systemEnvironment();
    environment.insert(u"DATA"_s, data);
    environment.insert(u"ROOT"_s, folder);
    m_process.setProcessEnvironment(environment);
    m_process.setWorkingDirectory(folder);
    m_process.setStandardErrorFile(QProcess::nullDevice());
    connect(&m_process, &QProcess::readyReadStandardOutput, this, &Server::read);
    connect(&m_process, &QProcess::finished, this, [this] {
        m_ready = false;
        const auto waiting = std::exchange(m_answers, {});
        for (const auto &a : waiting)
            a({});
        Q_EMIT stopped();
    });
    m_wait.setSingleShot(true);
    m_wait.setInterval(150);
    connect(&m_wait, &QTimer::timeout, this, &Server::flush);
    m_process.start(u"bash"_s, {u"-c"_s, u"exec "_s + language.server});

    const auto root = QUrl::fromLocalFile(folder).toString(QUrl::FullyEncoded);
    const QJsonObject text{
        {u"synchronization"_s, QJsonObject{{u"didSave"_s, true}}},
        {u"completion"_s, QJsonObject{{u"completionItem"_s, QJsonObject{{u"snippetSupport"_s, false}, {u"documentationFormat"_s, QJsonArray{u"plaintext"_s}}}}}},
        {u"hover"_s, QJsonObject{{u"contentFormat"_s, QJsonArray{u"markdown"_s, u"plaintext"_s}}}},
        {u"documentSymbol"_s, QJsonObject{{u"hierarchicalDocumentSymbolSupport"_s, true}}},
        {u"definition"_s, QJsonObject{}}, {u"references"_s, QJsonObject{}}, {u"formatting"_s, QJsonObject{}}, {u"rename"_s, QJsonObject{}},
        {u"publishDiagnostics"_s, QJsonObject{}}};
    ask(u"initialize"_s,
        QJsonObject{{u"processId"_s, qint64(QCoreApplication::applicationPid())},
                    {u"rootUri"_s, root},
                    {u"workspaceFolders"_s, QJsonArray{QJsonObject{{u"uri"_s, root}, {u"name"_s, QFileInfo(folder).fileName()}}}},
                    {u"initializationOptions"_s, language.settings},
                    {u"capabilities"_s, QJsonObject{{u"textDocument"_s, text},
                                                    {u"workspace"_s, QJsonObject{{u"configuration"_s, true}, {u"workspaceFolders"_s, true}, {u"applyEdit"_s, true}}},
                                                    {u"window"_s, QJsonObject{{u"workDoneProgress"_s, true}}}}}},
        [this](const QJsonValue &result) {
            if (!result.isObject())
                return;
            for (const auto &t : result[u"capabilities"][u"completionProvider"][u"triggerCharacters"].toArray())
                m_triggers += t.toString();
            m_ready = true;
            tell(u"initialized"_s, {});
            if (!m_language.settings.isEmpty())
                tell(u"workspace/didChangeConfiguration"_s, {{u"settings"_s, m_language.settings}});
            for (auto d : m_documents.keys())
                opened(d);
            Q_EMIT changed();
        });
}

Server::~Server()
{
    m_process.disconnect(this);
    if (m_process.state() == QProcess::NotRunning)
        return;
    // Politely first: a server may still be writing its notes about the project.
    write({{u"id"_s, ++m_id}, {u"method"_s, u"shutdown"_s}});
    write({{u"method"_s, u"exit"_s}});
    if (!m_process.waitForFinished(700)) {
        m_process.terminate();
        if (!m_process.waitForFinished(300))
            m_process.kill();
        m_process.waitForFinished(300);
    }
}

QString Server::uri(KTextEditor::Document *d) { return d->url().toString(QUrl::FullyEncoded); }
Cursor Server::cursor(const QJsonValue &p) { return {p[u"line"].toInt(), p[u"character"].toInt()}; }
KTextEditor::Range Server::range(const QJsonValue &r) { return {cursor(r[u"start"]), cursor(r[u"end"])}; }
QJsonObject Server::position(Cursor c) { return {{u"line"_s, c.line()}, {u"character"_s, c.column()}}; }
QJsonObject Server::options(int tab, bool spaces) { return {{u"tabSize"_s, tab}, {u"insertSpaces"_s, spaces}}; }

void Server::opened(KTextEditor::Document *d)
{
    m_uris[d] = uri(d);
    tell(u"textDocument/didOpen"_s, {{u"textDocument"_s, QJsonObject{{u"uri"_s, m_uris[d]}, {u"languageId"_s, m_language.id}, {u"version"_s, ++m_documents[d]}, {u"text"_s, d->text()}}}});
}

void Server::add(KTextEditor::Document *d)
{
    m_documents[d] = 0;
    connect(d, &KTextEditor::Document::textChanged, this, [this, d] {
        m_dirty << d;
        m_wait.start();
    });
    connect(d, &KTextEditor::Document::documentSavedOrUploaded, this, [this, d] {
        flush();
        tell(u"textDocument/didSave"_s, {{u"textDocument"_s, QJsonObject{{u"uri"_s, m_uris[d]}}}});
    });
    if (m_ready)
        opened(d);
}

void Server::remove(KTextEditor::Document *d)
{
    d->disconnect(this);
    m_dirty.remove(d);
    if (m_documents.remove(d) && m_ready)
        tell(u"textDocument/didClose"_s, {{u"textDocument"_s, QJsonObject{{u"uri"_s, m_uris[d]}}}});
    m_uris.remove(d);
}

void Server::flush()
{
    m_wait.stop();
    if (!m_ready)
        return; // it gets the whole text when it is ready
    for (auto d : std::exchange(m_dirty, {}))
        tell(u"textDocument/didChange"_s, {{u"textDocument"_s, QJsonObject{{u"uri"_s, m_uris[d]}, {u"version"_s, ++m_documents[d]}}}, {u"contentChanges"_s, QJsonArray{QJsonObject{{u"text"_s, d->text()}}}}});
}

// Has it look at every open file once more.
void Server::again()
{
    for (auto d : m_documents.keys())
        m_dirty << d;
    flush();
}

void Server::configure(const QJsonObject &settings)
{
    m_language.settings = settings;
    if (!m_ready)
        return; // it is told when it is ready
    m_again = true; // once it has asked for them
    tell(u"workspace/didChangeConfiguration"_s, {{u"settings"_s, settings}});
}

void Server::touched(const QStringList &files)
{
    if (!m_ready || files.isEmpty())
        return;
    QJsonArray all;
    for (const auto &f : files)
        all << QJsonObject{{u"uri"_s, QUrl::fromLocalFile(f).toString(QUrl::FullyEncoded)}, {u"type"_s, QFileInfo::exists(f) ? 2 : 3}};
    tell(u"workspace/didChangeWatchedFiles"_s, {{u"changes"_s, all}});
    again();
}

void Server::ask(const QString &method, KTextEditor::Document *d, Cursor at, const Answer &answer, QJsonObject more)
{
    if (!m_ready)
        return answer({});
    flush();
    more[u"textDocument"_s] = QJsonObject{{u"uri"_s, m_uris[d]}};
    if (at.isValid())
        more[u"position"_s] = position(at);
    ask(method, more, answer);
}

void Server::ask(const QString &method, const QJsonObject &params, const Answer &answer)
{
    m_answers[++m_id] = answer;
    write({{u"id"_s, m_id}, {u"method"_s, method}, {u"params"_s, params}});
}

void Server::tell(const QString &method, const QJsonObject &params) { write({{u"method"_s, method}, {u"params"_s, params}}); }

void Server::write(const QJsonObject &message)
{
    auto m = message;
    m[u"jsonrpc"_s] = u"2.0"_s;
    if (Trace)
        qInfo().noquote() << m_language.name << "<-" << QJsonDocument(m).toJson(QJsonDocument::Compact).left(700);
    m_process.write(Wire::pack(m));
}

void Server::read()
{
    m_in += m_process.readAllStandardOutput();
    QPointer<Server> alive(this);
    while (alive) {
        const auto message = Wire::take(m_in);
        if (!message)
            return;
        if (Trace)
            qInfo().noquote() << m_language.name << "->" << QJsonDocument(*message).toJson(QJsonDocument::Compact).left(700);
        receive(*message);
    }
}

void Server::receive(const QJsonObject &m)
{
    const auto method = m[u"method"].toString();
    if (method.isEmpty()) {
        if (const auto answer = m_answers.take(m[u"id"].toInt()))
            answer(m.contains(u"error") ? QJsonValue() : m[u"result"]);
        return;
    }
    const auto params = m[u"params"];
    if (method == u"textDocument/publishDiagnostics") {
        QList<Problem> list;
        const auto file = QUrl(params[u"uri"].toString()).toLocalFile();
        const auto all = params[u"diagnostics"].toArray();
        // C++ without its libraries: everything after a missing one is a false alarm.
        const auto missing = [](const QJsonValue &d) { return d[u"code"].toString() == u"pp_file_not_found"; };
        const bool blind = std::any_of(all.begin(), all.end(), missing);
        for (const auto &d : all) {
            if (blind) {
                if (missing(d) && list.isEmpty()) {
                    const auto name = d[u"message"].toString().section(u'\'', 1, 1);
                    list << Problem{file, range(d[u"range"]).start().line(), -1, false, u"“%1” was not found, so this file cannot be checked here."_s.arg(name)};
                }
                continue;
            }
            const int severity = d[u"severity"].toInt(1);
            if (severity > 2)
                continue; // hints and advice would drown the real problems
            const auto r = range(d[u"range"]);
            Problem p{file, r.start().line(), r.start().column(), severity == 1, d[u"message"].toString().simplified()};
            p.end = r.onSingleLine() ? r.end().column() : -1;
            list << p;
        }
        Q_EMIT problems(file, list);
    }
    if (!m.contains(u"id"))
        return;
    QJsonValue result; // it asks us something
    if (method == u"workspace/configuration") {
        QJsonArray all;
        for (const auto &item : params[u"items"].toArray()) {
            QJsonValue at = m_language.settings;
            for (const auto &part : item[u"section"].toString().split(u'.', Qt::SkipEmptyParts))
                at = at[part];
            all << (at.isUndefined() ? QJsonValue() : at);
        }
        result = all;
    } else if (method == u"workspace/applyEdit") {
        Q_EMIT edit(params[u"edit"].toObject());
        result = QJsonObject{{u"applied"_s, true}};
    } else if (method == u"workspace/workspaceFolders") {
        result = QJsonArray{QJsonObject{{u"uri"_s, QUrl::fromLocalFile(m_folder).toString(QUrl::FullyEncoded)}, {u"name"_s, QFileInfo(m_folder).fileName()}}};
    }
    write({{u"id"_s, m[u"id"]}, {u"result"_s, result}});
    if (method == u"workspace/configuration" && std::exchange(m_again, false))
        again();
}
