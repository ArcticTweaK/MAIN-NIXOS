import QtQuick
import QtQuick.Controls.Basic as C

Row {
    id: root
    property var options: []   // [{key, text}]
    property var value
    signal picked(var key)
    spacing: 2
    Repeater {
        model: root.options
        C.AbstractButton {
            id: seg
            required property var modelData
            readonly property bool on: modelData.key === root.value
            implicitHeight: 32
            implicitWidth: word.implicitWidth + 24
            onClicked: root.picked(modelData.key)
            Accessible.name: modelData.text
            Accessible.role: Accessible.RadioButton
            Accessible.checked: on
            HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
            background: Rectangle {
                radius: 8
                color: seg.on ? Theme.p2 : hover.hovered ? Theme.p1 : "transparent"
                border.width: seg.visualFocus ? 2 : 0
                border.color: Theme.amber
            }
            contentItem: Item { Label { id: word; anchors.centerIn: parent; text: seg.modelData.text; font.pixelSize: 14; wrapMode: Text.NoWrap; color: seg.on ? Theme.ink : Theme.mute; font.weight: seg.on ? Font.DemiBold : Font.Normal } }
        }
    }
}
