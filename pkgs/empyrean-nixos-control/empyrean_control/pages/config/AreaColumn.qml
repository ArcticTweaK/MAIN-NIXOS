import QtQuick
import QtQuick.Layouts
import Empyrean

ColumnLayout {
    id: root
    property var areas: []
    property var map: null
    readonly property int cards: rows.count
    // `revision` makes the wires look again once the cards exist.
    property int revision: 0
    function cardAt(index) { return revision >= 0 ? rows.itemAt(index) : null }
    spacing: 10
    Layout.fillWidth: true
    Layout.alignment: Qt.AlignTop

    Repeater {
        id: rows
        model: root.areas
        onItemAdded: root.revision++
        Rectangle {
            id: card
            required property var modelData
            readonly property var area: modelData
            readonly property color tint: Plan.tint(area.id)
            readonly property int on: area.modules.filter(m => Plan.isOn(m)).length
            color: Theme.p1
            radius: Theme.radius
            Layout.fillWidth: true
            implicitHeight: inside.implicitHeight + 21
            HoverHandler { onHoveredChanged: if (hovered) root.map.lit = card.area.id; else if (root.map.lit === card.area.id) root.map.lit = "" }
            ColumnLayout {
                id: inside
                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 10; leftMargin: 13; rightMargin: 13 }
                spacing: 7
                RowLayout {
                    spacing: 9
                    Icon { name: card.area.icon; size: 17; color: card.tint }
                    Label { text: card.area.title; font.weight: Font.DemiBold; Layout.fillWidth: true }
                    Label { visible: Plan.all.length > 0 && card.on < card.area.modules.length; kind: "small"; text: card.on + " of " + card.area.modules.length + " on" }
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 5
                    Repeater {
                        model: card.area.modules
                        Chip { required property var modelData; module: modelData; area: card.area.id; onClicked: root.map.opened(modelData.file) }
                    }
                }
            }
        }
    }
}
