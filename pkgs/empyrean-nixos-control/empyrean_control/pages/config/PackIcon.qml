import QtQuick
import Empyrean

// The app's own icon when the theme has one, a plain box when not.
Item {
    id: root
    property string name: ""
    property int size: 24
    readonly property bool known: name !== "" && Desk.hasIcon(name)
    implicitWidth: size
    implicitHeight: size
    Image { visible: root.known; anchors.fill: parent; source: root.known ? "image://theme/" + root.name : ""; sourceSize.width: root.size; sourceSize.height: root.size }
    Icon { visible: !root.known; anchors.centerIn: parent; name: "package"; size: Math.round(root.size * 0.78) }
}
