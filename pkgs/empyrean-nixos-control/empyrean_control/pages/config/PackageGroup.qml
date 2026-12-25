import QtQuick
import QtQuick.Layouts
import Empyrean

// Packages that come together, with the switch that brings them.
Rectangle {
    id: root
    property var row: null
    property string file: ""
    signal located()
    readonly property var r: row || ({ group: { items: [], cond: "", option: "" }, entry: { key: "" }, index: 0 })
    readonly property var option: Plan.byName[r.group.option] || null
    readonly property bool on: !option || Plan.valueOf(option) !== false
    color: Theme.p1
    radius: 10
    implicitHeight: inside.implicitHeight + 26
    ColumnLayout {
        id: inside
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12; leftMargin: 16; rightMargin: 14 }
        spacing: 10
        RowLayout {
            spacing: 14
            ColumnLayout {
                spacing: 1
                Layout.fillWidth: true
                RowLayout {
                    spacing: 8
                    Rectangle { visible: !!root.option && !!Plan.pending[root.option.name]; width: 8; height: 8; radius: 4; color: Theme.amber }
                    Label { text: root.option ? Plan.label(root.option) : root.r.group.cond ? "Only sometimes" : "Always"; font.weight: Font.Medium; Layout.fillWidth: true }
                }
                Label { visible: text !== ""; kind: "small"; Layout.fillWidth: true; maximumLineCount: 2; elide: Text.ElideRight; text: root.option ? Plan.brief(root.option.about) : root.r.group.cond ? "When " + root.r.group.cond : root.r.entry.key.replace(/^config\./, "") }
            }
            Toggle { visible: !!root.option; enabled: !Plan.working; on: root.on; name: root.option ? root.option.name : ""; onAsked: v => { Plan.setOption(root.option, v); root.located() } }
        }
        Items {
            packages: true
            dim: !root.on
            items: root.r.group.items
            onRemoved: item => Plan.put({ op: "remove", file: root.file, key: root.r.entry.key, group: root.r.index, item: item.text })
            onAdded: v => Plan.put({ op: "add", file: root.file, key: root.r.entry.key, group: root.r.index, item: v })
        }
    }
}
