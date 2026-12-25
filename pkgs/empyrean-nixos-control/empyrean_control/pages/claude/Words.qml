import QtQuick
import QtQuick.Layouts
import Empyrean

// Claude's Markdown. Code gets its own box with a copy button; the rest can be selected.
ColumnLayout {
    id: root
    property string text: ""
    readonly property var parts: {
        const out = [], bits = text.split(/^[ \t]*```/m)
        bits.forEach((bit, i) => {
            if (i % 2) {
                const cut = bit.indexOf("\n")
                out.push({ code: true, lang: cut < 0 ? bit : bit.slice(0, cut).trim(), text: cut < 0 ? "" : bit.slice(cut + 1).replace(/\n$/, "") })
            } else {
                // One block per paragraph: Qt's Markdown leaves no gap between them.
                for (const p of bit.split(/\n[ \t]*\n(?![ \t]{2,}\S)/)) if (p.trim()) out.push({ code: false, lang: "", text: p.replace(/^\n+|\s+$/g, "") })
            }
        })
        return out
    }
    spacing: 10
    Repeater {
        model: root.parts.length
        Loader {
            id: slot
            required property int index
            readonly property var part: root.parts[index] || ({ code: false, text: "", lang: "" })
            Layout.fillWidth: true
            sourceComponent: part.code ? box : prose
        }
    }
    component Prose: TextEdit {
        readOnly: true
        selectByMouse: true
        wrapMode: TextEdit.Wrap
        color: Theme.ink
        selectionColor: Theme.blue
        font.family: Theme.sans
        font.pixelSize: 15
    }
    Component {
        id: prose
        Prose {
            text: parent ? parent.part.text : ""
            textFormat: TextEdit.MarkdownText
            onLinkActivated: link => { if (!Desk.openLink(link)) App.toast("That link does not lead to one of your files.", "warn") }
            HoverHandler { cursorShape: parent.hoveredLink ? Qt.PointingHandCursor : Qt.IBeamCursor }
        }
    }
    Component {
        id: box
        Rectangle {
            readonly property var part: parent ? parent.part : ({ text: "", lang: "" })
            implicitHeight: inside.implicitHeight + 24
            radius: 9
            color: Theme.code
            Prose {
                id: inside
                x: 14; y: 12
                width: parent.width - 60
                text: parent.part.text
                color: Theme.codeInk
                wrapMode: TextEdit.WrapAnywhere
                font.family: Theme.mono
                font.pixelSize: 13
                font.features: ({ "liga": 0, "calt": 0 })
            }
            IconBtn { anchors { right: parent.right; top: parent.top; margins: 4 } glyph: "file"; tip: "Copy"; onClicked: { Desk.copy(parent.part.text); App.toast("Copied.", "ok") } }
        }
    }
}
