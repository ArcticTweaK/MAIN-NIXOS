#pragma once
#include <QByteArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <optional>

// How language servers and debuggers send messages: JSON with its length in front.
namespace Wire {
inline QByteArray pack(const QJsonObject &message)
{
    const auto body = QJsonDocument(message).toJson(QJsonDocument::Compact);
    return "Content-Length: " + QByteArray::number(body.size()) + "\r\n\r\n" + body;
}

// Takes the first whole message out of what has arrived.
inline std::optional<QJsonObject> take(QByteArray &in)
{
    for (;;) {
        const auto end = in.indexOf("\r\n\r\n");
        if (end < 0)
            return {};
        qsizetype size = -1;
        for (const auto &line : in.left(end).split('\n'))
            if (line.toLower().startsWith("content-length:"))
                size = line.mid(15).trimmed().toLongLong();
        if (size < 0) {
            in.remove(0, end + 4);
            continue;
        }
        if (in.size() < end + 4 + size)
            return {};
        const auto body = in.mid(end + 4, size);
        in.remove(0, end + 4 + size);
        return QJsonDocument::fromJson(body).object();
    }
}
}
