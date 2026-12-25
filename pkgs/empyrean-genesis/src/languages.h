#pragma once
#include <QJsonObject>
#include <QList>
#include <QMap>
#include <QRegularExpression>
#include <QString>

// What to do with a kind of file. Read from data/languages.json; entries in
// ~/.config/empyrean-genesis/languages.json replace the ones with the same name.
struct Language {
    QString name;
    QStringList files;
    QString run, check;
    QString debug; // which debugger: python, java or dotnet
    QString build, start; // for debugging: what to do first, and the program itself
    QString id, server; // its name in the Language Server Protocol and the command
    QJsonObject settings;
    bool project = false; // the server runs the project's own build code to understand it
    bool live = false; // check while typing. Off when checking runs the project's own build code.
    QRegularExpression errors;
};

struct Problem {
    QString file; // full path of the real file
    int line = 0, column = -1; // from 0; -1 when the tool does not say
    bool error = true;
    QString text;
    int end = -1; // last column, when known
};

namespace Languages {
QList<Language> parse(const QByteArray &json, QString *trouble = nullptr);
QList<Language> load(const QString &own, QString *trouble = nullptr);
const Language *find(const QList<Language> &all, const QString &file);
// The variables a command may use. They reach the shell as its environment, never
// as part of the command, so a strange file name cannot become a command.
QMap<QString, QString> variables(const QString &file, const QString &root, const QString &out, const QString &text);
QList<Problem> problems(const Language &language, const QString &output, const QMap<QString, QString> &vars);
}
