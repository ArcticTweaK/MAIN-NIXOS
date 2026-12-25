import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

Item {
    id: page
    property string view: "map"
    property string file: ""          // the open module; empty shows the views
    property string option: ""
    property string key: ""
    readonly property bool searching: words.text.trim().length > 1
    readonly property var stats: Plan.map.value ? Plan.map.value.stats : null

    function show(file, option, key) { page.option = option || ""; page.key = key || ""; page.file = file }
    function follow() {
        const t = Plan.target
        if (!t) return
        Plan.target = null
        const o = t.option ? Plan.byName[t.option] : null
        show(t.file || (o ? o.declared[0] : ""), t.option, t.key)
    }
    Component.onCompleted: { Plan.wanted = true; follow() }
    Connections { target: Plan; function onTargetChanged() { page.follow() } }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        ColumnLayout {
            visible: page.file === ""
            spacing: 14
            Layout.leftMargin: 32; Layout.rightMargin: 32; Layout.topMargin: 20; Layout.bottomMargin: 10
            RowLayout {
                spacing: 20
                ColumnLayout {
                    spacing: 2
                    Layout.fillWidth: true
                    Label { text: "Blueprint"; kind: "big"; Accessible.role: Accessible.Heading }
                    Label {
                        Layout.fillWidth: true; color: Theme.mute; font.pixelSize: 14; wrapMode: Text.NoWrap; elide: Text.ElideRight
                        text: !page.stats ? "Reading your config…" : page.stats.files + " files, " + (Plan.all.length || "…") + " settings, " + page.stats.packages + " packages"
                    }
                }
                Item { id: roomy; visible: page.width >= 1000; implicitHeight: 38; implicitWidth: 270 }
                Segments {
                    value: page.view
                    options: [{ key: "map", text: "Map" }, { key: "settings", text: "Settings" }, { key: "mine", text: "Set by me" }, { key: "packages", text: "Packages" }]
                    onPicked: key => { page.view = key; words.text = "" }
                }
            }
            Field { id: words; parent: page.width >= 1000 ? roomy : narrow; anchors.fill: parent; glyph: "search"; placeholderText: page.view === "packages" ? "Find a package" : "Find anything"; Keys.onEscapePressed: text = "" }
            Item { id: narrow; visible: page.width < 1000; implicitHeight: 38; Layout.fillWidth: true }
        }
        Loader {
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: page.file !== "" ? moduleView : page.view === "map" && !page.searching ? mapView : foundView
        }
        DraftBar { Layout.fillWidth: true }
    }

    Component { id: mapView; Map { onOpened: file => page.show(file) } }
    Component { id: foundView; Found { view: page.view; words: page.searching ? words.text : ""; onOpened: (file, option, key) => page.show(file, option, key) } }
    Component {
        id: moduleView
        Module {
            file: page.file
            option: page.option
            entry: page.key
            onBack: page.file = ""
            onOpened: (file, option) => page.show(file, option)
        }
    }
}
