import QtQuick
import QtQuick.Controls.Basic as C

C.AbstractButton {
    id: root
    property string glyph: ""
    property string tip: ""
    implicitWidth: 34
    implicitHeight: 34
    opacity: enabled ? 1 : 0.4
    hoverEnabled: true
    Accessible.name: tip
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    C.ToolTip.visible: tip !== "" && hovered
    C.ToolTip.text: tip
    C.ToolTip.delay: 500
    contentItem: Item { Icon { anchors.centerIn: parent; name: root.glyph; size: 17; color: root.hovered ? Theme.ink : Theme.mute } }
    background: Rectangle {
        radius: 9
        color: root.hovered || root.down ? Theme.p2 : "transparent"
        border.width: root.visualFocus ? 2 : 0
        border.color: Theme.amber
    }
}
