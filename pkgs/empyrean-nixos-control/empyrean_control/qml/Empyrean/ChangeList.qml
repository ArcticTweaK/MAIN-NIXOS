import QtQuick
import QtQuick.Layouts

// The difference between two systems, from the engine's compare().
ColumnLayout {
    id: root
    property var changes: null
    property int limit: 12
    property bool all: false
    readonly property var rows: !changes ? [] : [].concat(
        changes.changed.map(r => ({ name: r.name, text: (r.from || "?") + "  →  " + r.to, tint: Theme.sky, tag: "Changed" })),
        changes.added.map(r => ({ name: r.name, text: r.to, tint: Theme.ok, tag: "Added" })),
        changes.removed.map(r => ({ name: r.name, text: r.to, tint: Theme.red, tag: "Removed" })))
    spacing: 6
    Layout.fillWidth: true
    Label { visible: !!root.changes && !!root.changes.error; text: root.changes ? root.changes.error || "" : ""; color: Theme.red; Layout.fillWidth: true }
    Label { visible: !!root.changes && !root.changes.error && root.rows.length === 0; text: "Same packages. Only settings or services differ."; color: Theme.mute; Layout.fillWidth: true }
    Repeater {
        model: root.all ? root.rows : root.rows.slice(0, root.limit)
        RowLayout {
            required property var modelData
            spacing: 14
            Layout.fillWidth: true
            Label { text: modelData.tag; kind: "small"; color: modelData.tint; Layout.preferredWidth: 64 }
            Label { text: modelData.name; Layout.preferredWidth: Math.min(260, root.width * 0.3); elide: Text.ElideRight; wrapMode: Text.NoWrap }
            Label { text: modelData.text; kind: "mono"; color: Theme.mute; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere }
        }
    }
    RowLayout {
        spacing: 12
        Btn { visible: root.rows.length > root.limit; text: root.all ? "Show fewer" : "Show all " + root.rows.length; onClicked: root.all = !root.all }
        Label { visible: !!root.changes && !!root.changes.size; kind: "small"; text: root.changes ? "Size on disk: " + root.changes.size : "" }
    }
}
