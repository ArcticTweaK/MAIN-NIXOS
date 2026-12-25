import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// The lists behind the map: search results, all settings, all packages.
Item {
    id: root
    property string view: "settings"
    property string words: ""
    property string open: ""
    signal opened(string file, string option, string key)
    readonly property var terms: words.toLowerCase().split(/\s+/).filter(t => t)
    function fits(text) { const hay = text.toLowerCase(); return terms.every(t => hay.includes(t)) }
    readonly property var rows: {
        const out = [], mixed = view === "map"
        if (mixed) {
            const files = Object.values(Plan.modules).filter(m => fits(m.title + " " + m.file + " " + m.areaTitle + " " + m.about))
            if (files.length) { out.push({ type: "head", title: "Files" }); files.slice(0, 12).forEach(m => out.push({ type: "file", module: m })) }
        }
        if (mixed || view === "packages") {
            const packs = Plan.packages.filter(p => fits(p.name + " " + p.about))
            if (packs.length && mixed) out.push({ type: "head", title: "Packages" })
            packs.forEach(p => out.push({ type: "package", pack: p }))
        }
        if (view !== "packages") {
            const score = o => terms.length && Plan.label(o).toLowerCase().includes(terms[0]) ? 0 : 1
            const found = Plan.all.filter(o => (view !== "mine" || o.here) && fits(o.name + " " + Plan.label(o) + " " + o.about + " " + o.note + " " + Plan.show(Plan.valueOf(o))))
            if (terms.length) found.sort((a, b) => score(a) - score(b))
            let group = ""
            if (mixed && found.length) out.push({ type: "head", title: "Settings" })
            for (const o of found) {
                const g = o.name.split(".")[1]
                if (!mixed && !terms.length && g !== group) { group = g; out.push({ type: "head", title: ({ gpu: "Graphics", virt: "Virtual machines", dev: "My tools", plasma: "My desktop", shell: "My shell", terminal: "My terminal", home: "My packages" })[g] || Plan.words(g) }) }
                out.push({ type: "option", option: o })
            }
        }
        return out
    }
    ListView {
        id: list
        anchors.fill: parent
        anchors.leftMargin: 32; anchors.rightMargin: 18
        clip: true
        spacing: 5
        bottomMargin: 30
        model: root.rows.length
        boundsBehavior: Flickable.StopAtBounds
        C.ScrollBar.vertical: C.ScrollBar {}
        delegate: Loader {
            id: slot
            required property int index
            readonly property var row: root.rows[index] || ({ type: "" })
            width: list.width - 14
            sourceComponent: ({ head: headRow, option: optionRow, file: fileRow, "package": packRow })[row.type] || null
            Component { id: headRow; Label { text: slot.row.title || ""; kind: "title"; topPadding: slot.index ? 18 : 4; bottomPadding: 4 } }
            Component { id: optionRow; SettingRow { option: slot.row.option || null; where: true; open: !!option && root.open === option.name; onToggled: root.open = open ? "" : option.name; onFollow: file => root.opened(file, option.name, "") } }
            Component {
                id: fileRow
                RowLayout {
                    readonly property var m: slot.row.module || ({ title: "", file: "", area: "" })
                    spacing: 12
                    Chip { module: parent.m; area: parent.m.area; onClicked: root.opened(parent.m.file, "", "") }
                    Label { text: parent.m.file; kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                }
            }
            Component {
                id: packRow
                Rectangle {
                    readonly property var p: slot.row.pack || ({ name: "", about: "", file: "", option: "", cond: "" })
                    readonly property var from: Plan.modules[p.file] || ({ title: "", area: "", areaTitle: "" })
                    readonly property var option: Plan.byName[p.option] || null
                    readonly property bool on: !!from.file && Plan.isOn(from) && (!option || Plan.valueOf(option) !== false)
                    color: over.hovered ? Theme.p2 : Theme.p1
                    radius: 10
                    implicitHeight: 52
                    HoverHandler { id: over; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: root.opened(p.file, "", p.key) }
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
                        spacing: 12
                        PackIcon { name: p.name; size: 26; opacity: on ? 1 : 0.4 }
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            Label { text: p.name; color: on ? Theme.ink : Theme.mute; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                            Label { visible: text !== ""; text: Plan.brief(p.about); kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                        }
                        Label { visible: !on; text: "Off"; kind: "small" }
                        Label { text: from.areaTitle + " › " + from.title; kind: "small"; color: Plan.tint(from.area); wrapMode: Text.NoWrap }
                        Icon { name: "chevron-right"; size: 16 }
                    }
                }
            }
        }
        Empty { fetch: root.view === "packages" ? Plan.map : Plan.options; visible: list.count === 0; y: 8; empty: "Nothing matches that." }
    }
}
