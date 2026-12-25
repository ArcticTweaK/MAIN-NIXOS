#include "window.h"
#include <KAboutData>
#include <KDBusService>
#include <QApplication>
#include <QCommandLineParser>
#include <QDir>

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    KAboutData about(QStringLiteral("empyrean-genesis"), QStringLiteral("Empyrean Code Editor"), QString::fromLatin1(GENESIS_VERSION));
    about.setOrganizationDomain("empyrean.org");
    about.setDesktopFileName(QStringLiteral("empyrean-genesis"));
    KAboutData::setApplicationData(about);
    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("A light code editor."));
    parser.addHelpOption();
    parser.addVersionOption();
    parser.addOption({QStringLiteral("separate"), QStringLiteral("Open a second, separate window.")});
    parser.addPositionalArgument(QStringLiteral("path"), QStringLiteral("A folder or files to open; file:12 goes to line 12."), QStringLiteral("[path...]"));
    parser.process(app);
    KDBusService service(parser.isSet(QStringLiteral("separate")) ? KDBusService::Multiple : KDBusService::Unique);
    Window::dress(app);
    Window window;
    const auto open = [&](const QStringList &paths, const QString &from) {
        for (const auto &p : paths)
            window.openPath(QDir(from).absoluteFilePath(p));
    };
    QObject::connect(&service, &KDBusService::activateRequested, &window, [&](const QStringList &arguments, const QString &from) {
        QCommandLineParser again;
        again.addOption({QStringLiteral("separate"), QString()});
        again.addPositionalArgument(QStringLiteral("path"), QString());
        again.parse(arguments);
        open(again.positionalArguments(), from);
        window.show();
        window.raise();
        window.activateWindow();
    });
    if (parser.positionalArguments().isEmpty())
        window.reopenLast();
    else
        open(parser.positionalArguments(), QDir::currentPath());
    window.show();
    return app.exec();
}
