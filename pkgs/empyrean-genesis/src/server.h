#pragma once
#include "languages.h"
#include <KTextEditor/Document>
#include <QJsonObject>
#include <QJsonValue>
#include <QPointer>
#include <QProcess>
#include <QSet>
#include <QTimer>
#include <functional>

// One language server: the program that understands a language and knows what a
// name means. It speaks the Language Server Protocol, the same one VS Code uses.
class Server : public QObject
{
    Q_OBJECT
public:
    using Answer = std::function<void(const QJsonValue &)>;
    Server(const Language &language, const QString &folder, QObject *parent);
    ~Server() override;
    void add(KTextEditor::Document *document);
    void remove(KTextEditor::Document *document);
    // Asks about a place in a file. An error or a dead server answers null.
    void ask(const QString &method, KTextEditor::Document *document, KTextEditor::Cursor at, const Answer &answer, QJsonObject more = {});
    void ask(const QString &method, const QJsonObject &params, const Answer &answer);
    void configure(const QJsonObject &settings); // new settings, or the same again to have them reread
    void touched(const QStringList &files); // changed on disk by something else
    bool ready() const { return m_ready; }
    const Language &language() const { return m_language; }
    QString triggers() const { return m_triggers; }

    static KTextEditor::Cursor cursor(const QJsonValue &position);
    static KTextEditor::Range range(const QJsonValue &range);
    static QJsonObject position(KTextEditor::Cursor at);
    static QJsonObject options(int tab, bool spaces);

Q_SIGNALS:
    void changed(); // became ready, or says something new
    void stopped();
    void problems(const QString &file, const QList<Problem> &list);
    void edit(const QJsonObject &workspaceEdit);

private:
    void read();
    void receive(const QJsonObject &message);
    void write(const QJsonObject &message);
    void tell(const QString &method, const QJsonObject &params);
    void flush();
    void again();
    void opened(KTextEditor::Document *document);
    static QString uri(KTextEditor::Document *document);
    Language m_language;
    QString m_folder, m_triggers;
    QProcess m_process;
    QByteArray m_in;
    QTimer m_wait;
    bool m_ready = false, m_again = false;
    int m_id = 0;
    QHash<int, Answer> m_answers;
    QHash<KTextEditor::Document *, int> m_documents; // and their version
    QHash<KTextEditor::Document *, QString> m_uris;
    QSet<KTextEditor::Document *> m_dirty;
};
