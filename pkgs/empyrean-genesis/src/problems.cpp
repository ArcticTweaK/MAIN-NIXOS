#include "problems.h"
#include <KTextEditor/Attribute>
#include <KTextEditor/View>
#include <QPainter>

using KTextEditor::Range;
static const QColor Red(0xff, 0x5c, 0x7c), Amber(0xfd, 0xbc, 0x4b);

Problems::Problems(KTextEditor::Document *document) : m_document(document)
{
    // The ranges must not outlive the text they point into.
    connect(document, &KTextEditor::Document::aboutToInvalidateMovingInterfaceContent, this, [this] { m_shown.clear(); });
}

void Problems::set(const QList<Problem> &list)
{
    m_list = list;
    m_shown.clear();
    const auto marks = m_document->marks();
    for (auto it = marks.cbegin(); it != marks.cend(); ++it)
        m_document->removeMark(it.key(), KTextEditor::Document::Error | KTextEditor::Document::Warning);
    for (const auto &p : list) {
        if (p.line >= m_document->lines())
            continue;
        const auto text = m_document->line(p.line);
        int from = qBound(0, p.column, qMax(0, int(text.size()) - 1)), to = from; // a missing ; is past the end
        while (p.column < 0 && from < text.size() && text[from].isSpace())
            ++from;
        to = from;
        if (p.column < 0)
            to = text.size();
        while (to < text.size() && (text[to].isLetterOrNumber() || text[to] == u'_'))
            ++to;
        if (p.end > from)
            to = qMin(p.end, int(text.size()));
        if (to == from)
            to = qMin(from + 1, int(text.size()));
        auto wave = KTextEditor::Attribute::Ptr(new KTextEditor::Attribute);
        wave->setUnderlineStyle(QTextCharFormat::WaveUnderline);
        wave->setUnderlineColor(p.error ? Red : Amber);
        std::unique_ptr<KTextEditor::MovingRange> range(m_document->newMovingRange(Range(p.line, from, p.line, to)));
        range->setAttribute(wave);
        m_document->addMark(p.line, p.error ? KTextEditor::Document::Error : KTextEditor::Document::Warning);
        m_shown.push_back({std::move(range), p});
    }
    Q_EMIT inlineNotesReset();
}

const Problems::Shown *Problems::shown(int line) const
{
    const Shown *found = nullptr;
    for (const auto &s : m_shown)
        if (s.range->start().line() == line && (!found || (s.problem.error && !found->problem.error)))
            found = &s;
    return found;
}

QString Problems::at(int line) const
{
    const auto s = shown(line);
    return s ? s->problem.text : QString();
}

QString Problems::under(KTextEditor::Cursor place) const
{
    for (const auto &s : m_shown)
        if (s.range->toRange().contains(place))
            return s.problem.text;
    return {};
}

QList<int> Problems::inlineNotes(int line) const
{
    return shown(line) ? QList<int>{m_document->lineLength(line) + 3} : QList<int>();
}

static QString brief(const QString &text) { return text.size() > 110 ? text.left(109) + u'…' : text; }

QSize Problems::inlineNoteSize(const KTextEditor::InlineNote &note) const
{
    const auto s = shown(note.position().line());
    return s ? QSize(QFontMetrics(note.font()).horizontalAdvance(brief(s->problem.text)) + 12, note.lineHeight()) : QSize();
}

void Problems::paintInlineNote(const KTextEditor::InlineNote &note, QPainter &painter, Qt::LayoutDirection) const
{
    const auto s = shown(note.position().line());
    if (!s)
        return;
    painter.setFont(note.font());
    painter.setPen(s->problem.error ? Red : Amber);
    painter.drawText(QRectF(QPointF(6, 0), inlineNoteSize(note)), Qt::AlignVCenter | Qt::AlignLeft, brief(s->problem.text));
}
