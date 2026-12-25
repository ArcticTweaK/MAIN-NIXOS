import QtQuick
import QtQuick.Controls.Basic as C
import Empyrean

// One file of the config. Filled when it is on, an outline when it is off.
C.AbstractButton {
    id: root
    property var module: ({})
    property string area: ""
    property bool current: false
    readonly property color tint: Plan.tint(area)
    readonly property bool on: Plan.isOn(module)
    readonly property bool changed: Plan.touched[module.file] === true
    implicitHeight: 28
    implicitWidth: row.implicitWidth + 20
    hoverEnabled: true
    Accessible.name: module.title + (on ? ", on" : ", off")
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    C.ToolTip.visible: hovered
    C.ToolTip.delay: 500
    C.ToolTip.text: module.file + (module.packages ? "\n" + Theme.plural(module.packages, "package") : "") + (on ? "" : "\nTurned off")
    background: Rectangle {
        radius: 8
        color: !root.on ? (root.hovered ? Theme.p2 : "transparent") : Qt.rgba(root.tint.r, root.tint.g, root.tint.b, root.hovered || root.current ? 0.32 : 0.15)
        border.width: root.visualFocus || root.current ? 2 : root.on ? 0 : 1
        border.color: root.visualFocus ? Theme.amber : root.current ? root.tint : Theme.line
        Behavior on color { ColorAnimation { duration: Theme.quick } }
    }
    contentItem: Item {
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 7
            Rectangle { visible: root.changed; width: 7; height: 7; radius: 4; color: Theme.amber; anchors.verticalCenter: parent.verticalCenter }
            Label { text: root.module.title || ""; font.pixelSize: 13; color: root.on ? Theme.ink : Theme.mute; wrapMode: Text.NoWrap; anchors.verticalCenter: parent.verticalCenter }
        }
    }
}
