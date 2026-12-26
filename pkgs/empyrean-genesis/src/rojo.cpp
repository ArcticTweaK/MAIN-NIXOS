#include "rojo.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <csignal>
#include <sys/prctl.h>
#include <utility>
using namespace Qt::StringLiterals;

static void end(QProcess *&process, QObject *listener)
{
    if (auto p = std::exchange(process, nullptr)) {
        p->disconnect(listener);
        p->kill(); // it only reads files, there is nothing to finish
        p->waitForFinished(1000);
        p->deleteLater();
    }
}

// Its first complaint, without the "[ERROR rojo]" before it.
static QString complaint(const QByteArray &text)
{
    static const QRegularExpression tag(u"^\\[ERROR[^\\]]*\\]\\s*"_s);
    for (auto line : QString::fromUtf8(text).split(u'\n'))
        if (line.contains(tag))
            return line.remove(tag).trimmed();
    return QString::fromUtf8(text).trimmed().section(u'\n', 0, 0);
}

Rojo::Rojo(const QString &map, QObject *parent) : QObject(parent), m_map(map)
{
    m_wait.setSingleShot(true);
    m_wait.setInterval(200);
    connect(&m_wait, &QTimer::timeout, this, [this] {
        const auto files = std::exchange(m_touched, {}).values();
        for (const auto &f : files)
            if (QFileInfo::exists(f))
                m_watcher.addPath(f); // most programs replace a file, which ends the watch
        Q_EMIT touched(files);
    });
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, [this](const QString &file) {
        m_touched << file;
        m_wait.start();
    });
}

Rojo::~Rojo()
{
    end(m_mapping, this);
    end(m_serving, this);
}

QString Rojo::name(const QString &project)
{
    const QFileInfo info(project);
    const auto own = info.fileName().chopped(int(qstrlen(".project.json")));
    return own == u"default" ? info.dir().dirName() : own;
}

QString Rojo::nearest(const QStringList &projects, const QString &file, bool *above)
{
    QString best;
    int most = -1;
    bool inside = false;
    const auto parts = file.split(u'/');
    for (const auto &project : projects) {
        const auto folder = project.section(u'/', 0, -2).split(u'/');
        int same = 0;
        while (same < folder.size() && same < parts.size() && folder[same] == parts[same])
            ++same;
        const bool holds = same == folder.size();
        // Of two in the same folder, default.project.json is the usual one.
        if (std::pair(holds, same) > std::pair(inside, most) || (holds == inside && same == most && project.endsWith(u"/default.project.json") && !best.endsWith(u"/default.project.json"))) {
            best = project;
            most = same;
            inside = holds;
        }
    }
    if (above)
        *above = inside;
    return best;
}

QProcess *Rojo::start(const QStringList &arguments, const QString &project)
{
    auto p = new QProcess(this);
    p->setWorkingDirectory(QFileInfo(project).absolutePath());
    // If the editor ever crashes, nothing may stay behind that Studio still connects to.
    p->setChildProcessModifier([] { ::prctl(PR_SET_PDEATHSIG, SIGKILL); });
    p->start(u"rojo"_s, QStringList(arguments) << u"--color"_s << u"never"_s << project, QIODevice::ReadOnly);
    return p;
}

void Rojo::follow(const QString &project)
{
    if (project == m_followed)
        return;
    end(m_mapping, this);
    m_followed = project;
    if (const auto old = m_watcher.files(); !old.isEmpty())
        m_watcher.removePaths(old);
    QFile::remove(m_map);
    if (project.isEmpty())
        return;
    auto p = m_mapping = start({u"sourcemap"_s, u"--watch"_s, u"--absolute"_s, u"-o"_s, m_map}, project);
    connect(p, &QProcess::readyReadStandardOutput, this, [this, p] {
        if (p->readAllStandardOutput().contains("Created sourcemap")) {
            watch();
            Q_EMIT mapped();
        }
    });
    connect(p, &QProcess::finished, this, [this, p] {
        const auto why = complaint(p->readAllStandardError());
        const auto which = std::exchange(m_followed, {}); // saving the project file tries again
        m_mapping = nullptr;
        p->deleteLater();
        Q_EMIT trouble(u"%1: %2"_s.arg(name(which), why));
    });
}

// Files that Claude or Git change are not told to the language server by anyone else.
void Rojo::watch()
{
    QFile file(m_map);
    if (!file.open(QIODevice::ReadOnly))
        return;
    QSet<QString> now;
    QJsonArray todo{QJsonDocument::fromJson(file.readAll()).object()};
    while (!todo.isEmpty()) {
        const auto node = todo.takeAt(todo.size() - 1).toObject();
        for (const auto &path : node[u"filePaths"].toArray())
            if (const auto p = path.toString(); p.endsWith(u".luau") || p.endsWith(u".lua"))
                now << p;
        for (const auto &child : node[u"children"].toArray())
            todo << child;
    }
    const auto files = m_watcher.files();
    const QSet<QString> before(files.begin(), files.end());
    if (const auto gone = (before - now).values(); !gone.isEmpty())
        m_watcher.removePaths(gone);
    if (const auto fresh = (now - before).values(); !fresh.isEmpty())
        m_watcher.addPaths(fresh);
}

void Rojo::serve(const QString &project)
{
    stop();
    m_served = project;
    auto p = m_serving = start({u"serve"_s}, project);
    connect(p, &QProcess::readyReadStandardOutput, this, [this, p, said = QByteArray()]() mutable {
        said += p->readAllStandardOutput();
        static const QRegularExpression port(u"Port:\\s*(\\d+)\\s"_s);
        if (const auto m = port.match(QString::fromUtf8(said)); !m_port && m.hasMatch()) {
            m_port = m.captured(1).toInt();
            Q_EMIT changed();
        }
        if (m_port)
            said.clear();
    });
    connect(p, &QProcess::finished, this, [this, p] {
        const auto why = complaint(p->readAllStandardError());
        const auto which = std::exchange(m_served, {});
        m_serving = nullptr;
        m_port = 0;
        p->deleteLater();
        Q_EMIT changed();
        Q_EMIT trouble(u"%1 is not syncing: %2"_s.arg(name(which), why));
    });
    Q_EMIT changed();
}

void Rojo::stop()
{
    if (m_served.isEmpty())
        return;
    end(m_serving, this);
    m_served.clear();
    m_port = 0;
    Q_EMIT changed();
}
