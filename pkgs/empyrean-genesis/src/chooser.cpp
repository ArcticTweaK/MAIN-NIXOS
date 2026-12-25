#include "chooser.h"
#include <QAction>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QTimer>
#include <QVBoxLayout>
using namespace Qt::StringLiterals;

Chooser::Chooser(QWidget *window, const QString &hint, const QList<Choice> &choices) : QFrame(window, Qt::Popup), m_choices(choices)
{
    setAttribute(Qt::WA_DeleteOnClose);
    setObjectName(u"palette"_s);
    for (int i = 0; i < choices.size(); ++i) {
        m_names << choices[i].text;
        m_at.insert(choices[i].text, i);
    }
    auto rows = new QVBoxLayout(this);
    rows->setContentsMargins(8, 8, 8, 8);
    rows->addWidget(m_field = new QLineEdit);
    rows->addWidget(m_list = new QListWidget);
    m_field->setPlaceholderText(hint);
    m_list->setFocusPolicy(Qt::NoFocus);
    m_list->setUniformItemSizes(true);
    connect(m_field, &QLineEdit::textChanged, this, &Chooser::fill);
    connect(m_field, &QLineEdit::returnPressed, this, &Chooser::choose);
    connect(m_list, &QListWidget::itemClicked, this, &Chooser::choose);
    for (const int step : {1, -1}) {
        auto move = new QAction(this);
        move->setShortcut(step > 0 ? Qt::Key_Down : Qt::Key_Up);
        connect(move, &QAction::triggered, this, [this, step] { m_list->setCurrentRow(qBound(0, m_list->currentRow() + step, m_list->count() - 1)); });
        m_field->addAction(move);
    }
    fill();
    resize(qMin(700, window->width() - 60), 420);
    move(window->mapToGlobal(QPoint((window->width() - width()) / 2, 6)));
    show();
    m_field->setFocus();
}

void Chooser::fill()
{
    m_list->clear();
    for (const auto &name : rank(m_names, m_field->text())) {
        const int at = m_at[name];
        auto item = new QListWidgetItem(name, m_list);
        item->setData(Qt::UserRole, at);
        if (!m_choices[at].note.isEmpty()) {
            auto note = new QLabel(m_choices[at].note);
            note->setObjectName(u"note"_s);
            note->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
            note->setAttribute(Qt::WA_TransparentForMouseEvents);
            m_list->setItemWidget(item, note);
        }
    }
    m_list->setCurrentRow(0);
}

void Chooser::choose()
{
    const auto item = m_list->currentItem();
    const auto act = item ? m_choices[item->data(Qt::UserRole).toInt()].act : nullptr;
    auto window = parentWidget();
    close();
    if (act) // after this box has given the keyboard back
        QTimer::singleShot(0, window, act);
}

QStringList Chooser::rank(const QStringList &names, const QString &typed, int most)
{
    const auto want = typed.toLower().remove(u' ');
    QList<QPair<int, QString>> hits;
    for (const auto &name : names) {
        const auto low = name.toLower();
        const auto base = low.mid(low.lastIndexOf(u'/') + 1);
        int score = 0;
        if (want.isEmpty())
            score = 1;
        else if (base.startsWith(want))
            score = 4000;
        else if (base.contains(want))
            score = 3000;
        else if (low.contains(want))
            score = 2000;
        else { // letters in order, anywhere
            int at = -1, from = 0;
            for (const auto c : want) {
                const int next = low.indexOf(c, at + 1);
                if (next < 0) {
                    from = -1;
                    break;
                }
                from += next - at - 1;
                at = next;
            }
            if (from < 0)
                continue;
            score = qMax(1, 1000 - from);
        }
        hits.append({want.isEmpty() ? int(hits.size()) : -score * 1000 + int(qMin(name.size(), qsizetype(999))), name});
    }
    std::sort(hits.begin(), hits.end());
    QStringList best;
    for (const auto &h : std::as_const(hits).mid(0, most))
        best << h.second;
    return best;
}
