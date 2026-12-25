#include "explorer.h"
#include "git.h"
#include <QDir>
#include <QFile>
#include <QFileSystemModel>
#include <QHeaderView>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPainter>
#include <QPainterPath>
#include <QStyledItemDelegate>
using namespace Qt::StringLiterals;

// ── icons ───────────────────────────────────────────────────────────────────
FileIcons &FileIcons::all()
{
    static FileIcons icons;
    return icons;
}

FileIcons::FileIcons() : m_place(QString::fromLatin1(GENESIS_ICONS))
{
    QFile list(m_place + u"/dist/src/vsicons-icon-theme.json"_s);
    if (!list.open(QIODevice::ReadOnly))
        return; // without the set, the desktop's own icons
    const auto o = QJsonDocument::fromJson(list.readAll()).object();
    const auto take = [&o](const QString &name, QHash<QString, QString> &into) {
        const auto all = o[name].toObject();
        for (auto it = all.begin(); it != all.end(); ++it)
            into[it.key().toLower()] = it.value().toString();
    };
    const auto shapes = o[u"iconDefinitions"].toObject();
    for (auto it = shapes.begin(); it != shapes.end(); ++it)
        m_paths[it.key()] = QDir::cleanPath(m_place + u"/dist/src/"_s + it.value()[u"iconPath"].toString());
    take(u"fileNames"_s, m_names);
    take(u"fileExtensions"_s, m_ends);
    take(u"languageIds"_s, m_languages);
    take(u"folderNames"_s, m_folders);
    take(u"folderNamesExpanded"_s, m_open);
}

QIcon FileIcons::load(const QString &id) const
{
    auto &icon = m_loaded[id];
    if (icon.isNull())
        icon = m_paths.contains(id) ? QIcon(m_paths[id]) : QIcon::fromTheme(id.startsWith(u"_f_") || id == u"_file" ? u"text-x-generic"_s : u"folder"_s);
    return icon;
}

QIcon FileIcons::icon(IconType type) const { return load(type == Folder ? u"_folder"_s : u"_file"_s); }
QIcon FileIcons::icon(const QFileInfo &info) const { return info.isDir() ? folder(info.fileName(), false) : file(info.fileName()); }

QIcon FileIcons::file(const QString &given) const
{
    // VS Code knows these by their language, not by their ending.
    static const QHash<QString, QString> languages{
        {u"py"_s, u"python"_s}, {u"cs"_s, u"csharp"_s}, {u"md"_s, u"markdown"_s}, {u"markdown"_s, u"markdown"_s}, {u"sh"_s, u"shellscript"_s}, {u"bash"_s, u"shellscript"_s},
        {u"js"_s, u"javascript"_s}, {u"mjs"_s, u"javascript"_s}, {u"ts"_s, u"typescript"_s}, {u"h"_s, u"c"_s}, {u"hpp"_s, u"cpp"_s}, {u"cc"_s, u"cpp"_s}, {u"yml"_s, u"yaml"_s},
        {u"htm"_s, u"html"_s}, {u"rs"_s, u"rust"_s}, {u"rb"_s, u"ruby"_s}, {u"txt"_s, u"plaintext"_s}, {u"conf"_s, u"ini"_s}, {u"envrc"_s, u"dotenv"_s}, {u"svg"_s, u"svg"_s}, {u"patch"_s, u"diff"_s}};
    const auto name = given.toLower();
    if (m_names.contains(name))
        return load(m_names[name]);
    for (auto at = name.indexOf(u'.'); at >= 0; at = name.indexOf(u'.', at + 1)) { // the longest ending first
        const auto end = name.mid(at + 1);
        if (m_ends.contains(end))
            return load(m_ends[end]);
        const auto language = languages.value(end, end);
        if (m_languages.contains(language))
            return load(m_languages[language]);
    }
    return load(u"_file"_s);
}

QIcon FileIcons::folder(const QString &given, bool open) const
{
    const auto name = given.toLower();
    const auto &names = open ? m_open : m_folders;
    return load(names.value(name, open ? u"_folder_open"_s : u"_folder"_s));
}

