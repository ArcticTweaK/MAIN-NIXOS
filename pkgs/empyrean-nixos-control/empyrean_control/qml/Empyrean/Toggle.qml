import QtQuick
import QtQuick.Controls.Basic as C

// Shows `on`; asks through asked(bool). It never flips by itself, because the
// real value only changes when the engine says so.
C.AbstractButton {
    id: root
    property bool on: false
    property string name: ""
    signal asked(bool value)
    implicitWidth: 44
    implicitHeight: 26
    opacity: enabled ? 1 : 0.4
    onClicked: asked(!on)
    Accessible.role: Accessible.CheckBox
    Accessible.name: name
    Accessible.checked: on
    HoverHandler { cursorShape: Qt.PointingHandCursor }
    background: Rectangle {
        radius: 13
        color: root.on ? Theme.blue : Theme.p2
        border.width: root.visualFocus ? 2 : 1
        border.color: root.visualFocus ? Theme.amber : root.on ? Theme.blue : "#5a5a68"
        Behavior on color { ColorAnimation { duration: Theme.quick } }
    }
    contentItem: Item {
        Rectangle {
            width: 18; height: 18; radius: 9
            color: root.on ? "#ffffff" : Theme.mute
            anchors.verticalCenter: parent.verticalCenter
            x: root.on ? parent.width - width - 4 : 4
            Behavior on x { NumberAnimation { duration: Theme.quick; easing.type: Easing.OutCubic } }
        }
    }
}
