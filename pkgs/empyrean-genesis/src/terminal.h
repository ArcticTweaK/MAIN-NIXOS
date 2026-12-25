#pragma once
#include <QPointer>
#include <QStringList>
#include <QWidget>
namespace KParts { class ReadOnlyPart; }

// One terminal (KDE's Konsole part). Uses nothing until a program is started.
class Terminal : public QWidget
{
    Q_OBJECT
public:
    explicit Terminal(const QString &idle, QWidget *parent = nullptr);
    ~Terminal() override;
    bool start(const QStringList &command, const QString &folder); // ends what ran before
    void type(const QString &text);
    void end();
    bool running() const;
Q_SIGNALS:
    void changed();

private:
    QPointer<KParts::ReadOnlyPart> m_part;
    QWidget *m_idle;
};
