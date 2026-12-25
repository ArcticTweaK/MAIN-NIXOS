import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "EMPYREAN"
    intro: "Your study pages, live. Save a file and the open page reloads by itself."
    readonly property var s: got.value || ({ exists: true, mode: "", groups: [], recent: [] })
    property string next: ""       // a page waiting for the server to start
    property int wait: 0
    Fetch { id: got; call: "site" }
    Timer { interval: 4000; repeat: true; running: true; onTriggered: got.load() }
    Connections {
        target: Engine
        function onReply(id, data, error) {
            if (id !== page.wait || !id) return
            page.wait = 0
            if (error) { App.toast(error, "bad"); return }
            got.value = data
            if (page.next && (data.mode === "app" || data.mode === "five")) Desk.openLink(page.next)
            page.next = ""
        }
    }
    function turn(on) { wait = Engine.request("site", { on: on }) }
    function show(url) {
        if (s.mode === "app" || s.mode === "five") Desk.openLink(url)
        else if (s.mode === "taken") App.toast("Another program is using this address, so the page cannot open.", "warn")
        else { next = url; turn(true) }
    }
    function edit(path) { if (!Desk.edit(path)) App.toast("VS Code could not be opened.", "bad") }
    function area(name) {
        const known = { "0-root": "What it is", "1-run": "Every day", "2-baseline": "Baseline", "3-cores": "Cores", "4-cs": "Computer science", "5-extensions": "Extensions", "6-school": "School", "": "Other pages" }
        return known[name] || name
    }

    tools: [
        Btn { glyph: "code"; text: "Open in VS Code"; enabled: page.s.exists; onClicked: page.edit(page.s.folder) },
        Btn { glyph: "sparkles"; text: "Ask Claude"; onClicked: App.ask("In my EMPYREAN project, ") }
    ]

    Panel {
        visible: got.value !== null && page.s.exists
        Line {
            title: ({ app: "Live", five: "Live through VS Code", taken: "The address is taken", off: "Not live" })[page.s.mode] || "Checking…"
            detail: ({
                app: "Only your account on this computer can open it. If you press Go Live in VS Code too, it picks another address, and your saved marks will not show there.",
                five: "Five Server in VS Code is already serving this folder at the same address. The buttons below use it.",
                taken: "Another program is using port 5500. Close it, then turn this on.",
                off: "Opening a page turns it on."
            })[page.s.mode] || ""
            lead: Rectangle { width: 10; height: 10; radius: 5; color: page.s.mode === "app" || page.s.mode === "five" ? Theme.ok : page.s.mode === "taken" ? Theme.amber : Theme.mute }
            Toggle { visible: page.s.mode === "app" || page.s.mode === "off"; on: page.s.mode === "app"; name: "Serve the pages"; onAsked: v => page.turn(v) }
        }
    }
    Empty { fetch: got; empty: page.s.exists ? "" : "There is no folder at " + page.s.folder + "." }

    StudyPath { visible: page.s.groups.length > 0; groups: page.s.groups; roomy: page.roomy; onOpen: url => page.show(url) }

    GridLayout {
        visible: page.s.groups.length > 0
        columns: page.roomy ? 2 : 1
        columnSpacing: 28; rowSpacing: 28
        Layout.fillWidth: true
        Repeater {
            model: page.s.groups
            Panel {
                id: group
                required property var modelData
                Layout.alignment: Qt.AlignTop
                Layout.preferredWidth: 1
                title: page.area(modelData.name)
                Repeater {
                    model: group.modelData.pages
                    Line {
                        id: row
                        required property var modelData
                        title: modelData.title
                        detail: "Changed " + Theme.ago(modelData.changed)
                        IconBtn { glyph: "pencil"; tip: "Edit " + row.modelData.file; onClicked: page.edit(row.modelData.path) }
                        Btn { text: "Open"; onClicked: page.show(row.modelData.url) }
                    }
                }
            }
        }
    }
    Panel {
        visible: page.s.recent.length > 0
        title: "Changed last"
        Repeater {
            model: page.s.recent
            Line {
                id: late
                required property var modelData
                title: modelData.file
                code: true
                Label { text: Theme.ago(late.modelData.changed); kind: "small" }
                IconBtn { glyph: "pencil"; tip: "Edit in VS Code"; onClicked: page.edit(late.modelData.path) }
            }
        }
    }
}
