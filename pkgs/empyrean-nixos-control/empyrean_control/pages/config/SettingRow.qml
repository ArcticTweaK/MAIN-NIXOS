import QtQuick
import QtQuick.Layouts
import Empyrean

// One arctic.* setting: what it does, its value, and why you set it that way.
Rectangle {
    id: root
    property var option: null
    property bool open: false
    property bool where: false          // also say which part of the config it belongs to
    signal toggled()
    signal located()                    // the row was used, so show its code
    signal follow(string file)
    readonly property var o: option || ({ name: "", about: "", kind: "", declared: [] })
    readonly property var value: Plan.valueOf(option)
    readonly property bool changed: !!Plan.pending[o.name]
    readonly property bool listed: o.kind === "list" || o.kind === "numbers"
    readonly property bool long_: o.kind === "text" || o.kind === "code"
    readonly property bool usable: o.editable === true && !Plan.working
    color: Theme.p1
    radius: 10
    implicitHeight: inside.implicitHeight + 24
    border.width: open ? 1 : 0
    border.color: Theme.line

    TapHandler { onTapped: { root.toggled(); root.located() } }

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
                    Rectangle { visible: root.changed; width: 8; height: 8; radius: 4; color: Theme.amber }
                    Label { text: Plan.label(root.o); font.weight: Font.Medium; elide: Text.ElideRight; wrapMode: Text.NoWrap; Layout.fillWidth: true }
                }
                Label { visible: text !== "" && !root.open; text: (root.where ? Plan.words(root.o.name.split(".")[1]) + (Plan.brief(root.o.about) ? ", " : "") : "") + Plan.brief(root.o.about); kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
            }
            Label { visible: root.o.secret === true; text: "hidden"; color: Theme.mute }
            Label { visible: root.long_ || root.listed && !root.open; text: root.changed && root.o.kind === "code" ? "changed" : Plan.show(root.value); color: Theme.mute; Layout.maximumWidth: 240; elide: Text.ElideRight; wrapMode: Text.NoWrap }
            Control {
                visible: !root.o.secret && !root.long_ && !root.listed
                enabled: root.usable
                kind: root.o.kind; value: root.value; choices: root.o.choices || []; optional: root.o.optional === true
                low: root.o.low === undefined ? null : root.o.low; high: root.o.high === undefined ? null : root.o.high
                name: Plan.label(root.o)
                onPicked: v => { Plan.setOption(root.option, v); root.located() }
            }
        }
        ColumnLayout {
            visible: root.open
            spacing: 10
            Layout.fillWidth: true
            Label { text: (root.o.about || "No description.").replace(/^Whether to enable /, "Turns on "); color: Theme.mute; Layout.fillWidth: true; Layout.maximumWidth: 700 }
            ColumnLayout {
                visible: !!root.o.note
                spacing: 2
                Label { text: "Your note"; kind: "small"; color: Theme.amber }
                Label { text: root.o.note || ""; Layout.fillWidth: true; Layout.maximumWidth: 700; font.pixelSize: 14 }
            }
            Items {
                visible: root.listed
                numbers: root.o.kind === "numbers"
                items: root.listed && Array.isArray(root.value) ? root.value.map(v => ({ text: String(v), name: String(v), about: "", simple: true })) : []
                onRemoved: item => { Plan.setOption(root.option, root.value.filter(v => String(v) !== item.name)); root.located() }
                onAdded: v => { if (root.value.indexOf(v) < 0) Plan.setOption(root.option, root.value.concat([v])); root.located() }
            }
            Editor {
                visible: root.long_ && root.o.editable === true
                enabled: !Plan.working
                nix: root.o.kind === "code"
                text: root.o.kind === "text" ? (root.value || "") : Plan.pending[root.o.name] && Plan.pending[root.o.name].code !== undefined ? Plan.pending[root.o.name].code : (root.o.code || "")
                onDone: t => { if (root.o.kind === "text") Plan.setOption(root.option, t); else Plan.put({ op: "option", name: root.o.name, code: t }); root.located() }
            }
            Label {
                kind: "small"
                Layout.fillWidth: true
                text: root.o.name + "\n" + (root.o.here ? "Set in your host file, line " + root.o.line + "." : (root.o.files || []).length ? "Set by " + root.o.files[0] + "." : "Not set by you, so the default counts.") + " Default: " + Plan.show(root.o.default) + "."
            }
            RowLayout {
                spacing: 8
                Btn { visible: root.changed; text: "Undo this change"; glyph: "undo-2"; onClicked: Plan.dropOption(root.o.name) }
                Btn { visible: root.o.here === true && root.o.key !== "" && !root.changed; enabled: root.usable; text: "Use the default"; glyph: "rotate-ccw"; onClicked: { Plan.put({ op: "reset", name: root.o.name }); root.located() } }
                Btn { visible: root.where; text: "Open its file"; glyph: "code"; onClicked: root.follow(root.o.declared[0]) }
            }
        }
    }
}
