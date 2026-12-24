import QtQuick
import QtQuick.Layouts

// One row: optional leading item, title + detail, trailing controls.
RowLayout {
    id: root
    property string title: ""
    property string detail: ""
    property bool code: false
    property alias lead: leadBox.data
    default property alias trail: trailBox.data
    spacing: 12
    Layout.fillWidth: true
    RowLayout { id: leadBox; visible: children.length > 0; Layout.alignment: Qt.AlignVCenter }
    ColumnLayout {
        spacing: 1
        Layout.fillWidth: true
        Label { text: root.title; kind: root.code ? "mono" : "body"; Layout.fillWidth: true; visible: text !== ""; wrapMode: root.code ? Text.WrapAnywhere : Text.Wrap }
        Label { text: root.detail; kind: "small"; Layout.fillWidth: true; visible: text !== "" }
    }
    RowLayout { id: trailBox; spacing: 8; Layout.alignment: Qt.AlignVCenter }
}
