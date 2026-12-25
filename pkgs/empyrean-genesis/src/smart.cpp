#include "smart.h"
#include <QCursor>
#include <QIcon>
#include <QJsonArray>
#include <QPainter>
#include <QTextDocument>
#include <QToolTip>
using namespace Qt::StringLiterals;
using KTextEditor::Cursor;
using KTextEditor::Range;

Smart::Smart(KTextEditor::View *view, Server *server, Problems *problems) : CodeCompletionModel(view), m_view(view), m_server(server), m_problems(problems)
{
    setHasGroups(false);
    // The engine's own guesses (any word in the file) only get in the way now.
    for (auto model : view->codeCompletionModels())
        view->unregisterCompletionModel(model);
    view->registerCompletionModel(this);
    view->registerTextHintProvider(this);
    view->setTextHintDelay(350);
}

Smart::~Smart()
{
    m_view->unregisterTextHintProvider(this);
    m_view->unregisterCompletionModel(this);
}

bool Smart::shouldStartCompletion(KTextEditor::View *, const QString &inserted, bool byUser, const Cursor &)
{
    if (!byUser || inserted.isEmpty() || !m_server || !m_server->ready())
        return false;
    const auto last = inserted.back();
    return last.isLetter() || last == u'_' || (!last.isSpace() && m_server->triggers().contains(last));
}

void Smart::completionInvoked(KTextEditor::View *view, const Range &, InvocationType)
{
    const int turn = ++m_turn;
    beginResetModel();
    m_items.clear();
    endResetModel();
    if (!m_server)
        return;
    m_server->ask(u"textDocument/completion"_s, view->document(), view->cursorPosition(), [me = QPointer<Smart>(this), turn](const QJsonValue &result) {
        if (!me || turn != me->m_turn)
            return; // you typed on; a newer question is out
        QList<QPair<QString, Item>> found;
        for (const auto &v : (result.isArray() ? result : result[u"items"]).toArray()) {
            const auto o = v.toObject();
            const auto label = o[u"label"].toString();
            const auto cut = label.indexOf(QRegularExpression(u"[(:<]| [-:]"_s), 1);
            Item i{cut > 0 ? label.left(cut).trimmed() : label.trimmed(), cut > 0 ? label.mid(cut) : QString(), o[u"labelDetails"][u"description"].toString(), o[u"kind"].toInt(), o};
            if (i.arguments.isEmpty())
                i.arguments = o[u"labelDetails"][u"detail"].toString();
            found.append({o[u"sortText"].toString(label), i});
        }
        std::stable_sort(found.begin(), found.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
        me->beginResetModel();
        for (const auto &f : found.mid(0, 400))
            me->m_items << f.second;
        me->endResetModel();
    });
}

QString Smart::plain(QString s)
{
    static const QRegularExpression named(u"\\$\\{\\d+[:|]([^}|,]*)[^}]*\\}"_s), bare(u"\\$\\{\\d+\\}|\\$\\d+"_s);
    return s.replace(named, u"\\1"_s).remove(bare);
}

void Smart::executeCompletionItem(KTextEditor::View *view, const Range &word, const QModelIndex &index) const
{
    if (index.row() >= m_items.size())
        return;
    const auto item = m_items[index.row()]; // a copy: the edit below may ask again
    auto document = view->document();
    const auto edit = item.raw[u"textEdit"];
    auto text = edit.isObject() ? edit[u"newText"].toString() : item.raw[u"insertText"].toString(item.raw[u"label"].toString());
    if (item.raw[u"insertTextFormat"].toInt() == 2)
        text = plain(text);
    auto where = word;
    if (edit.isObject()) {
        const auto from = Server::range(edit[edit[u"insert"].isObject() ? u"insert"_s : u"range"_s]).start();
        if (from.line() == word.end().line() && from <= word.end())
            where.setStart(from);
    }
    KTextEditor::Document::EditingTransaction together(document); // one step for undo
    document->replaceText(where, text);
    // An import at the top, for example. From the end, so earlier places stay right.
    auto more = item.raw[u"additionalTextEdits"].toArray();
    for (qsizetype i = more.size(); i-- > 0;)
        document->replaceText(Server::range(more.at(i)[u"range"]), more.at(i)[u"newText"].toString());
}

int Smart::rowCount(const QModelIndex &parent) const { return parent.isValid() ? 0 : m_items.size(); }
QModelIndex Smart::index(int row, int column, const QModelIndex &parent) const
{
    return parent.isValid() || row < 0 || row >= m_items.size() || column < 0 || column >= ColumnCount ? QModelIndex() : createIndex(row, column);
}

static QIcon letter(int kind)
{
    static QHash<int, QIcon> made;
    if (made.contains(kind))
        return made[kind];
    const auto [c, color] = [kind]() -> std::pair<QChar, const char *> {
        switch (kind) {
        case 2: case 3: case 4: return {u'ƒ', "#bb9af7"}; // method, function, constructor
        case 5: case 10: return {u'f', "#7dcfff"}; // field, property
        case 6: case 21: return {u'x', "#7aa2f7"}; // variable, constant
        case 7: case 22: return {u'C', "#fdbc4b"}; // class, struct
        case 8: return {u'I', "#5aa2ff"};
        case 9: return {u'M', "#9ece6a"};
        case 13: case 20: return {u'E', "#fdbc4b"};
        case 14: return {u'k', "#a7aebb"};
        default: return {u'•', "#a7aebb"};
        }
    }();
    QPixmap p(48, 48);
    p.setDevicePixelRatio(3);
    p.fill(Qt::transparent);
    QPainter paint(&p);
    paint.setPen(QColor(QLatin1String(color)));
    auto font = QFont(u"JetBrainsMonoNL Nerd Font"_s);
    font.setPixelSize(13);
    font.setBold(true);
    paint.setFont(font);
    paint.drawText(QRect(0, 0, 16, 16), Qt::AlignCenter, QString(c));
    paint.end();
    return made[kind] = QIcon(p);
}

QVariant Smart::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_items.size())
        return {};
    const auto &item = m_items[index.row()];
    if (role == Qt::DisplayRole) {
        if (index.column() == Name)
            return item.name;
        if (index.column() == Arguments)
            return item.arguments;
        if (index.column() == Postfix)
            return item.detail.isEmpty() ? QString() : u"  "_s + item.detail;
        return {};
    }
    if (role == Qt::DecorationRole && index.column() == Icon)
        return letter(item.kind);
    if (role == InheritanceDepth)
        return index.row(); // the server's own order
    if (role == CompletionRole)
        return int(NoProperty);
    if (role == HighlightingMethod)
        return QVariant::Invalid;
    return {};
}

