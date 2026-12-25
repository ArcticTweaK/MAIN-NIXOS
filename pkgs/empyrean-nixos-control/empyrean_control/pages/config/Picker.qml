import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// Search everything nixpkgs has at the version this config is locked to.
C.Popup {
    id: root
    signal picked(string name)
    property string words: ""
    parent: C.Overlay.overlay
    anchors.centerIn: parent
    width: Math.min(620, parent ? parent.width - 60 : 620)
    height: Math.min(560, parent ? parent.height - 80 : 560)
    modal: true
    padding: 16
    C.Overlay.modal: Rectangle { color: "#a0000000" }
    background: Rectangle { color: Theme.rail; radius: 16; border.color: Theme.line }
    onOpened: { input.text = ""; words = ""; found.value = []; input.forceActiveFocus() }
    Timer { id: pause; interval: 280; onTriggered: root.words = input.text.trim() }
    Fetch { id: found; call: "find_packages"; args: ({ words: root.words }); active: root.words.length > 1 }
    // Later, not now: the arguments above have to follow the new words first.
    onWordsChanged: { found.value = []; if (words.length > 1) Qt.callLater(found.load) }
    function choose(row) { if (!row || !row.ok) return; close(); picked(row.name) }
    contentItem: ColumnLayout {
        spacing: 12
        Label { text: "Add a package"; kind: "title" }
        Field { id: input; glyph: "search"; placeholderText: "Name, for example gimp"; Layout.fillWidth: true; onTextChanged: pause.restart(); onAccepted: if (root.words === text.trim() && !found.loading) root.choose((found.value || [])[0]) }
        ListView {
            id: hits
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.words.length > 1 ? found.value || [] : []
            C.ScrollBar.vertical: C.ScrollBar {}
            delegate: C.ItemDelegate {
                id: hit
                required property var modelData
                width: hits.width - 10
                height: 58
                enabled: modelData.ok
                opacity: enabled ? 1 : 0.5
                onClicked: root.choose(modelData)
                HoverHandler { cursorShape: Qt.PointingHandCursor }
                background: Rectangle { radius: 9; color: hit.hovered || hit.visualFocus ? Theme.p2 : "transparent" }
                contentItem: RowLayout {
                    spacing: 12
                    PackIcon { name: hit.modelData.name; size: 28 }
                    ColumnLayout {
                        spacing: 0
                        Layout.fillWidth: true
                        RowLayout {
                            spacing: 8
                            Label { text: hit.modelData.name; font.weight: Font.Medium; wrapMode: Text.NoWrap }
                            Label { text: hit.modelData.version; kind: "small"; wrapMode: Text.NoWrap; elide: Text.ElideRight; Layout.fillWidth: true }
                        }
                        Label { text: hit.modelData.about; kind: "small"; Layout.fillWidth: true; wrapMode: Text.NoWrap; elide: Text.ElideRight }
                    }
                    Label { visible: !hit.modelData.free || !hit.modelData.ok; kind: "small"; text: hit.modelData.ok ? "Not open source" : "Not available"; color: Theme.amber }
                }
            }
            Label {
                x: 4; y: 8; width: parent.width - 8
                visible: hits.count === 0
                color: found.error ? Theme.red : Theme.mute
                text: found.error ? found.error : root.words.length < 2 ? "Type at least two letters." : found.loading ? "Searching…" : "Nothing in nixpkgs has that in its name."
            }
        }
    }
}
