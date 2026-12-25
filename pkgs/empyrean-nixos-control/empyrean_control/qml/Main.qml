import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

C.ApplicationWindow {
    id: win
    width: 1280
    height: 840
    minimumWidth: 760
    minimumHeight: 520
    visible: false
    title: "Empyrean Control Center"
    color: Theme.bg
    property string page: Prefs.page
    readonly property var pageInfo: Prefs.pages.find(p => p.id === page) || Prefs.pages[0]
    readonly property bool slim: width < 1000
    property int job: 0            // the job shown in the drawer
    property bool drawerOpen: false

    C.ToolTip.toolTip.background: Rectangle { color: Theme.p2; radius: 7; border.color: Theme.line }
    C.ToolTip.toolTip.contentItem: Label { text: win.C.ToolTip.toolTip.text; kind: "small"; color: Theme.ink }

    function go(id) {
        if (!Prefs.pages.some(p => p.id === id)) return
        if (page !== id && page !== "claude") App.from = pageInfo.title
        page = id
        Prefs.page = id
    }

    // Hidden in the tray, nobody notices: just become the new version.
    function renew() { if (Engine.outdated && !visible && !Plan.edits.length) Desk.reopen(true) }
    onVisibleChanged: Qt.callLater(renew)
    Connections { target: Engine; function onOutdatedChanged() { win.renew() } }

    Connections {
        target: App
        function onOpenPage(id) { win.go(id) }
        function onToast(text, state) { toasts.add(text, state) }
        function onShowJob(id) { win.job = id; win.drawerOpen = true; drawer.reload() }
        function onWants(action, params, note) {
            const info = App.action(action)
            if (info.confirm || info.typed || note) sheet.ask(info, params, note)
            else win.start(action, params, "")
        }
    }
    property int startId: 0
    function start(action, params, typed) { startId = Engine.request("start", { action: action, params: params, typed: typed }) }
    Connections {
        target: Engine
        function onReply(id, data, error) {
            if (id !== win.startId || !id) return
            win.startId = 0
            if (error !== "") toasts.add(error, "bad")
            else { win.job = data; drawer.reload() }
        }
        function onJobUpdated(job) {
            if (job.state === "running" || !win.visible) return
            // The drawer tells you about the job it is showing; anything else gets a toast.
            if (job.id !== win.job) toasts.add(job.title + ": " + job.summary, job.state)
        }
    }

    Shortcut { sequences: ["Ctrl+K", "Ctrl+F"]; onActivated: palette.open() }
    Shortcut { sequence: "Ctrl+L"; onActivated: win.go("claude") }
    Shortcut { sequence: "Ctrl+J"; onActivated: win.drawerOpen = !win.drawerOpen }
    Shortcut { sequence: "Ctrl+W"; onActivated: win.close() }
    Repeater {
        model: Math.min(9, Prefs.pages.length)
        Item { required property int index; Shortcut { sequence: "Ctrl+" + (index + 1); onActivated: win.go(Prefs.pages[index].id) } }
    }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ── rail ────────────────────────────────────────────────────────────
        Rectangle {
            color: Theme.rail
            Layout.fillHeight: true
            Layout.preferredWidth: win.slim ? 64 : 216
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 2
                RowLayout {
                    Layout.topMargin: 8; Layout.bottomMargin: 12; Layout.leftMargin: win.slim ? 6 : 8
                    spacing: 11
                    Image { source: "image://theme/empyrean-nixos-control"; sourceSize.width: 32; sourceSize.height: 32 }
                    ColumnLayout {
                        visible: !win.slim
                        spacing: 0
                        Label { text: "Empyrean"; font.weight: Font.Bold; font.pixelSize: 16 }
                        Label { text: "Control Center"; kind: "small" }
                    }
                }
                C.AbstractButton {
                    id: finder
                    Layout.fillWidth: true
                    Layout.bottomMargin: 8
                    implicitHeight: 36
                    onClicked: palette.open()
                    Accessible.name: "Search pages, actions, settings and packages"
                    HoverHandler { cursorShape: Qt.PointingHandCursor }
                    background: Rectangle { radius: 9; color: Theme.bg; border.width: finder.visualFocus ? 2 : 1; border.color: finder.visualFocus ? Theme.amber : Theme.line }
                    contentItem: RowLayout {
                        spacing: 8
                        Icon { name: "search"; size: 16; Layout.leftMargin: win.slim ? 13 : 11; Layout.fillWidth: win.slim }
                        Label { visible: !win.slim; text: "Search"; color: Theme.mute; font.pixelSize: 14; Layout.fillWidth: true }
                        Label { visible: !win.slim; text: "Ctrl K"; kind: "small"; font.pixelSize: 12; Layout.rightMargin: 11 }
                    }
                }
                ListView {
                    id: nav
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: Prefs.pages
                    boundsBehavior: Flickable.StopAtBounds
                    spacing: 2
                    delegate: C.AbstractButton {
                        id: tab
                        required property var modelData
                        required property int index
                        readonly property bool on: modelData.id === win.pageInfo.id
                        readonly property bool first: index > 0 && Prefs.pages[index - 1].group !== modelData.group
                        width: nav.width
                        implicitHeight: 38 + (first ? 14 : 0)
                        topPadding: first ? 14 : 0
                        onClicked: win.go(modelData.id)
                        Accessible.name: modelData.title
                        C.ToolTip.visible: win.slim && hover.hovered
                        C.ToolTip.text: modelData.title
                        HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
                        background: Item {
                            Rectangle {
                                anchors { fill: parent; topMargin: tab.first ? 14 : 0 }
                                radius: 9
                                color: tab.on ? Theme.p2 : hover.hovered ? Theme.p1 : "transparent"
                                border.width: tab.visualFocus ? 2 : 0
                                border.color: Theme.amber
                            }
                        }
                        contentItem: RowLayout {
                            spacing: 11
                            Icon { name: tab.modelData.icon; size: 18; color: tab.on ? Theme.sky : Theme.mute; Layout.leftMargin: win.slim ? 13 : 11 }
                            Label { visible: !win.slim; text: tab.modelData.title; font.pixelSize: 14; color: tab.on ? Theme.ink : Theme.mute; font.weight: tab.on ? Font.DemiBold : Font.Normal; elide: Text.ElideRight; wrapMode: Text.NoWrap; Layout.fillWidth: true }
                            Rectangle {
                                visible: need > 0 && !win.slim
                                readonly property int need: tab.modelData.id === "config" ? Plan.edits.length : tab.modelData.id === "claude" ? (Engine.chat.waiting || 0) : Engine.health.filter(r => r.area === tab.modelData.id && (r.state === "bad" || r.state === "warn")).length
                                width: 20; height: 20; radius: 10; color: Theme.amber; Layout.rightMargin: 9
                                Label { anchors.centerIn: parent; text: parent.need; font.pixelSize: 12; font.weight: Font.Bold; color: "#241800" }
                            }
                        }
                    }
                }
                RowLayout {
                    Layout.leftMargin: win.slim ? 16 : 11
                    Layout.topMargin: 6; Layout.bottomMargin: 4
                    spacing: 8
                    Rectangle { width: 8; height: 8; radius: 4; color: Engine.connected ? Theme.ok : Theme.red }
                    Label { visible: !win.slim; kind: "small"; text: Engine.connected ? Engine.host : "Engine is off" }
                }
            }
        }

        // ── page + job drawer ───────────────────────────────────────────────
        ColumnLayout {
            spacing: 0
            Layout.fillWidth: true
            Layout.fillHeight: true
            Rectangle {
                visible: !Engine.connected
                color: "#3a1a23"
                Layout.fillWidth: true
                implicitHeight: 52
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 24; anchors.rightMargin: 16; spacing: 12
                    Icon { name: "triangle-alert"; color: Theme.red }
                    Label { text: "The background engine is not running, so nothing here is live."; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                    Btn { text: "Start it"; onClicked: Desk.startEngine() }
                }
            }
            Rectangle {
                visible: Engine.outdated && Engine.connected
                color: Theme.p2
                Layout.fillWidth: true
                implicitHeight: 52
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 24; anchors.rightMargin: 16; spacing: 12
                    Icon { name: "download"; color: Theme.sky }
                    Label { text: Plan.edits.length ? "A new version of this app is installed. Save or discard your Blueprint changes, then reopen it." : "A new version of this app is installed."; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                    Btn { text: "Reopen"; enabled: !Plan.edits.length; onClicked: Desk.reopen(false) }
                }
            }
            Loader {
                id: view
                Layout.fillWidth: true
                Layout.fillHeight: true
                // Hidden in the tray means no page exists at all.
                active: win.visible
                source: win.pageInfo ? win.pageInfo.url : ""
                focus: true
                Label {
                    visible: view.status === Loader.Error
                    anchors.centerIn: parent
                    width: parent.width - 80
                    horizontalAlignment: Text.AlignHCenter
                    text: "This page has a mistake in it and could not open. The other pages still work."
                    color: Theme.mute
                }
            }

            Rectangle {
                id: drawer
                readonly property var info: Engine.jobs.find(j => j.id === win.job) || null
                property var lines: []
                property int wait: 0
                function reload() { log.clear(); wait = Engine.request("job", { id: win.job }) }
                visible: info !== null
                color: Theme.rail
                Layout.fillWidth: true
                Layout.preferredHeight: !visible ? 0 : win.drawerOpen ? Math.min(380, win.height * 0.48) : 58
                Behavior on Layout.preferredHeight { NumberAnimation { duration: Theme.quick; easing.type: Easing.OutCubic } }
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Connections {
                    target: Engine
                    function onReply(id, data, error) {
                        if (id !== drawer.wait || !data || !data.log) return
                        log.clear()
                        for (const text of data.log) log.append({ row: text })
                        out.positionViewAtEnd()
                    }
                    function onLogLine(id, line) {
                        if (id !== win.job) return
                        const end = out.atYEnd
                        log.append({ row: line })
                        if (log.count > 4000) log.remove(0, 500)
                        if (end) out.positionViewAtEnd()
                    }
                }
                ListModel { id: log }
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0
                    RowLayout {
                        Layout.preferredHeight: 57
                        Layout.leftMargin: 24; Layout.rightMargin: 14
                        spacing: 14
                        Mark { state_: drawer.info ? drawer.info.state : "ok"; size: 20 }
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            Label { text: drawer.info ? drawer.info.title : ""; font.weight: Font.DemiBold; font.pixelSize: 14; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                            Label {
                                kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap
                                text: !drawer.info ? "" : drawer.info.state === "running" ? (drawer.info.step || "Working…") : drawer.info.summary
                            }
                        }
                        Meter {
                            visible: !!drawer.info && drawer.info.state === "running" && drawer.info.progress !== null
                            value: drawer.info && drawer.info.progress ? drawer.info.progress : 0
                            Layout.preferredWidth: 160
                        }
                        Btn { visible: !!drawer.info && drawer.info.stoppable; text: "Stop"; onClicked: Engine.request("stop", { id: win.job }) }
                        Btn { text: win.drawerOpen ? "Hide output" : "Show output"; onClicked: win.drawerOpen = !win.drawerOpen }
                        IconBtn { visible: !!drawer.info && drawer.info.state !== "running"; glyph: "x"; tip: "Close"; onClicked: { win.job = 0; win.drawerOpen = false } }
                    }
                    Rectangle {
                        visible: win.drawerOpen
                        color: Theme.code
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        ListView {
                            id: out
                            anchors.fill: parent; anchors.margins: 12
                            clip: true
                            model: log
                            C.ScrollBar.vertical: C.ScrollBar {}
                            delegate: Label { required property string row; text: row; width: out.width - 14; kind: "mono"; color: Theme.codeInk; wrapMode: Text.WrapAnywhere }
                            Label { visible: log.count === 0; text: "No output."; kind: "small" }
                        }
                    }
                }
            }
        }
    }

    // ── confirmation ────────────────────────────────────────────────────────
    C.Popup {
        id: sheet
        property var info: ({})
        property var params: ({})
        property string note: ""
        function ask(what, how, why) { info = what; params = how; note = why; typed.text = ""; open() }
        function accept() {
            if (!yes.enabled) return
            win.start(info.id, params, typed.text)
            close()
        }
        anchors.centerIn: C.Overlay.overlay
        width: Math.min(480, win.width - 60)
        modal: true
        padding: 24
        C.Overlay.modal: Rectangle { color: "#a0000000" }
        background: Rectangle { color: Theme.p1; radius: 16; border.color: Theme.line }
        onOpened: info.typed ? typed.forceActiveFocus() : yes.forceActiveFocus()
        contentItem: ColumnLayout {
            spacing: 14
            Label { text: (sheet.info.title || "") + "?"; kind: "title"; Layout.fillWidth: true }
            Label { text: sheet.note || sheet.info.confirm || ""; Layout.fillWidth: true; color: Theme.mute }
            Label { visible: !!sheet.info.typed; text: "Type " + (sheet.info.typed || "") + " to continue."; Layout.fillWidth: true }
            Field { id: typed; visible: !!sheet.info.typed; placeholderText: sheet.info.typed || ""; Layout.fillWidth: true; onAccepted: sheet.accept() }
            RowLayout {
                spacing: 8
                Layout.topMargin: 6
                Item { Layout.fillWidth: true }
                Btn { text: "Cancel"; onClicked: sheet.close() }
                Btn { id: yes; text: sheet.info.title || "OK"; kind: sheet.info.danger ? "danger" : "primary"; enabled: !sheet.info.typed || typed.text === sheet.info.typed; onClicked: sheet.accept(); Keys.onReturnPressed: sheet.accept() }
            }
        }
    }

    // ── search ──────────────────────────────────────────────────────────────
    C.Popup {
        id: palette
        x: (win.width - width) / 2
        y: 90
        width: Math.min(600, win.width - 60)
        height: Math.min(460, win.height - 130)
        modal: true
        padding: 14
        C.Overlay.modal: Rectangle { color: "#a0000000" }
        background: Rectangle { color: Theme.rail; radius: 16; border.color: Theme.line }
        onOpened: { Plan.wanted = true; words.text = ""; words.forceActiveFocus() }
        readonly property var found: {
            const terms = words.text.toLowerCase().split(/\s+/).filter(w => w)
            const pages = Prefs.pages.map(p => ({ kind: "page", id: p.id, title: p.title, about: p.about, icon: p.icon, find: p.find }))
            const acts = Engine.actions.filter(a => a.listed).map(a => ({ kind: "action", id: a.id, title: a.title, about: a.about, icon: "play", find: a.find }))
            const fits = r => { const hay = (r.title + " " + r.about + " " + r.find).toLowerCase(); return terms.every(t => hay.includes(t)) }
            const near = pages.concat(acts).filter(fits)
            if (!terms.length) return near
            // Everything in the config too, best names first.
            const files = Object.values(Plan.modules).map(m => ({ kind: "config", title: m.title, about: m.areaTitle + ", " + m.about, icon: "map", find: m.file, where: { file: m.file } }))
            const sets = Plan.all.filter(o => o.declared.length).map(o => ({ kind: "config", title: Plan.label(o), about: "Setting: " + Plan.show(Plan.valueOf(o)) + ". " + Plan.brief(o.about), icon: "settings", find: o.name + " " + o.about + " " + Plan.show(Plan.valueOf(o)), where: { file: o.declared[0], option: o.name } }))
            const packs = Plan.packages.map(p => ({ kind: "config", title: p.name, about: "Package in " + (Plan.modules[p.file] ? Plan.modules[p.file].title : p.file), icon: "package", find: p.about, where: { file: p.file, key: p.key } }))
            const score = r => { const t = r.title.toLowerCase(); return t === terms.join(" ") ? 0 : t.startsWith(terms[0]) ? 1 : t.includes(terms[0]) ? 2 : 3 }
            const deep = files.concat(sets, packs).filter(fits).map((r, i) => [score(r), i, r]).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map(r => r[2])
            return near.concat(deep.slice(0, 40))
        }
        function choose(row) { if (!row) return; close(); row.kind === "page" ? win.go(row.id) : row.kind === "config" ? Plan.open(row.where) : App.run(row.id) }
        contentItem: ColumnLayout {
            spacing: 10
            Field {
                id: words
                glyph: "search"
                placeholderText: "Find a page, action, setting or package"
                Layout.fillWidth: true
                onTextChanged: hits.currentIndex = 0
                Keys.onDownPressed: hits.incrementCurrentIndex()
                Keys.onUpPressed: hits.decrementCurrentIndex()
                onAccepted: palette.choose(palette.found[hits.currentIndex])
            }
            ListView {
                id: hits
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: palette.found
                C.ScrollBar.vertical: C.ScrollBar {}
                delegate: C.ItemDelegate {
                    id: hit
                    required property var modelData
                    required property int index
                    width: hits.width
                    height: 54
                    onClicked: palette.choose(modelData)
                    HoverHandler { onHoveredChanged: if (hovered) hits.currentIndex = hit.index }
                    background: Rectangle { radius: 9; color: hits.currentIndex === hit.index ? Theme.p2 : "transparent" }
                    contentItem: RowLayout {
                        spacing: 12
                        Icon { name: hit.modelData.icon; color: hit.modelData.kind === "page" ? Theme.sky : hit.modelData.kind === "config" ? Theme.mute : Theme.amber }
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            Label { text: hit.modelData.title; font.pixelSize: 14; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                            Label { text: hit.modelData.about; kind: "small"; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                        }
                    }
                }
                Label { visible: hits.count === 0; text: "Nothing matches. Try “rebuild”, “disk” or “backup”."; color: Theme.mute; x: 12; y: 12 }
            }
        }
    }

    // ── toasts ──────────────────────────────────────────────────────────────
    Column {
        id: toasts
        function add(text, state) { stack.append({ text: text, state_: state || "note" }); if (stack.count > 4) stack.remove(0) }
        anchors { right: parent.right; bottom: parent.bottom; margins: 20; bottomMargin: 20 + (drawer.visible ? drawer.height : 0) }
        spacing: 8
        ListModel { id: stack }
        Repeater {
            model: stack
            Rectangle {
                id: slip
                required property string text
                required property string state_
                required property int index
                width: Math.min(420, win.width - 60)
                height: words2.implicitHeight + 26
                radius: 12
                color: Theme.p2
                border.color: Theme.line
                Row {
                    anchors.fill: parent; anchors.margins: 13; spacing: 11
                    Mark { state_: slip.state_ }
                    Label { id: words2; text: slip.text; font.pixelSize: 14; width: parent.width - 34 }
                }
                TapHandler { onTapped: stack.remove(slip.index) }
                Timer { running: true; interval: slip.state_ === "bad" || slip.state_ === "failed" ? 12000 : 6000; onTriggered: stack.remove(slip.index) }
            }
        }
    }
}
