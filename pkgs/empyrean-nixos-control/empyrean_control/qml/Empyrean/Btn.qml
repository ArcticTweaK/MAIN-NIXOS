import QtQuick
import QtQuick.Controls.Basic as C

// kind: primary (one per view), plain, danger, band (on the blue band)
C.Button {
    id: root
    property string kind: "plain"
    property string glyph: ""
    property string tip: ""
    readonly property color face: kind === "primary" ? Theme.blue : kind === "danger" ? "#3a1a23"
                                : kind === "band" ? "#ffffff" : Theme.p2
    readonly property color word: kind === "primary" ? "#ffffff" : kind === "danger" ? "#ffb3c1"
                                : kind === "band" ? "#00408f" : Theme.ink

    implicitHeight: 36
    leftPadding: 14
    rightPadding: 14
    topPadding: 0
    bottomPadding: 0
    opacity: enabled ? 1 : 0.45
    hoverEnabled: true
    Accessible.name: text
    HoverHandler { cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }
    C.ToolTip.visible: tip !== "" && hovered
    C.ToolTip.text: tip
    C.ToolTip.delay: 500

    contentItem: Item {
        implicitWidth: row.implicitWidth
        implicitHeight: 36
        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8
            Icon { visible: root.glyph !== ""; name: root.glyph; size: 16; color: root.word; anchors.verticalCenter: parent.verticalCenter }
            Label { text: root.text; color: root.word; font.weight: Font.Medium; font.pixelSize: 14; wrapMode: Text.NoWrap; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    background: Rectangle {
        radius: 9
        color: root.down ? Qt.darker(root.face, 1.18) : root.hovered ? Qt.lighter(root.face, root.kind === "band" ? 1 : 1.18) : root.face
        border.width: root.visualFocus ? 2 : root.kind === "plain" ? 1 : 0
        border.color: root.visualFocus ? Theme.amber : Theme.line
        Behavior on color { ColorAnimation { duration: Theme.quick } }
    }
}
