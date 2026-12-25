import QtQuick
import QtQuick.Layouts
import Empyrean

// Something written straight into this file, outside the arctic.* settings.
Rectangle {
    id: root
    property var entry: null
    property string file: ""
    property bool open: false
    signal toggled()
    signal located()
    readonly property var e: entry || ({ key: "", path: [""], kind: "", code: "", groups: [] })
    readonly property var kinds: ({ bool: "bool", string: "string", number: "number" })
    readonly property bool simple: kinds[e.kind] !== undefined
    readonly property bool listed: e.kind === "list" || e.kind === "packages"
    color: Theme.p1
    radius: 10
    implicitHeight: inside.implicitHeight + 22
    TapHandler { onTapped: { root.toggled(); root.located() } }
    ColumnLayout {
        id: inside
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 11; leftMargin: 16; rightMargin: 14 }
        spacing: 8
        RowLayout {
            spacing: 14
            ColumnLayout {
                spacing: 1
                Layout.fillWidth: true
                Label { text: root.e.path[root.e.path.length - 1]; kind: "mono"; font.pixelSize: 14; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                Label { visible: text !== "" && !root.open; text: Plan.brief(root.e.about); kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
            }
            Label { visible: !root.simple && !root.open; text: root.listed ? (root.e.groups || []).reduce((a, g) => a.concat(g.items.map(i => i.name)), []).join(", ") : root.e.code.replace(/\s+/g, " "); kind: "mono"; color: Theme.mute; Layout.maximumWidth: 260; elide: Text.ElideRight; wrapMode: Text.NoWrap }
            Control {
                visible: root.simple
                enabled: !Plan.working
                kind: root.e.kind === "number" && Number.isInteger(root.e.value) ? "int" : root.kinds[root.e.kind] || "string"
                value: root.e.value
                name: root.e.key
                onPicked: v => { if (v !== null) Plan.put({ op: "set", file: root.file, key: root.e.key, value: v }); root.located() }
            }
        }
        ColumnLayout {
            visible: root.open
            spacing: 8
            Label { visible: root.e.about !== ""; text: root.e.about; color: Theme.mute; Layout.fillWidth: true; Layout.maximumWidth: 700 }
            Label { visible: root.e.cond !== undefined && root.e.cond !== ""; kind: "small"; text: "Only when " + root.e.cond; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere }
            Repeater {
                model: root.listed && root.open ? root.e.groups : []
                Items {
                    required property var modelData
                    required property int index
                    packages: root.e.kind === "packages"
                    items: modelData.items
                    onRemoved: item => { Plan.put({ op: "remove", file: root.file, key: root.e.key, group: index, item: item.text }); root.located() }
                    onAdded: v => { Plan.put({ op: "add", file: root.file, key: root.e.key, group: index, item: v }); root.located() }
                }
            }
            Editor {
                visible: !root.simple && !root.listed
                enabled: !Plan.working
                nix: root.e.kind !== "text"
                text: root.e.kind === "text" ? root.e.value : root.e.code
                onDone: t => { Plan.put(root.e.kind === "text" ? { op: "set", file: root.file, key: root.e.key, value: t } : { op: "code", file: root.file, key: root.e.key, code: t }); root.located() }
            }
        }
    }
}
