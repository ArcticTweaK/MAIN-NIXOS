#pragma once
#include <QFileSystemWatcher>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QTimer>

class QProcess;

// Roblox projects made for Rojo. Two separate things:
// - the map: which file becomes what in the game. Only read, always on, so that
//   suggestions know the game. It goes to a file of ours, not into your project.
// - syncing: the server the Rojo plugin in Studio connects to. It changes the open
//   place, so it only ever starts when you choose it.
class Rojo : public QObject
{
    Q_OBJECT
public:
    explicit Rojo(const QString &map, QObject *parent = nullptr); // map: the file to write
    ~Rojo() override;
    // The project a file belongs to: the one in a folder above it, else the nearest.
    static QString nearest(const QStringList &projects, const QString &file, bool *above = nullptr);
    static QString name(const QString &project);
    void follow(const QString &project); // keeps the map of this project fresh; empty: stop
    QString followed() const { return m_followed; }
    QString map() const { return m_map; }
    void serve(const QString &project);
    void stop();
    QString served() const { return m_served; } // empty when nothing is offered to Studio
    int port() const { return m_port; } // 0 until it listens

Q_SIGNALS:
    void mapped(); // there is a new map
    void touched(const QStringList &files); // scripts changed on disk
    void changed(); // syncing began or ended
    void trouble(const QString &text);

private:
    QProcess *start(const QStringList &arguments, const QString &project);
    void watch();
    QString m_map, m_followed, m_served;
    QProcess *m_mapping = nullptr, *m_serving = nullptr;
    int m_port = 0;
    QFileSystemWatcher m_watcher;
    QSet<QString> m_touched;
    QTimer m_wait;
};
