import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// Your unsaved changes, always in the same place.
Rectangle {
    id: root
    readonly property int count: Plan.edits.length
    readonly property string problem: Plan.report.errors.find(e => e) || Plan.failure
    visible: count > 0 || Plan.saved
    color: Theme.p2
    implicitHeight: row.implicitHeight + 24
    Rectangle { width: parent.width; height: 1; color: Theme.line }
    RowLayout {
        id: row
        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 32; rightMargin: 24 }
        spacing: 10
        Icon { name: root.problem ? "circle-alert" : root.count ? "pencil" : "circle-check"; color: root.problem ? Theme.red : root.count ? Theme.amber : Theme.ok; size: 20 }
        ColumnLayout {
            spacing: 1
            Layout.fillWidth: true
            Label { text: root.count ? Theme.plural(root.count, "unsaved change") : "Saved to your config"; font.weight: Font.DemiBold; Layout.fillWidth: true }
            Label {
                kind: "small"; Layout.fillWidth: true; maximumLineCount: 3; elide: Text.ElideRight
                color: root.problem ? "#ffb3c1" : Theme.mute
                text: root.problem ? root.problem : root.count ? Plan.edits.slice(-3).map(e => Plan.describe(e)).join(",  ") : "Build it to see what changes, then apply."
            }
        }
        Btn { visible: root.count > 0; text: "Review"; glyph: "eye"; onClicked: review.open() }
        Btn { visible: root.count > 0; text: "Discard"; enabled: !Plan.working; onClicked: Plan.clear() }
        Btn { visible: root.count > 0; text: Plan.working ? "Checking…" : "Save"; glyph: "save"; kind: "primary"; enabled: !Plan.working && !Plan.report.errors.some(e => e); onClicked: Plan.save() }
        Btn { visible: root.count === 0; text: "Undo"; glyph: "undo-2"; enabled: !Plan.working; onClicked: App.run("undo-save") }
        Btn { visible: root.count === 0; text: "Build"; glyph: "hammer"; kind: "primary"; enabled: !Plan.working; onClicked: { App.run("build"); App.go("system") } }
    }

    C.Popup {
        id: review
        parent: C.Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(820, parent ? parent.width - 60 : 820)
        height: Math.min(680, parent ? parent.height - 60 : 680)
        modal: true
        padding: 20
        C.Overlay.modal: Rectangle { color: "#a0000000" }
        background: Rectangle { color: Theme.rail; radius: 16; border.color: Theme.line }
        contentItem: ColumnLayout {
            spacing: 14
            RowLayout {
                Label { text: "Your changes"; kind: "title"; Layout.fillWidth: true }
                IconBtn { glyph: "x"; tip: "Close"; onClicked: review.close() }
            }
            C.ScrollView {
                id: pane
                Layout.fillWidth: true
                Layout.fillHeight: true
                contentWidth: availableWidth
                ColumnLayout {
                    width: pane.availableWidth - 12
                    spacing: 6
                    Repeater {
                        model: Plan.edits
                        RowLayout {
                            required property var modelData
                            required property int index
                            readonly property string wrong: Plan.report.errors[index] || ""
                            spacing: 10
                            Layout.fillWidth: true
                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                Label { text: Plan.describe(modelData); Layout.fillWidth: true; wrapMode: Text.Wrap }
                                Label { visible: wrong !== ""; text: wrong; kind: "small"; color: Theme.red; Layout.fillWidth: true }
                            }
                            IconBtn { glyph: "undo-2"; tip: "Take this back"; enabled: !Plan.working; onClicked: Plan.drop(index) }
                        }
                    }
                    Repeater {
                        model: Plan.report.files
                        ColumnLayout {
                            id: part
                            required property var modelData
                            spacing: 6
                            Layout.fillWidth: true
                            Layout.topMargin: 14
                            Label { text: part.modelData.file; kind: "mono"; color: Theme.mute; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere }
                            Rectangle {
                                color: Theme.code
                                radius: 9
                                Layout.fillWidth: true
                                implicitHeight: diff.implicitHeight + 16
                                Column {
                                    id: diff
                                    y: 8
                                    width: parent.width
                                    Repeater {
                                        model: part.modelData.rows
                                        Rectangle {
                                            required property var modelData
                                            width: diff.width
                                            height: modelData.sign === "@" ? 10 : words.implicitHeight + 2
                                            color: modelData.sign === "+" ? "#1f3a2c" : modelData.sign === "-" ? "#3a1f2a" : "transparent"
                                            Label { x: 12; text: parent.modelData.sign.trim(); kind: "mono"; color: parent.modelData.sign === "+" ? Theme.ok : Theme.red; visible: text !== "@" }
                                            Label { id: words; x: 30; width: parent.width - 42; text: parent.modelData.text; kind: "mono"; color: Theme.codeInk; wrapMode: Text.WrapAnywhere }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