QString Smart::nameAt(const QString &line, int column)
{
    const auto part = [&line](int i) { return line[i].isLetterOrNumber() || line[i] == u'_' || line[i] == u'$'; };
    if (column < 0 || column >= line.size() || !part(column))
        return {};
    int from = column, to = column;
    while (to + 1 < line.size() && part(to + 1))
        ++to;
    while (from > 0 && (part(from - 1) || (line[from - 1] == u'.' && from > 1 && part(from - 2))))
        --from;
    return line[from].isDigit() ? QString() : line.mid(from, to - from + 1);
}

QString Smart::textHint(KTextEditor::View *view, const Cursor &at)
{
    const auto problem = m_problems ? m_problems->under(at) : QString();
    const auto mouse = QCursor::pos();
    const auto show = [problem, mouse](const QString &markdown) {
        QString html;
        if (!problem.isEmpty())
            html = u"<p style='color:#ff8aa1'>"_s + problem.toHtmlEscaped() + u"</p>"_s;
        if (!markdown.isEmpty()) {
            QTextDocument page;
            page.setMarkdown(markdown.split(u'\n').mid(0, 30).join(u'\n').left(2500), QTextDocument::MarkdownNoHTML);
            html += page.toHtml();
        }
        if (!html.isEmpty() && (QCursor::pos() - mouse).manhattanLength() < 12)
            QToolTip::showText(mouse, html);
    };
    const auto name = nameAt(view->document()->line(at.line()), at.column());
    if (value && !name.isEmpty() && value(name, [show, name](const QString &now) {
            if (!now.isEmpty())
                show(u"```\n"_s + name + u" = "_s + now + u"\n```"_s);
        }))
        return {};
    if (!m_server || !m_server->ready()) {
        show({});
        return {};
    }
    m_server->ask(u"textDocument/hover"_s, view->document(), at, [show](const QJsonValue &result) {
        auto c = result[u"contents"];
        QStringList parts;
        const auto take = [&](const QJsonValue &v) {
            if (v.isString())
                parts << v.toString();
            else if (v[u"language"].isString())
                parts << u"```\n"_s + v[u"value"].toString() + u"\n```"_s;
            else
                parts << v[u"value"].toString();
        };
        if (c.isArray())
            for (const auto &v : c.toArray())
                take(v);
        else if (!c.isUndefined() && !c.isNull())
            take(c);
        parts.removeAll(QString());
        show(parts.join(u"\n\n"_s));
    });
    return {}; // it comes when the server has answered
}
