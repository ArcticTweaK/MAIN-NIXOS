import QtQuick

Rectangle {
    id: root
    property real value: 0   // 0..1
    property color tint: Theme.sky
    implicitHeight: 6
    implicitWidth: 120
    radius: height / 2
    color: Theme.p2
    Rectangle {
        height: parent.height
        radius: parent.radius
        color: root.tint
        width: Math.max(root.value > 0 ? height : 0, parent.width * Math.max(0, Math.min(1, root.value)))
        Behavior on width { NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic } }
    }
}
