import QtQuick
import QtQuick.Controls.Basic as C

C.TextField {
    id: root
    property string glyph: ""
    implicitHeight: 38
    leftPadding: glyph ? 38 : 12
    color: Theme.ink
    placeholderTextColor: "#8b93a1"
    font.family: Theme.sans
    font.pixelSize: 15
    selectByMouse: true
    selectionColor: Theme.blue
    Accessible.name: placeholderText
    background: Rectangle {
        radius: 9
        color: Theme.p1
        border.width: root.activeFocus ? 2 : 1
        border.color: root.activeFocus ? Theme.sky : Theme.line
        Icon { visible: root.glyph !== ""; name: root.glyph; size: 16; x: 13; anchors.verticalCenter: parent.verticalCenter }
    }
}
