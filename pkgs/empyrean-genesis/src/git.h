#pragma once
#include <QMap>
#include <QSet>
#include <QWidget>
#include <functional>
class QLabel;
class QPlainTextEdit;
class QPushButton;
class QTreeWidget;

// The Git page: what changed, a tick for what goes in, a message, Commit, Push.
class Git : public QWidget
{
    Q_OBJECT
public:
    struct Change {
        QString path;
        QChar staged, work; // Git's letters; '?' is a new file
    };
    explicit Git(QWidget *parent = nullptr);
    ~Git() override;
    void setFolder(const QString &folder);
    void refresh();
    QString branch() const { return m_branch; }
    const QMap<QString, QChar> &changes() const { return m_letters; } // full path and letter
    const QSet<QString> &ignored() const { return m_ignored; }
    int count() const { return m_changes.size(); }
    static QList<Change> parse(const QByteArray &status, QString *branch);
    void commit(const QString &message);

Q_SIGNALS:
    void changed();
    void say(const QString &text);
    void diff(const QString &title, const QString &text);

private:
    using Done = std::function<void(int code, const QByteArray &out, const QString &error)>;
    void run(const QStringList &arguments, const Done &done);
    void show(const QByteArray &status);
    void discard(const Change &change);
    void work(const QStringList &arguments, const QString &after);
    QString m_folder, m_root, m_branch;
    QList<Change> m_changes;
    QMap<QString, QChar> m_letters;
    QSet<QString> m_ignored; // full paths that Git leaves out
    QLabel *m_head;
    QPlainTextEdit *m_message;
    QPushButton *m_commit, *m_push, *m_pull;
    QTreeWidget *m_list;
    int m_turn = 0;
    bool m_filling = false;
};
