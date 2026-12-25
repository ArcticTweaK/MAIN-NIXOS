import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// The things in a list, with a cross on each and a way to add one.
Flow {
    id: root
    property var items: []         // [{ text, name, about, simple }]
    property bool packages: false
    property bool dim: false
    property bool numbers: false
    signal removed(var item)
    signal added(var value)
    spacing: 6
    Layout.fillWidth: true

    Repeater {
        model: root.items
        Rectangle {
            id: tag
            required property var modelData
            height: 32
            width: Math.min(root.width, bits.implicitWidth + 18)
            radius: 8
            color: Theme.p2
            opacity: root.dim ? 0.55 : 1
            HoverHandler { id: over }
            C.ToolTip.visible: over.hovered && !!modelData.about
            C.ToolTip.delay: 400
            C.ToolTip.text: String(modelData.about || "").slice(0, 400)
            RowLayout {
                id: bits
                anchors { fill: parent; leftMargin: 10; rightMargin: 4 }
                spacing: 7
                PackIcon { visible: root.packages; name: root.packages ? tag.modelData.name : ""; size: 18 }
                Label { text: tag.modelData.name; font.pixelSize: 14; wrapMode: Text.NoWrap; elide: Text.ElideMiddle; Layout.fillWidth: true }
                C.AbstractButton {
                    id: cross
                    visible: tag.modelData.simple
                    enabled: !Plan.working
                    implicitWidth: 24; implicitHeight: 24
                    hoverEnabled: true
                    Accessible.name: "Remove " + tag.modelData.name
                    onClicked: root.removed(tag.modelData)
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    background: Rectangle { radius: 6; color: cross.hovered ? "#3a1a23" : "transparent"; border.width: cross.visualFocus ? 2 : 0; border.color: Theme.amber }
                    contentItem: Item { Icon { anchors.centerIn: parent; name: "x"; size: 13; color: cross.hovered ? Theme.red : Theme.mute } }
                }
            }
        }
    }
    Btn {
        visible: root.packages
        implicitHeight: 32
        glyph: "plus"
        text: "Add"
        enabled: !Plan.working
        onClicked: finder.open()
        Picker { id: finder; onPicked: name => root.added(name) }
    }
    Field {
        visible: !root.packages
        width: 170; height: 32
        implicitHeight: 32
        glyph: "plus"
        font.pixelSize: 14
        placeholderText: "Add"
        enabled: !Plan.working
        validator: root.numbers ? digits : null
        onAccepted: { if (text.trim() !== "") root.added(root.numbers ? parseInt(text) : text.trim()); text = "" }
        IntValidator { id: digits; bottom: 0 }
    }
}