// ── the list ────────────────────────────────────────────────────────────────
namespace {
constexpr int Row = 22, Step = 8; // as in VS Code
const QColor Text(0x78, 0x7c, 0x99), Bright(0xa9, 0xb1, 0xd6), Faint(0x51, 0x56, 0x70), Chosen(0x20, 0x23, 0x30), Under(0x1c, 0x1d, 0x29), Guide(0x2b, 0x2b, 0x3b), GuideNear(0x3b, 0x3e, 0x52);

QColor colour(QChar letter)
{
    return letter == u'U' || letter == u'A' || letter == u'R' ? QColor(0x44, 0x9d, 0xab) : letter == u'D' ? QColor(0x91, 0x4c, 0x54) : QColor(0x61, 0x83, 0xbb);
}

class Height : public QStyledItemDelegate
{
public:
    using QStyledItemDelegate::QStyledItemDelegate;
    QSize sizeHint(const QStyleOptionViewItem &, const QModelIndex &) const override { return {60, Row}; }
};
}

Explorer::Explorer(QFileSystemModel *model, Git *git, QWidget *parent) : QTreeView(parent), m_files(model), m_git(git)
{
    setObjectName(u"explorer"_s);
    setHeaderHidden(true);
    setAnimated(false);
    setIndentation(Step);
    setUniformRowHeights(true);
    setExpandsOnDoubleClick(false);
    setMouseTracking(true);
    setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    setVerticalScrollMode(ScrollPerPixel);
    setContextMenuPolicy(Qt::CustomContextMenu);
    setItemDelegate(new Height(this));
    // One click opens a folder.
    connect(this, &QTreeView::clicked, this, [this](const QModelIndex &i) {
        if (m_files->isDir(i))
            setExpanded(i, !isExpanded(i));
    });
    // Git's own folder is not for you to edit.
    connect(model, &QFileSystemModel::directoryLoaded, this, [this](const QString &path) {
        const auto inner = m_files->index(path + u"/.git"_s);
        if (inner.isValid())
            setRowHidden(inner.row(), inner.parent(), true);
    });
}

void Explorer::setFolder(const QString &folder)
{
    m_folder = folder;
    setModel(m_files);
    setRootIndex(m_files->setRootPath(folder));
    for (int i = 1; i < 4; ++i)
        hideColumn(i);
    header()->setStretchLastSection(true);
}

void Explorer::reveal(const QString &file)
{
    if (!file.startsWith(m_folder + u'/') || !model())
        return;
    const auto index = m_files->index(file);
    if (index.isValid() && index != currentIndex()) {
        setCurrentIndex(index);
        scrollTo(index);
    }
}

int Explorer::depth(const QModelIndex &index) const
{
    int d = 0;
    for (auto i = index.parent(); i.isValid() && i != rootIndex(); i = i.parent())
        ++d;
    return d;
}

void Explorer::enterEvent(QEnterEvent *event)
{
    QTreeView::enterEvent(event);
    viewport()->update();
}

void Explorer::leaveEvent(QEvent *event)
{
    QTreeView::leaveEvent(event);
    viewport()->update();
}

