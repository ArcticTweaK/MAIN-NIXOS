import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// One file: its controls on the left, its code on the right, always in step.
Item {
    id: root
    property string file: ""
    property string option: ""
    property string entry: ""
    signal back()
    signal opened(string file, string option)
    readonly property var module: Plan.modules[file] || ({ title: file, file: file, area: "base", areaTitle: "" })
    readonly property var area: Plan.areas.find(a => a.id === module.area) || null
    readonly property var main: Plan.mainSwitch(module)
    readonly property bool wide: width >= 940
    readonly property bool isHost: file === Plan.hostFile
    property bool codeOnly: false
    property string open: ""
    property string words: ""

    // Edits of settings land in the host file, so the code pane can show either one.
    property string shown: file
    property string focusKey: ""
    onFileChanged: { shown = file; open = option || entry; focusKey = entry; words = "" }
    onOptionChanged: { open = option; if (option) locate(Plan.byName[option]) }
    Component.onCompleted: { shown = file; open = option || entry; focusKey = entry; if (option) locate(Plan.byName[option]) }
    function locate(o) {
        if (!o) return
        if (o.here || Plan.pending[o.name]) { shown = Plan.hostFile; focusKey = o.base.concat([o.name]).join(".") }
        else { shown = file; focusKey = "option:" + o.name }
    }

    Fetch { id: got; call: "file"; args: ({ file: root.file, edits: Plan.edits }); after: Plan.stale }
    Fetch { id: other; call: "file"; args: ({ file: root.shown, edits: Plan.edits }); after: Plan.stale }

    readonly property var rows: {
        const out = [], values = got.value ? got.value.values : []
        const terms = words.toLowerCase().split(/\s+/).filter(t => t)
        const fits = text => terms.every(t => text.toLowerCase().includes(t))
        const inGroups = {}
        const groups = []
        for (const e of values) if (e.kind === "packages" && !isHost) e.groups.forEach((g, i) => {
            if (!g.items.length && e.groups.length > 1) return
            if (g.option) inGroups[g.option] = true
            if (fits(g.option + " " + g.items.map(x => x.name).join(" "))) groups.push({ type: "group", id: e.key + ":" + i, group: g, entry: e, index: i })
        })
        const mine = (Plan.byFile[file] || []).filter(o => !(main && o.name === main.name) && !inGroups[o.name] && fits(o.name + " " + o.about))
        if (mine.length) { out.push({ type: "head", id: "h1", title: "Settings", note: "" }); mine.forEach(o => out.push({ type: "option", id: o.name, option: o })) }
        if (groups.length) { out.push({ type: "head", id: "h2", title: "Packages", note: "" }); groups.forEach(g => out.push(g)) }
        let last = null
        for (const e of values) {
            if (e.kind === "packages" && !isHost) continue
            if (!fits(e.key + " " + e.about)) continue
            const inside = e.path.slice(0, -1).filter(p => p !== "config")
            let title = inside.join(" › ")
            if (isHost) title = title.replace(/^arctic › /, "").replace(/^home-manager › users › [^›]+ › arctic( › )?/, "Mine › ").replace(/ › $/, "")
            if (title !== last) out.push({ type: "head", id: "v:" + title, title: last === null && !isHost ? "Written in this file" : "", note: title })
            last = title
            out.push({ type: "value", id: e.key, entry: e })
        }
        return out
    }
    readonly property var siblings: area ? area.modules : []

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        // ── where you are ───────────────────────────────────────────────────
        RowLayout {
            Layout.leftMargin: 22; Layout.rightMargin: 32; Layout.topMargin: 22
            spacing: 12
            IconBtn { glyph: "arrow-left"; tip: "Back to the blueprint"; onClicked: root.back() }
            Icon { name: root.area ? root.area.icon : "file"; size: 24; color: Plan.tint(root.module.area) }
            ColumnLayout {
                spacing: 0
                Layout.fillWidth: true
                Label { text: root.module.title; kind: "title"; font.pixelSize: 24; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap; Accessible.role: Accessible.Heading }
                Label { kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap; text: root.main ? Plan.brief(root.main.about) : root.module.about || root.module.file }
            }
            Label { visible: !!root.main; text: Plan.isOn(root.module) ? "On" : "Off"; color: Theme.mute }
            Toggle { visible: !!root.main; enabled: !Plan.working; on: Plan.isOn(root.module); name: root.module.title; onAsked: v => { Plan.setOption(root.main, v); root.locate(root.main) } }
            Btn { visible: !root.wide; glyph: root.codeOnly ? "sliders-horizontal" : "code"; text: root.codeOnly ? "Controls" : "Code"; onClicked: root.codeOnly = !root.codeOnly }
        }
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 32; Layout.rightMargin: 32; Layout.topMargin: 14; Layout.bottomMargin: 14
            spacing: 6
            Repeater {
                model: root.siblings
                Chip { required property var modelData; module: modelData; area: root.module.area; current: modelData.file === root.file; onClicked: root.opened(modelData.file, "") }
            }
        }

        RowLayout {
            spacing: 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            ColumnLayout {
                visible: root.wide || !root.codeOnly
                spacing: 8
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: root.wide ? root.width * 0.54 : -1
                Layout.leftMargin: 32; Layout.rightMargin: 20
                Field { visible: root.words !== "" || list.count > 14; glyph: "search"; placeholderText: "Find in " + root.module.title; Layout.fillWidth: true; onTextChanged: root.words = text }
                ListView {
                    id: list
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 6
                    bottomMargin: 30
                    cacheBuffer: 600
                    boundsBehavior: Flickable.StopAtBounds
                    C.ScrollBar.vertical: C.ScrollBar {}
                    // A number, not the rows: an edit then updates rows in place instead of
                    // rebuilding the list and losing your place in it.
                    model: root.rows.length
                    function reveal(id) { const n = root.rows.findIndex(r => r.id === id); if (n >= 0) positionViewAtIndex(n, ListView.Center) }
                    onCountChanged: if (root.open) Qt.callLater(reveal, root.open)
                    delegate: Loader {
                        id: slot
                        required property int index
                        readonly property var row: root.rows[index] || ({ type: "", id: "" })
                        width: list.width - 14
                        sourceComponent: ({ head: headRow, option: optionRow, group: groupRow, value: valueRow })[row.type] || null
                        Component {
                            id: headRow
                            ColumnLayout {
                                spacing: 2
                                Label { visible: text !== ""; text: slot.row.title || ""; kind: "title"; font.pixelSize: 17; topPadding: slot.index ? 18 : 2; bottomPadding: 2 }
                                Label { visible: text !== ""; text: slot.row.note || ""; kind: "small"; topPadding: 8; Layout.fillWidth: true; elide: Text.ElideMiddle; wrapMode: Text.NoWrap }
                            }
                        }
                        Component { id: optionRow; SettingRow { option: slot.row.option || null; open: root.open === slot.row.id; onToggled: root.open = open ? "" : slot.row.id; onLocated: root.locate(option) } }
                        Component { id: groupRow; PackageGroup { row: slot.row.type === "group" ? slot.row : null; file: root.file; onLocated: root.locate(option) } }
                        Component { id: valueRow; ValueRow { entry: slot.row.entry || null; file: root.file; open: root.open === slot.row.id; onToggled: root.open = open ? "" : slot.row.id; onLocated: { root.shown = root.file; root.focusKey = slot.row.id } } }
                    }
                    Empty { fetch: got; visible: list.count === 0; empty: root.words ? "Nothing here matches that." : "This file has no single values to switch. Its code is on the right." }
                }
            }
            CodeView {
                visible: root.wide || root.codeOnly
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredWidth: root.wide ? root.width * 0.46 : -1
                data_: root.shown === root.file ? got.value : other.value
                trouble: other.error
                focusKey: root.focusKey
                files: root.isHost ? [{ key: root.file, text: "This file" }] : [{ key: root.file, text: "This file" }, { key: Plan.hostFile, text: "Your choices" }]
                shown: root.shown
                onPicked: file => { root.focusKey = ""; root.shown = file }
            }
        }
    }
}
