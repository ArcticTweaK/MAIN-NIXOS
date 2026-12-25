#include "languages.h"
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

QList<Language> Languages::parse(const QByteArray &json, QString *trouble)
{
    QJsonParseError error;
    const auto document = QJsonDocument::fromJson(json, &error);
    if (!document.isArray()) {
        if (trouble)
            *trouble = error.error ? error.errorString() : QStringLiteral("It must be a list.");
        return {};
    }
    QList<Language> all;
    for (const auto &value : document.array()) {
        const auto o = value.toObject();
        Language l;
        l.name = o[u"name"].toString();
        for (const auto &f : o[u"files"].toArray())
            l.files << f.toString().toLower();
        l.run = o[u"run"].toString();
        l.check = o[u"check"].toString();
        l.debug = o[u"debug"].toString();
        l.build = o[u"build"].toString();
        l.start = o[u"start"].toString();
        l.live = o[u"live"].toBool();
        l.id = o[u"id"].toString();
        l.server = o[u"server"].toString();
        l.settings = o[u"settings"].toObject();
        l.project = o[u"project"].toBool();
        l.errors = QRegularExpression(o[u"errors"].toString(), QRegularExpression::MultilineOption);
        if (l.name.isEmpty() || l.files.isEmpty() || !l.errors.isValid()) {
            if (trouble)
                *trouble = QStringLiteral("“%1” needs a name, files and a valid errors pattern.").arg(l.name);
            continue;
        }
        all << l;
    }
    return all;
}

QList<Language> Languages::load(const QString &own, QString *trouble)
{
    QFile shipped(QStringLiteral(":/languages.json"));
    if (!shipped.open(QIODevice::ReadOnly))
        return {};
    auto all = parse(shipped.readAll(), trouble);
    QFile mine(own);
    if (!own.isEmpty() && mine.open(QIODevice::ReadOnly)) {
        for (const auto &l : parse(mine.readAll(), trouble)) {
            all.removeIf([&](const Language &old) { return old.name == l.name; });
            all.prepend(l);
        }
    }
    return all;
}

const Language *Languages::find(const QList<Language> &all, const QString &file)
{
    const auto end = QFileInfo(file).suffix().toLower();
    for (const auto &l : all)
        if (!end.isEmpty() && l.files.contains(end))
            return &l;
    return nullptr;
}

QMap<QString, QString> Languages::variables(const QString &file, const QString &root, const QString &out, const QString &text)
{
    const QFileInfo info(file);
    QString name = info.completeBaseName(), source = info.absolutePath();
    if (info.suffix() == u"java") {
        // package a.b; means the class is a.b.Name and the sources start two folders up
        static const QRegularExpression package(QStringLiteral("^\\s*package\\s+([\\w.]+)\\s*;"), QRegularExpression::MultilineOption);
        const auto found = package.match(text);
        if (found.hasMatch()) {
            const auto tail = u'/' + QString(found.captured(1)).replace(u'.', u'/');
            if (source.endsWith(tail))
                source.chop(tail.size());
            name = found.captured(1) + u'.' + name;
        }
    }
    QString project;
    for (QDir d(info.absolutePath());; ) {
        const auto files = d.entryList({QStringLiteral("*.csproj")}, QDir::Files);
        if (!files.isEmpty()) {
            project = d.filePath(files.first());
            break;
        }
        if (d.absolutePath() == QDir(root).absolutePath() || !d.cdUp())
            break;
    }
    return {{QStringLiteral("FILE"), info.absoluteFilePath()}, {QStringLiteral("DIR"), info.absolutePath()},
            {QStringLiteral("ROOT"), root}, {QStringLiteral("NAME"), info.completeBaseName()},
            {QStringLiteral("OUT"), out}, {QStringLiteral("LIVE"), out + QStringLiteral("/live/") + info.fileName()},
            {QStringLiteral("CLASS"), name}, {QStringLiteral("SRC"), source}, {QStringLiteral("PROJECT"), project}};
}

QList<Problem> Languages::problems(const Language &language, const QString &output, const QMap<QString, QString> &vars)
{
    QList<Problem> all;
    if (language.errors.pattern().isEmpty())
        return all;
    const auto names = language.errors.namedCaptureGroups();
    for (auto it = language.errors.globalMatch(output); it.hasNext() && all.size() < 200;) {
        const auto m = it.next();
        const auto get = [&](const QString &key) { return names.contains(key) ? m.captured(key) : QString(); };
        Problem p;
        p.file = get(QStringLiteral("file"));
        if (p.file.isEmpty() || p.file == vars[QStringLiteral("LIVE")])
            p.file = vars[QStringLiteral("FILE")];
        else if (QFileInfo(p.file).isRelative())
            p.file = QDir::cleanPath(vars[QStringLiteral("DIR")] + u'/' + p.file);
        p.line = qMax(0, get(QStringLiteral("line")).toInt() - 1);
        const int column = get(QStringLiteral("col")).toInt();
        if (column > 0)
            p.column = column - 1;
        else if (language.name == u"Java") {
            // javac shows the place with a ^ two lines below
            const auto below = output.mid(m.capturedEnd()).split(u'\n');
            for (int i = 1; i < qMin(6, int(below.size())); ++i)
                if (below[i].trimmed() == u"^") {
                    p.column = below[i].indexOf(u'^');
                    break;
                }
        }
        p.error = get(QStringLiteral("level")) != u"warning";
        p.text = get(QStringLiteral("text")).trimmed();
        const bool twice = std::any_of(all.cbegin(), all.cend(), [&](const Problem &o) { return o.file == p.file && o.line == p.line && o.text == p.text; });
        if (!twice)
            all << p;
    }
    return all;
}
