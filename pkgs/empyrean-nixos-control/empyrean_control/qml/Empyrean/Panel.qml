import QtQuick
import QtQuick.Layouts

// A titled group. Rows inside are separated by space and hairlines, not boxes.
ColumnLayout {
    id: root
    property string title: ""
    property string note: ""
    property alias tools: toolRow.data
    default property alias body: inner.data
    property int pad: 18
    spacing: 10
    Layout.fillWidth: true

    RowLayout {
        visible: root.title !== ""
        Layout.minimumHeight: 36
        spacing: 10
        Layout.fillWidth: true
        ColumnLayout {
            spacing: 1
            Layout.fillWidth: true
            Label { text: root.title; kind: "title"; Layout.fillWidth: true; Accessible.role: Accessible.Heading }
            Label { visible: root.note !== ""; text: root.note; kind: "small"; Layout.fillWidth: true }
        }
        RowLayout { id: toolRow; spacing: 8; Layout.alignment: Qt.AlignVCenter }
    }
    Rectangle {
        color: Theme.p1
        radius: Theme.radius
        Layout.fillWidth: true
        implicitHeight: inner.implicitHeight + root.pad * 2
        ColumnLayout {
            id: inner
            spacing: 12
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.pad }
        }
    }
}
