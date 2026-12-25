#pragma once
#include <QHash>
#include <QJsonArray>
#include <QJsonObject>
#include <QMap>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QWidget>
#include <functional>
class QIODevice;
class QLabel;
class QLineEdit;
class QPlainTextEdit;
class QPushButton;
class QTreeWidget;
class QTreeWidgetItem;

// Holds a running program: stops it at your breakpoints, steps, tells what is in its
// variables. It speaks the Debug Adapter Protocol, the same one VS Code uses, with
// debugpy (Python), java-debug (Java) and netcoredbg (C#).
class Debugger : public QObject
{
    Q_OBJECT
public:
    enum State { Off, Starting, Running, Paused };
    struct Frame {
        int id = 0;
        QString name, file; // no file for code that is not yours to open
        int line = 0; // from 0
    };
    using Answer = std::function<void(const QJsonObject &body, const QString &error)>;
    explicit Debugger(QObject *parent) : QObject(parent) {}
    ~Debugger() override;

    void prepare(); // something has to happen first, such as compiling
    void start(const QStringList &adapter, const QString &request, const QJsonObject &arguments);
    void start(int port, const QString &request, const QJsonObject &arguments);
    void stop();
    void resume(const QString &how = QStringLiteral("continue")); // or next, stepIn, stepOut
    void pause();
    void ask(const QString &command, const QJsonObject &arguments, const Answer &answer = {});
    void evaluate(const QString &expression, const QString &why, const Answer &answer);
    void choose(int frame);

    State state() const { return m_state; }
    const QList<Frame> &frames() const { return m_frames; }
    int frame() const { return m_frame; }
    const QMap<QString, QList<int>> &breaks() const { return m_breaks; } // file and lines, from 0
    void setBreaks(const QString &file, const QList<int> &lines);

Q_SIGNALS:
    void changed(); // another state
    void stopped(const QString &why);
    void chosen(); // another frame: its variables and its place count now
    void breaksChanged();
    void output(const QString &text, bool error);
    void terminal(const QStringList &command, const QString &folder, const QJsonObject &environment);
    void failed(const QString &why);

private:
    void talk(QIODevice *to, const QString &request, const QJsonObject &arguments);
    void hangUp();
    void read();
    void receive(const QJsonObject &message);
    void event(const QString &name, const QJsonObject &body);
    void write(QJsonObject message);
    void sendBreaks(const QString &file);
    void showThread();
    void set(State state);
    State m_state = Off;
    QPointer<QIODevice> m_device;
    QByteArray m_in;
    int m_seq = 0, m_turn = 0, m_frame = 0;
    bool m_configured = false;
    QHash<int, Answer> m_answers;
    QJsonObject m_can; // what this debugger is able to do
    QList<int> m_held; // threads that stand still, the newest last
    QString m_why;
    QList<Frame> m_frames;
    QMap<QString, QList<int>> m_breaks;
};

// The page at the left: variables, watched expressions, who called whom, breakpoints.
class DebugPage : public QWidget
{
    Q_OBJECT
public:
    explicit DebugPage(Debugger *debugger);
    void watch(const QString &expression);
    QStringList watched() const;
    QTreeWidget *variables() const { return m_variables; }
    QTreeWidget *calls() const { return m_calls; }

Q_SIGNALS:
    void go();
    void open(const QString &file, int line);
    void remove(const QString &file, int line); // a breakpoint

private:
    void fill();
    void listBreaks();
    void lookAtWatched();
    void add(QTreeWidget *tree, QTreeWidgetItem *under, const QJsonObject &variable, const QString &path);
    void unfold(QTreeWidgetItem *item);
    Debugger *m_debugger;
    QWidget *m_idle, *m_busy;
    QTreeWidget *m_variables, *m_watch, *m_calls, *m_breaks;
    QHash<QString, QString> m_before, m_now; // values, to show what the last step changed
    QSet<QString> m_unfolded;
    int m_turn = 0;
};

// The tab below: what the debugger says, and a line to ask it something.
class DebugConsole : public QWidget
{
    Q_OBJECT
public:
    explicit DebugConsole(Debugger *debugger);
    void clear();
    void say(const QString &text, const char *color = "#a9b1d6");
    QString text() const;

private:
    QPlainTextEdit *m_text;
    QLineEdit *m_field;
    QStringList m_asked;
    int m_at = 0;
    bool eventFilter(QObject *object, QEvent *event) override;
};
