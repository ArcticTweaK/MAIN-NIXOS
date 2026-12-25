#pragma once
#include <QAbstractFileIconProvider>
#include <QHash>
#include <QToolButton>
#include <QTreeView>
class Git;
class QFileSystemModel;

// The icons of the vscode-icons extension, chosen by its own list.
class FileIcons : public QAbstractFileIconProvider
{
public:
    static FileIcons &all();
    QIcon icon(IconType type) const override;
    QIcon icon(const QFileInfo &file) const override;
    QIcon file(const QString &name) const;
    QIcon folder(const QString &name, bool open) const;

private:
    FileIcons();
    QIcon load(const QString &id) const;
    QString m_place;
    QHash<QString, QString> m_paths, m_names, m_ends, m_languages, m_folders, m_open;
    mutable QHash<QString, QIcon> m_loaded;
};

// The file list. It draws its rows itself, to look like the one in VS Code.
class Explorer : public QTreeView
{
    Q_OBJECT
public:
    Explorer(QFileSystemModel *model, Git *git, QWidget *parent = nullptr);
    void setFolder(const QString &folder);
    void reveal(const QString &file);

protected:
    void drawRow(QPainter *painter, const QStyleOptionViewItem &option, const QModelIndex &index) const override;
    void drawBranches(QPainter *, const QRect &, const QModelIndex &) const override {}
    void enterEvent(QEnterEvent *event) override;
    void leaveEvent(QEvent *event) override;

private:
    int depth(const QModelIndex &index) const;
    QFileSystemModel *m_files;
    Git *m_git;
    QString m_folder;
};

// A button of the bar at the left: a line when its page is open, a number when there is news.
class BarButton : public QToolButton
{
    Q_OBJECT
public:
    explicit BarButton(bool page) : m_page(page) {}
    void setNumber(int number);
    int number() const { return m_number; }

protected:
    void paintEvent(QPaintEvent *event) override;

private:
    bool m_page;
    int m_number = 0;
};
