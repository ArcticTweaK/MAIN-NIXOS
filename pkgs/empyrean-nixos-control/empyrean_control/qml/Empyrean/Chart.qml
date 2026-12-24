import QtQuick
import QtQuick.Layouts
import EmpyreanNative

// A graph with its legend, scale and time labels.
ColumnLayout {
    id: root
    property string title: ""
    property var series: []      // [{name, values, color, now}]
    property var times: []
    property real ceiling: 0
    property real start: 0
    property real end: 0
    property string topText: ""
    property alias plotHeight: plot.implicitHeight
    spacing: 8
    Layout.fillWidth: true

    RowLayout {
        spacing: 16
        Layout.fillWidth: true
        Label { text: root.title; font.weight: Font.DemiBold; Layout.fillWidth: true; wrapMode: Text.NoWrap; elide: Text.ElideRight }
        Repeater {
            model: root.series
            Row {
                required property var modelData
                spacing: 6
                Rectangle { width: 12; height: 3; radius: 2; color: modelData.color; anchors.verticalCenter: parent.verticalCenter }
                Label { text: modelData.name + (modelData.now ? "  " + modelData.now : ""); kind: "small"; wrapMode: Text.NoWrap }
            }
        }
    }
    Graph {
        id: plot
        implicitHeight: 130
        Layout.fillWidth: true
        series: root.series
        times: root.times
        ceiling: root.ceiling
        start: root.start
        end: root.end
        Label { visible: root.times.length < 2; anchors.centerIn: parent; text: "Collecting. The graph fills in as time passes."; kind: "small" }
        Label { visible: root.topText !== "" && root.times.length >= 2; text: root.topText; kind: "small"; font.pixelSize: 12; x: 6; y: 3 }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: root.times.length >= 2
        function stamp(t) { return Qt.formatDateTime(new Date(t * 1000), (root.end || root.times[root.times.length - 1]) - (root.start || root.times[0]) > 90000 ? "d MMM" : "HH:mm") }
        Label { kind: "small"; text: root.times.length ? parent.stamp(root.start || root.times[0]) : "" }
        Item { Layout.fillWidth: true }
        Label { kind: "small"; text: "now" }
    }
}
