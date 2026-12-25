import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// One entry of the chat: what you said, what Claude said, or a thing it did.
Item {
    id: root
    required property int n
    property var item: Engine.chatItem(n) || ({ kind: "", text: "" })
    property bool open: false
    readonly property bool mine: item.kind === "you"
    Connections { target: Engine; function onChatItemChanged(n) { if (n === root.n) root.item = Engine.chatItem(n) } }
    implicitHeight: view.implicitHeight

    Loader {
        id: view
        width: root.width
        sourceComponent: root.mine ? you : root.item.kind === "tool" ? tool : root.item.kind === "claude" ? words : note
    }
    Component {
        id: you
        Item {
            implicitHeight: bubble.height
            Rectangle {
                id: bubble
                anchors.right: parent.right
                width: Math.min(said.implicitWidth + 32, parent.width * 0.8)
                height: said.implicitHeight + 22
                radius: Theme.radius
                color: Theme.p2
                Label { id: said; x: 16; y: 11; width: Math.min(implicitWidth, root.width * 0.8 - 32); text: root.item.text }
            }
        }
    }
    Component { id: words; Words { text: root.item.text } }
    Component { id: note; Label { text: root.item.text; color: root.item.kind === "error" ? Theme.red : Theme.mute } }
    Component {
        id: tool
        ColumnLayout {
            spacing: 6
            C.AbstractButton {
                id: head
                enabled: !!root.item.detail || !!root.item.output
                Layout.fillWidth: true
                implicitHeight: 26
                onClicked: root.open = !root.open
                Accessible.name: root.item.text
                HoverHandler { id: hover; cursorShape: head.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }
                background: Rectangle { radius: 7; color: "transparent"; border.width: head.visualFocus ? 2 : 0; border.color: Theme.amber }
                contentItem: RowLayout {
                    spacing: 9
                    Mark { state_: root.item.state || "done"; size: 15 }
                    Label { text: root.item.text; font.pixelSize: 14; color: hover.hovered ? Theme.ink : Theme.mute; elide: Text.ElideRight; wrapMode: Text.NoWrap; Layout.fillWidth: true }
                    Icon { visible: head.enabled; name: root.open ? "chevron-down" : "chevron-right"; size: 15 }
                }
            }
            Repeater {
                model: root.open ? [root.item.detail, root.item.output].filter(t => t) : []
                Rectangle {
                    id: sheet
                    required property string modelData
                    Layout.fillWidth: true
                    implicitHeight: body.implicitHeight + 20
                    radius: 9
                    color: Theme.code
                    Label { id: body; x: 12; y: 10; width: parent.width - 24; text: sheet.modelData; kind: "mono"; color: Theme.codeInk; wrapMode: Text.WrapAnywhere }
                }
            }
        }
    }
}
