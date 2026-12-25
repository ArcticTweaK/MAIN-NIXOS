#pragma once
#include <QFrame>
#include <functional>
class QLineEdit;
class QListWidget;

struct Choice {
    QString text, note; // note: shown at the right, such as a key
    std::function<void()> act;
};

// The box at the top where you type part of a name and press Enter.
class Chooser : public QFrame
{
    Q_OBJECT
public:
    Chooser(QWidget *window, const QString &hint, const QList<Choice> &choices);
    static QStringList rank(const QStringList &names, const QString &typed, int most = 60);

private:
    void fill();
    void choose();
    QList<Choice> m_choices;
    QHash<QString, int> m_at;
    QStringList m_names;
    QLineEdit *m_field;
    QListWidget *m_list;
};