void Explorer::drawRow(QPainter *p, const QStyleOptionViewItem &option, const QModelIndex &index) const
{
    const auto file = m_files->fileInfo(index);
    const auto path = m_files->filePath(index);
    const bool folder = file.isDir(), open = isExpanded(index);
    const int d = depth(index), top = option.rect.top(), wide = viewport()->width();
    const auto mouse = viewport()->mapFromGlobal(QCursor::pos());
    const bool inside = viewport()->underMouse();
    const bool chosen = selectionModel()->isSelected(index), over = inside && mouse.y() >= top && mouse.y() < top + Row;
    p->save();
    p->setRenderHint(QPainter::Antialiasing);
    if (chosen || over) {
        p->setPen(Qt::NoPen);
        p->setBrush(chosen ? Chosen : Under);
        p->drawRoundedRect(QRectF(5, top, wide - 10, Row), 3, 3);
    }

    // Lines under the open folders: the one you are in always, the others when the mouse is here.
    const auto near = currentIndex().parent();
    p->setRenderHint(QPainter::Antialiasing, false);
    int level = d - 1;
    for (auto up = index.parent(); up.isValid() && up != rootIndex(); up = up.parent(), --level)
        if (inside || up == near) {
            p->setPen(up == near ? GuideNear : Guide);
            p->drawLine(23 + Step * level, top, 23 + Step * level, top + Row - 1);
        }
    p->setRenderHint(QPainter::Antialiasing);

    // colour and letter from Git
    QColor text = chosen ? Bright : Text;
    QString mark;
    bool dot = false;
    const auto &changes = m_git->changes();
    const auto at = changes.lowerBound(path);
    if (at != changes.end() && at.key() == path) {
        text = colour(at.value());
        mark = at.value();
    } else if (const auto in = changes.lowerBound(path + u'/'); folder && in != changes.end() && in.key().startsWith(path + u'/')) {
        text = colour(in.value());
        dot = true;
    } else {
        for (auto up = path; up.size() > m_folder.size(); up = up.left(up.lastIndexOf(u'/')))
            if (m_git->ignored().contains(up)) {
                text = Faint;
                break;
            }
    }
    if (mark.isEmpty() && file.isSymLink())
        mark = u"↳"_s;

    const int x = Step * d;
    if (folder) {
        p->setPen(QPen(text == Faint ? Faint : Text, 1.2, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
        p->setBrush(Qt::NoBrush);
        const QPointF c(x + 23.5, top + Row / 2.0);
        QPainterPath v;
        if (open) {
            v.moveTo(c + QPointF(-4, -2));
            v.lineTo(c + QPointF(0, 2.2));
            v.lineTo(c + QPointF(4, -2));
        } else {
            v.moveTo(c + QPointF(-2, -4));
            v.lineTo(c + QPointF(2.2, 0));
            v.lineTo(c + QPointF(-2, 4));
        }
        p->drawPath(v);
    }
    const auto name = file.fileName();
    p->setOpacity(text == Faint ? 0.55 : 1);
    (folder ? FileIcons::all().folder(name, open) : FileIcons::all().file(name)).paint(p, QRect(x + 35, top + 3, 16, 16));
    p->setOpacity(1);
    p->setPen(text);
    p->setFont(font());
    const int right = mark.isEmpty() && !dot ? 10 : 30;
    const QRect place(x + 57, top, qMax(0, wide - x - 57 - right), Row);
    p->drawText(place, Qt::AlignVCenter | Qt::AlignLeft, fontMetrics().elidedText(name, Qt::ElideRight, place.width()));
    if (!mark.isEmpty())
        p->drawText(QRect(wide - 32, top, 20, Row), Qt::AlignCenter, mark);
    if (dot) {
        p->setPen(Qt::NoPen);
        auto soft = text;
        soft.setAlphaF(0.6f);
        p->setBrush(soft);
        p->drawEllipse(QPointF(wide - 22, top + Row / 2.0), 3, 3);
    }
    p->restore();
}

// ── the bar ─────────────────────────────────────────────────────────────────
void BarButton::setNumber(int number)
{
    m_number = number;
    update();
}

void BarButton::paintEvent(QPaintEvent *)
{
    QPainter p(this);
    p.setRenderHint(QPainter::Antialiasing);
    const bool lit = isChecked() || underMouse() || hasFocus();
    icon().paint(&p, QRect((width() - 24) / 2, (height() - 24) / 2, 24, 24), Qt::AlignCenter, lit ? QIcon::Active : QIcon::Normal);
    if (m_page && isChecked())
        p.fillRect(QRectF(0, 0, 2, height()), QColor(0x3d, 0x59, 0xa1));
    if (m_number > 0) {
        const auto words = m_number > 99 ? u"99+"_s : QString::number(m_number);
        auto f = font();
        f.setPixelSize(9);
        f.setBold(true);
        p.setFont(f);
        const int w = qMax(16, QFontMetrics(f).horizontalAdvance(words) + 8);
        const QRectF r(qMin(width() - w - 2, 25), 25, w, 16);
        p.setPen(Qt::NoPen);
        p.setBrush(QColor(0x3d, 0x59, 0xa1));
        p.drawRoundedRect(r, 8, 8);
        p.setPen(Qt::white);
        p.drawText(r, Qt::AlignCenter, words);
    }
}
