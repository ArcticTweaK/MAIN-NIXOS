import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

Item {
    id: page
    property string view: "switches"
    property string open: ""
    readonly property bool working: App.busy(["build", "apply", "try", "boot", "update", "undo-update", "generation", "set-option", "commit"])
    readonly property var rows: {
        const terms = words.text.toLowerCase().split(/\s+/).filter(t => t)
        return (all.value || []).filter(o => {
            if (view === "switches" && !o.editable) return false
            if (view === "mine" && !o.here) return false
            const hay = (o.name + " " + o.about).toLowerCase()
            return terms.every(t => hay.includes(t))
        }).map(o => Object.assign({ group: o.name.split(".")[1] }, o))
    }
    function show(v) { return v === null || v === undefined ? "not set" : Array.isArray(v) ? (v.length ? v.join(", ") : "empty") : v === true ? "on" : v === false ? "off" : v === "" ? "empty" : String(v) }
    Fetch { id: all; call: "options"; after: ["set-option", "update", "undo-update"] }

    ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: 32; anchors.rightMargin: 32; anchors.topMargin: 28
        spacing: 14
        ColumnLayout {
            spacing: 4
            Label { text: "Settings"; kind: "big" }
            Label { Layout.fillWidth: true; Layout.maximumWidth: 720; color: Theme.mute; text: "Your NixOS options. A switch edits your host file and checks the whole config; if that check fails, the file is put back. Nothing takes effect until you build and apply." }
        }
        RowLayout {
            spacing: 12
            Field { id: words; glyph: "search"; placeholderText: "Search " + (all.value ? all.value.length : "") + " options"; Layout.fillWidth: true }
            Segments { value: page.view; options: [{ key: "switches", text: "Switches" }, { key: "mine", text: "Set by me" }, { key: "all", text: "All" }]; onPicked: key => page.view = key }
            Btn { visible: Engine.candidate !== null || (all.value !== null); glyph: "hammer"; text: "Build"; enabled: !page.working; onClicked: { App.run("build"); App.go("system") } }
        }
        ListView {
            id: list
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: page.rows
            spacing: 4
            bottomMargin: 30
            boundsBehavior: Flickable.StopAtBounds
            C.ScrollBar.vertical: C.ScrollBar {}
            delegate: ColumnLayout {
                id: row
                required property var modelData
                required property int index
                readonly property bool first: index === 0 || page.rows[index - 1].group !== modelData.group
                readonly property bool expanded: page.open === modelData.name
                width: list.width - 16
                spacing: 4
                Label { visible: row.first; text: ({ apps: "Apps", core: "Core", desktop: "Desktop", disk: "Disk", gaming: "Gaming", gpu: "Graphics", network: "Network", security: "Security", virt: "Virtual machines" })[row.modelData.group] || row.modelData.group; kind: "title"; Layout.topMargin: 18; Layout.bottomMargin: 4 }
                Rectangle {
                    color: Theme.p1
                    radius: 10
                    Layout.fillWidth: true
                    implicitHeight: inside.implicitHeight + 24
                    ColumnLayout {
                        id: inside
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12; leftMargin: 16 }
                        spacing: 8
                        RowLayout {
                            spacing: 12
                            ColumnLayout {
                                spacing: 1
                                Layout.fillWidth: true
                                Label { text: row.modelData.name.split(".").slice(2).join(".") || row.modelData.name; font.weight: Font.Medium; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere }
                                Label { visible: !row.expanded && text !== ""; text: row.modelData.about.replace(/^Whether to enable /, "").split(/\n\n|\.\s/)[0].replace(/\s+/g, " ").replace(/\.$/, ""); kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                            }
                            Label { visible: !row.modelData.editable; text: row.modelData.secret ? "hidden" : page.show(row.modelData.value); color: Theme.mute; Layout.maximumWidth: 300; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                            Toggle {
                                visible: row.modelData.editable
                                on: row.modelData.value === true
                                name: row.modelData.name
                                enabled: !page.working
                                onAsked: value => App.run("set-option", { name: row.modelData.name, value: value }, (value ? "Turn on " : "Turn off ") + row.modelData.name + " in your config? You still build and apply afterwards.")
                            }
                            IconBtn { glyph: row.expanded ? "chevron-down" : "chevron-right"; tip: row.expanded ? "Less" : "More"; onClicked: page.open = row.expanded ? "" : row.modelData.name }
                        }
                        ColumnLayout {
                            visible: row.expanded
                            spacing: 6
                            Label { text: row.modelData.about || "No description."; color: Theme.mute; Layout.fillWidth: true; Layout.maximumWidth: 760 }
                            Label { text: row.modelData.name; kind: "mono"; Layout.fillWidth: true; wrapMode: Text.WrapAnywhere }
                            Label { kind: "small"; Layout.fillWidth: true; text: "Now " + (row.modelData.secret ? "hidden" : page.show(row.modelData.value)) + ". Default " + page.show(row.modelData.default) + ". Defined in " + (row.modelData.declared[0] || "?") + (row.modelData.here ? ", set in your host file." : ".") }
                        }
                    }
                }
            }
            Empty { fetch: all; width: parent.width; y: 30; visible: all.value === null || list.count === 0; empty: "Nothing matches that search." }
        }
    }
}
