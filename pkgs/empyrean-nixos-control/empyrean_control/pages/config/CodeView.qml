import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean
import EmpyreanNative

// The real file, unsaved changes included. "Edit" turns it into a text editor.
Rectangle {
    id: root
    property var data_: null
    property string trouble: ""
    property var files: []
    property string shown: ""
    property string focusKey: ""
    property bool editing: false
    signal picked(string file)
    readonly property bool ready: !!data_ && data_.file === shown
    readonly property var lines: ready ? data_.lines : []
    readonly property var marks: { const out = {}; if (ready) for (const n of data_.marks) out[n] = true; return out }
    readonly property var focus_: {
        if (!ready || focusKey === "") return null
        if (focusKey.startsWith("option:")) {
            // An option nobody set: show where this file declares it.
            const last = focusKey.split(".").pop()
            const n = data_.text.split("\n").findIndex(l => new RegExp("^\\s*(options\\.)?[\\w.]*\\b" + last + "\\s*=\\s*(lib\\.)?mk").test(l))
            return n >= 0 ? { from: n + 1, to: n + 1 } : null
        }
        const e = data_.values.find(v => v.key === focusKey)
        if (e) return { from: e.line, to: Math.min(e.end, e.line + 30) }
        const inside = data_.values.filter(v => v.key.startsWith(focusKey + "."))
        return inside.length ? { from: inside[0].line, to: inside[inside.length - 1].end } : null
    }
    readonly property var ink: ({ c: "#7f88ad", s: "#9ece6a", n: "#ff9e64", k: "#bb9af7", b: "#ff9e64", a: "#7dcfff", f: "#7aa2f7" })
    function html(segments) {
        let out = ""
        for (const [kind, text] of segments) {
            // Indentation stays, single spaces may wrap.
            const safe = text.replace(/([─═=-])\1{11,}/g, "$1$1$1$1$1$1$1$1").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/^ | (?= )/g, out === "" ? "&nbsp;" : " ").replace(/ {2}/g, "&nbsp; ")
            out += ink[kind] ? "<font color=\"" + ink[kind] + "\">" + safe + "</font>" : safe
        }
        return out
    }
    color: Theme.code
    onShownChanged: { editing = false; code.keep = 0 }
    onFocus_Changed: Qt.callLater(jump)
    function jump() { if (focus_ && !editing) code.positionViewAtIndex(Math.max(0, focus_.from - 1), ListView.Center) }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 12; Layout.rightMargin: 12; Layout.topMargin: 10; Layout.bottomMargin: 8
            spacing: 8
            Segments { visible: root.files.length > 1 && !root.editing; value: root.shown; options: root.files; onPicked: key => root.picked(key) }
            Label { text: root.shown.split("/").slice(-2).join("/"); kind: "mono"; color: Theme.mute; Layout.fillWidth: true; Layout.leftMargin: root.files.length > 1 && !root.editing ? 0 : 6; elide: Text.ElideLeft; wrapMode: Text.NoWrap }
            Btn { visible: !root.editing; glyph: "pencil"; text: "Edit"; enabled: root.ready && !Plan.working; onClicked: { area.text = root.data_.text; root.editing = true; area.forceActiveFocus(); area.cursorPosition = 0 } }
            Btn { visible: root.editing; text: "Cancel"; onClicked: root.editing = false }
            Btn { visible: root.editing; text: "Use this"; kind: "primary"; enabled: area.text !== (root.ready ? root.data_.text : ""); onClicked: { Plan.put({ op: "text", file: root.shown, base: root.data_.base, text: area.text }); root.editing = false } }
        }
        ListView {
            id: code
            property real keep: 0
            visible: !root.editing
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.lines.length
            boundsBehavior: Flickable.StopAtBounds
            bottomMargin: 20
            C.ScrollBar.vertical: C.ScrollBar {}
            onContentYChanged: if (count > 0 && contentY > 0) keep = contentY
            onCountChanged: if (count > 0) Qt.callLater(() => { if (root.focus_) root.jump(); else contentY = Math.min(keep, Math.max(0, contentHeight - height)) })
            delegate: Rectangle {
                id: line
                required property int index
                readonly property bool fresh: root.marks[index + 1] === true
                readonly property bool aimed: !!root.focus_ && index + 1 >= root.focus_.from && index + 1 <= root.focus_.to
                width: code.width
                height: body.implicitHeight
                color: fresh ? "#1f3a2c" : aimed ? "#2a3050" : "transparent"
                Behavior on color { ColorAnimation { duration: Theme.slow } }
                Label { x: 0; width: 44; horizontalAlignment: Text.AlignRight; text: line.index + 1; kind: "mono"; font.pixelSize: 11; color: line.fresh ? Theme.ok : line.aimed ? Theme.sky : "#6b7394"; topPadding: 2 }
                Text {
                    id: body
                    x: 58
                    width: parent.width - x - 14
                    textFormat: Text.StyledText
                    text: root.html(root.lines[line.index] || []) || "&nbsp;"
                    color: Theme.codeInk
                    font.family: Theme.mono
                    font.pixelSize: 12
                    font.features: ({ "liga": 0, "calt": 0 })
                    wrapMode: Text.Wrap
                    topPadding: 1; bottomPadding: 1
                }
            }
            Label { x: 20; y: 12; visible: !root.ready; text: root.trouble || "Loading…"; color: root.trouble ? Theme.red : Theme.mute }
        }
        C.ScrollView {
            visible: root.editing
            Layout.fillWidth: true
            Layout.fillHeight: true
            C.TextArea {
                id: area
                color: Theme.codeInk
                font.family: Theme.mono
                font.pixelSize: 13
                leftPadding: 20; rightPadding: 20; bottomPadding: 30
                wrapMode: TextEdit.NoWrap
                selectByMouse: true
                selectionColor: Theme.blue
                Accessible.name: "Code of " + root.shown
                background: null
                Keys.onTabPressed: insert(cursorPosition, "  ")
                NixColors { document: area.textDocument }
            }
        }
    }
}
