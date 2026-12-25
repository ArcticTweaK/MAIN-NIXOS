#pragma once
#include "problems.h"
#include "server.h"
#include <KTextEditor/CodeCompletionModel>
#include <KTextEditor/CodeCompletionModelControllerInterface>
#include <KTextEditor/TextHintInterface>
#include <KTextEditor/View>

// Suggestions while typing and the explanation when the mouse rests on a name.
class Smart : public KTextEditor::CodeCompletionModel, public KTextEditor::CodeCompletionModelControllerInterface, public KTextEditor::TextHintProvider
{
    Q_OBJECT
    Q_INTERFACES(KTextEditor::CodeCompletionModelControllerInterface)
public:
    Smart(KTextEditor::View *view, Server *server, Problems *problems);
    ~Smart() override;
    static QString plain(QString snippet); // a snippet without its $1 marks

    bool shouldStartCompletion(KTextEditor::View *view, const QString &inserted, bool byUser, const KTextEditor::Cursor &at) override;
    void completionInvoked(KTextEditor::View *view, const KTextEditor::Range &range, InvocationType type) override;
    void executeCompletionItem(KTextEditor::View *view, const KTextEditor::Range &word, const QModelIndex &index) const override;
    int rowCount(const QModelIndex &parent = {}) const override;
    QModelIndex index(int row, int column, const QModelIndex &parent = {}) const override;
    QModelIndex parent(const QModelIndex &) const override { return {}; }
    QVariant data(const QModelIndex &index, int role) const override;
    QString textHint(KTextEditor::View *view, const KTextEditor::Cursor &at) override;

private:
    struct Item {
        QString name, arguments, detail;
        int kind;
        QJsonObject raw;
    };
    KTextEditor::View *m_view;
    QPointer<Server> m_server;
    QPointer<Problems> m_problems;
    QList<Item> m_items;
    int m_turn = 0;
};
