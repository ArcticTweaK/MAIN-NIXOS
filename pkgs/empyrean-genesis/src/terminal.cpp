#include "terminal.h"
#include <KParts/ReadOnlyPart>
#include <KPluginFactory>
#include <QLabel>
#include <QVBoxLayout>
#include <kde_terminal_interface.h>

Terminal::Terminal(const QString &idle, QWidget *parent) : QWidget(parent)
{
    auto box = new QVBoxLayout(this);
    box->setContentsMargins(0, 0, 0, 0);
    auto words = new QLabel(idle);
    words->setObjectName(QStringLiteral("quiet"));
    words->setAlignment(Qt::AlignCenter);
    words->setWordWrap(true);
    box->addWidget(m_idle = words);
}

Terminal::~Terminal()
{
    // Before the widgets go, or the part would report to a half-gone window.
    if (m_part) {
        m_part->disconnect(this);
        delete m_part.data();
    }
}

bool Terminal::start(const QStringList &command, const QString &folder)
{
    end();
    const auto factory = KPluginFactory::loadFactory(KPluginMetaData(QStringLiteral("kf6/parts/konsolepart")));
    auto part = factory ? factory.plugin->create<KParts::ReadOnlyPart>(this, this) : nullptr;
    auto terminal = qobject_cast<TerminalInterface *>(part);
    if (!terminal) {
        delete part;
        return false;
    }
    m_part = part;
    layout()->addWidget(part->widget());
    m_idle->hide();
    terminal->setCurrentProfile(QStringLiteral("EmpyreanGenesis"));
    connect(part, &QObject::destroyed, this, [this] {
        if (!m_part) {
            m_idle->show();
            Q_EMIT changed();
        }
    });
    // Konsole starts in the folder it is told about; env -C is exact for any program.
    terminal->startProgram(QStringLiteral("env"), QStringList{QStringLiteral("env"), QStringLiteral("-C"), folder} + command);
    setFocusProxy(part->widget());
    part->widget()->setFocus();
    Q_EMIT changed();
    return true;
}

void Terminal::type(const QString &text)
{
    if (auto terminal = qobject_cast<TerminalInterface *>(m_part.data()))
        terminal->sendInput(text);
}

void Terminal::end()
{
    if (!m_part)
        return;
    auto part = m_part.data();
    m_part = nullptr;
    part->disconnect(this);
    delete part;
    m_idle->show();
    Q_EMIT changed();
}

bool Terminal::running() const { return m_part; }
