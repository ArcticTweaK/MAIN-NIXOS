import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import QtQuick.Controls.Basic as C
import Empyrean

// The whole config on one screen: this computer in the middle, wired to every area.
C.ScrollView {
    id: root
    signal opened(string file)
    property string lit: ""      // the area under the pointer
    readonly property bool wired: availableWidth >= 900
    readonly property var host: Plan.areas.find(a => a.side === "centre") || null
    function side(name) { return Plan.areas.filter(a => a.side === name) }
    contentWidth: availableWidth
    contentHeight: columns.implicitHeight + 38
    C.ScrollBar.horizontal.policy: C.ScrollBar.AlwaysOff

    Item {
        width: root.availableWidth
        height: Math.max(columns.implicitHeight + 24, root.height)

        Empty { fetch: Plan.map; x: 32; visible: !Plan.map.value }

        // ── wires, behind everything ────────────────────────────────────────
        Repeater {
            model: root.wired && Plan.map.value ? [leftSide, rightSide] : []
            Item {
                id: bundle
                required property var modelData
                readonly property bool onLeft: modelData === leftSide
                anchors.fill: parent
                Repeater {
                    model: bundle.modelData.cards
                    Shape {
                        id: wire
                        required property int index
                        readonly property var card: bundle.modelData.cardAt(index)
                        readonly property bool hot: !!card && root.lit === card.area.id
                        readonly property real x1: columns.x + centre.x + centre.width / 2 + (bundle.onLeft ? -1 : 1) * hub.width / 2
                        readonly property real y1: columns.y + centre.y + middle.y + hub.y + hub.height / 2 + (index - (bundle.modelData.cards - 1) / 2) * 9
                        readonly property real x2: columns.x + (bundle.onLeft ? leftSide.x + leftSide.width : rightSide.x)
                        readonly property real y2: columns.y + bundle.modelData.y + (card ? card.y : 0) + 24
                        anchors.fill: parent
                        opacity: root.lit === "" ? 0.55 : hot ? 1 : 0.18
                        Behavior on opacity { NumberAnimation { duration: Theme.quick } }
                        ShapePath {
                            strokeColor: wire.card ? Plan.tint(wire.card.area.id) : "transparent"
                            strokeWidth: wire.hot ? 3 : 1.6
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            startX: wire.x1; startY: wire.y1
                            PathCubic {
                                x: wire.x2; y: wire.y2
                                control1X: wire.x1 + (wire.x2 - wire.x1) * 0.55; control1Y: wire.y1
                                control2X: wire.x1 + (wire.x2 - wire.x1) * 0.45; control2Y: wire.y2
                            }
                        }
                    }
                }
            }
        }

        GridLayout {
            id: columns
            visible: !!Plan.map.value
            anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 32; rightMargin: 32; topMargin: root.wired ? 8 : 22 }
            columns: root.wired ? 3 : 1
            columnSpacing: 0
            rowSpacing: 14

            AreaColumn { id: leftSide; areas: root.side("left"); Layout.preferredWidth: 10; Layout.row: root.wired ? 0 : 1; Layout.column: 0; map: root }

            // ── this computer ───────────────────────────────────────────────
            Item {
                id: centre
                Layout.row: 0
                Layout.column: root.wired ? 1 : 0
                Layout.fillWidth: !root.wired
                Layout.preferredWidth: root.wired ? 236 : -1
                Layout.fillHeight: root.wired
                implicitHeight: middle.implicitHeight
                ColumnLayout {
                    id: middle
                    spacing: 10
                    width: root.wired ? 160 : parent.width
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: root.wired ? Math.max(0, (Math.min(centre.height, root.height - 30) - implicitHeight) / 2 - 20) : 0
                    Rectangle {
                        id: hub
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 148; implicitHeight: 148; radius: 74
                        color: Theme.rail
                        border { width: 2; color: Theme.blue }
                        Rectangle { anchors.centerIn: parent; width: 172; height: 172; radius: 86; color: "transparent"; border { width: 1; color: Theme.line } z: -1 }
                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 2
                            Image { source: "image://theme/empyrean-nixos-control"; sourceSize.width: 52; sourceSize.height: 52; Layout.alignment: Qt.AlignHCenter }
                            Label { text: Plan.map.value ? Plan.map.value.host : ""; kind: "title"; Layout.alignment: Qt.AlignHCenter }
                        }
                    }
                    Item { implicitHeight: 12 }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        Repeater {
                            model: root.host ? root.host.modules : []
                            Chip { required property var modelData; module: modelData; area: "host"; width: root.wired ? parent.width : implicitWidth; onClicked: root.opened(modelData.file) }
                        }
                    }
                }
            }

            AreaColumn { id: rightSide; areas: root.side("right"); Layout.preferredWidth: 10; Layout.row: root.wired ? 0 : 2; Layout.column: root.wired ? 2 : 0; map: root }
        }
    }
}
