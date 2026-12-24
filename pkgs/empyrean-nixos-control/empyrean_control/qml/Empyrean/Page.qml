import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C

// The frame of every page: heading, tools, one scrolling column.
Item {
    id: root
    property string title: ""
    property string intro: ""
    property alias tools: toolRow.data
    property alias banner: bannerBox.data
    default property alias body: column.data
    readonly property real wide: column.width
    readonly property bool roomy: width >= 900

    C.ScrollView {
        id: scroll
        anchors.fill: parent
        contentWidth: availableWidth
        C.ScrollBar.horizontal.policy: C.ScrollBar.AlwaysOff
        ColumnLayout {
            width: scroll.availableWidth
            spacing: 0
            ColumnLayout { id: bannerBox; spacing: 0; Layout.fillWidth: true }
            RowLayout {
                visible: root.title !== ""
                Layout.fillWidth: true
                Layout.maximumWidth: 1180
                Layout.alignment: Qt.AlignHCenter
                Layout.leftMargin: 32; Layout.rightMargin: 32; Layout.topMargin: 28
                spacing: 16
                ColumnLayout {
                    spacing: 4
                    Layout.fillWidth: true
                    Label { text: root.title; kind: "big"; Layout.fillWidth: true; Accessible.role: Accessible.Heading }
                    Label { visible: root.intro !== ""; text: root.intro; color: Theme.mute; Layout.fillWidth: true; Layout.maximumWidth: 680 }
                }
                RowLayout { id: toolRow; spacing: 8; Layout.alignment: Qt.AlignTop }
            }
            ColumnLayout {
                id: column
                Layout.fillWidth: true
                Layout.maximumWidth: 1180
                Layout.alignment: Qt.AlignHCenter
                Layout.leftMargin: 32; Layout.rightMargin: 32; Layout.topMargin: 24; Layout.bottomMargin: 40
                spacing: 28
            }
        }
    }
}
