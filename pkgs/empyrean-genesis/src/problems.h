#pragma once
#include "languages.h"
#include <KTextEditor/Document>
#include <KTextEditor/InlineNoteProvider>
#include <KTextEditor/MovingRange>
#include <memory>

// Draws the problems of one open file: a wavy line, a mark in the margin and
// the message at the end of the line.
class Problems : public KTextEditor::InlineNoteProvider
{
    Q_OBJECT
public:
    explicit Problems(KTextEditor::Document *document);
    void set(const QList<Problem> &list);
    QString at(int line) const;
    QString under(KTextEditor::Cursor place) const;
    const QList<Problem> &list() const { return m_list; }
    QList<int> inlineNotes(int line) const override;
    QSize inlineNoteSize(const KTextEditor::InlineNote &note) const override;
    void paintInlineNote(const KTextEditor::InlineNote &note, QPainter &painter, Qt::LayoutDirection direction) const override;

private:
    struct Shown {
        std::unique_ptr<KTextEditor::MovingRange> range;
        Problem problem;
    };
    const Shown *shown(int line) const;
    KTextEditor::Document *m_document;
    QList<Problem> m_list;
    std::vector<Shown> m_shown;
};
