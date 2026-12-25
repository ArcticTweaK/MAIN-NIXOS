import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// Not the usual Page frame: the chat scrolls, the box you type in stays put.
Item {
    id: page
    readonly property var c: Engine.chat
    readonly property var ask: c.ask || null
    property var models: [{ key: "", text: "Usual model" }]
    readonly property var offered: c.models || []
    // Only when the list really changed: a new list would close the open menu.
    onOfferedChanged: if (offered.length && JSON.stringify(offered) !== JSON.stringify(models)) models = offered
    readonly property bool blank: rows.count === 0
    property int first: 0          // older messages wait behind a button
    property int sent: 0
    property bool stick: true

    function fill() {
        const count = Engine.chatCount()
        rows.clear()
        first = Math.max(0, count - 80)
        for (let n = first; n < count; n++) rows.append({ n: n })
        stick = true
        Qt.callLater(toEnd)
    }
    function earlier() {
        const from = Math.max(0, first - 80), before = flick.contentHeight
        for (let n = first - 1; n >= from; n--) rows.insert(0, { n: n })
        first = from
        Qt.callLater(() => { flick.contentY += flick.contentHeight - before })
    }
    function toEnd() { if (stick) flick.contentY = Math.max(0, flick.contentHeight - flick.height) }
    function send(text) {
        if (!text.trim() || c.busy || sent) return
        stick = true
        sent = Engine.request("say", { text: text, page: App.from })
    }
    function set(key, value) { Engine.request("chat_set", { key: key, value: value }) }
    function answer(allow, lasting) { Engine.request("chat_answer", { id: ask.id, allow: allow, lasting: lasting, words: "" }) }

    Component.onCompleted: { fill(); box.text = App.draft; box.cursorPosition = box.length; box.forceActiveFocus() }
    ListModel { id: rows }
    Connections {
        target: Engine
        function onChatReset() { page.fill() }
        function onChatItemChanged(n) { if (n === page.first + rows.count) rows.append({ n: n }) }
        function onReply(id, data, error) {
            if (!id || id !== page.sent) return
            page.sent = 0
            if (error) App.toast(error, "bad")
            else box.clear()
        }
        function onConnectedChanged() { page.sent = 0 }
    }
    Connections { target: App; function onDraftChanged() { if (App.draft !== box.text) { box.text = App.draft; box.cursorPosition = box.length; box.forceActiveFocus() } } }

    component Choice: C.ComboBox {
        id: choice
        property string about: ""
        textRole: "text"; valueRole: "key"
        implicitHeight: 32
        implicitWidth: Math.max(96, face.implicitWidth + 34)
        enabled: !page.c.busy
        opacity: enabled ? 1 : 0.5
        Accessible.name: about
        HoverHandler { id: over; cursorShape: Qt.PointingHandCursor }
        C.ToolTip.visible: over.hovered && !popup.visible
        C.ToolTip.text: about
        C.ToolTip.delay: 500
        background: Rectangle { radius: 8; color: over.hovered ? Theme.p2 : "transparent"; border.width: choice.visualFocus ? 2 : 0; border.color: Theme.amber }
        contentItem: Item { Label { id: face; x: 10; anchors.verticalCenter: parent.verticalCenter; text: choice.displayText; font.pixelSize: 14; color: Theme.mute; wrapMode: Text.NoWrap } }
        indicator: Icon { name: "chevron-down"; size: 14; x: choice.width - 20; anchors.verticalCenter: parent.verticalCenter }
        delegate: C.ItemDelegate {
            id: pick
            required property var modelData
            required property int index
            width: ListView.view.width
            height: modelData.about ? 54 : 36
            background: Rectangle { radius: 7; color: choice.highlightedIndex === pick.index ? Theme.p1 : "transparent" }
            contentItem: Column {
                Label { text: pick.modelData.text; font.pixelSize: 14; font.weight: choice.currentIndex === pick.index ? Font.DemiBold : Font.Normal }
                Label { visible: !!pick.modelData.about; text: pick.modelData.about || ""; kind: "small"; width: parent.width; wrapMode: Text.NoWrap; elide: Text.ElideRight }
            }
        }
        popup: C.Popup {
            y: -height - 4
            width: choice.model.some(m => m.about) ? 330 : 170
            padding: 6
            background: Rectangle { color: Theme.p2; radius: 10; border.color: Theme.line }
            contentItem: ListView { implicitHeight: contentHeight; model: choice.popup.visible ? choice.delegateModel : null; currentIndex: choice.highlightedIndex }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── heading ─────────────────────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 32; Layout.rightMargin: 24; Layout.topMargin: 24; Layout.bottomMargin: 12
            spacing: 6
            Label { text: "Claude"; kind: "big"; Layout.fillWidth: true; Accessible.role: Accessible.Heading }
            Btn { glyph: "history"; text: "Earlier chats"; onClicked: { past.load(); older.open() } }
            Btn { glyph: "plus"; text: "New chat"; enabled: !page.c.busy && !page.blank; onClicked: Engine.request("chat_open", { session: "" }) }
        }

        // ── the chat ────────────────────────────────────────────────────────
        Flickable {
            id: flick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentHeight: list.implicitHeight + 24
            boundsBehavior: Flickable.StopAtBounds
            onContentHeightChanged: page.toEnd()
            onHeightChanged: page.toEnd()
            onMovementEnded: page.stick = atYEnd
            WheelHandler { onWheel: event => { event.accepted = false; settle.restart() } }
            Timer { id: settle; interval: 60; onTriggered: page.stick = flick.contentY >= flick.contentHeight - flick.height - 30 }
            C.ScrollBar.vertical: C.ScrollBar { onPressedChanged: if (!pressed) settle.restart() }
            Column {
                id: list
                width: Math.min(820, flick.width - 64)
                x: (flick.width - width) / 2
                y: 8
                spacing: 16
                Btn { visible: page.first > 0; text: "Show earlier messages"; onClicked: { page.stick = false; page.earlier() } }
                Repeater { model: rows; Message { width: list.width } }
                Row {
                    visible: !!page.c.busy && !page.ask
                    spacing: 10
                    Rectangle {
                        width: 9; height: 9; radius: 5; color: Theme.sky; anchors.verticalCenter: parent.verticalCenter
                        SequentialAnimation on opacity { running: page.c.busy === true && Prefs.motion; loops: Animation.Infinite; NumberAnimation { to: 0.25; duration: 700 } NumberAnimation { to: 1; duration: 700 } }
                    }
                    Label { text: (page.c.doing || "Working") + "…"; kind: "small"; width: Math.min(implicitWidth, list.width - 30); wrapMode: Text.NoWrap; elide: Text.ElideRight }
                }
            }
            // ── nothing said yet ────────────────────────────────────────────
            ColumnLayout {
                visible: page.blank && !page.c.busy
                width: Math.min(620, flick.width - 64)
                x: (flick.width - width) / 2
                y: Math.max(12, (flick.height - implicitHeight) / 2)
                spacing: 14
                Label { text: page.c.installed === false ? "Claude Code is not installed on this computer." : "It can see this computer, your NixOS config, this app and your EMPYREAN project."; kind: "title"; Layout.fillWidth: true }
                Label { text: "It uses your Claude Code account and its limits. What you write, and what it reads to answer, goes to Anthropic. Applying a system still takes you and your password."; color: Theme.mute; Layout.fillWidth: true }
                Repeater {
                    model: ["How is my computer doing right now?", "What changed in my config lately, in plain words?", "What is using the most space, and what is safe to remove?", "Where did I leave off in EMPYREAN?"]
                    C.AbstractButton {
                        id: idea
                        required property string modelData
                        Layout.fillWidth: true
                        implicitHeight: 44
                        enabled: page.c.installed !== false && Engine.connected
                        onClicked: page.send(modelData)
                        Accessible.name: modelData
                        HoverHandler { id: warm; cursorShape: Qt.PointingHandCursor }
                        background: Rectangle { radius: 10; color: warm.hovered ? Theme.p2 : Theme.p1; border.width: idea.visualFocus ? 2 : 0; border.color: Theme.amber }
                        contentItem: Item { Label { x: 8; width: parent.width - 16; anchors.verticalCenter: parent.verticalCenter; text: idea.modelData; wrapMode: Text.NoWrap; elide: Text.ElideRight } }
                    }
                }
            }
        }

        // ── below the chat ──────────────────────────────────────────────────
        ColumnLayout {
            Layout.fillWidth: true
            Layout.maximumWidth: 868
            Layout.alignment: Qt.AlignHCenter
            Layout.leftMargin: 24; Layout.rightMargin: 24; Layout.topMargin: 8; Layout.bottomMargin: 16
            spacing: 10

            Rectangle {     // permission
                visible: page.ask !== null
                color: Theme.p2
                radius: Theme.radius
                border.color: Theme.amber
                Layout.fillWidth: true
                implicitHeight: want.implicitHeight + 32
                ColumnLayout {
                    id: want
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
                    spacing: 12
                    Label { text: "Claude wants to: " + (page.ask ? page.ask.title : ""); font.weight: Font.DemiBold; Layout.fillWidth: true }
                    Label { visible: text !== ""; text: page.ask ? page.ask.why : ""; kind: "small"; Layout.fillWidth: true }
                    Rectangle {
                        visible: !!page.ask && page.ask.detail !== ""
                        color: Theme.code
                        radius: 9
                        clip: true
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(what.implicitHeight + 24, Math.max(90, page.height * 0.32))
                        C.ScrollView {
                            anchors.fill: parent; anchors.margins: 12
                            contentWidth: availableWidth
                            Label { id: what; width: parent.width; text: page.ask ? page.ask.detail : ""; kind: "mono"; lineHeight: 1.2; color: Theme.codeInk; wrapMode: Text.WrapAnywhere }
                        }
                    }
                    Flow {
                        Layout.fillWidth: true
                        spacing: 8
                        Btn { text: "Allow"; kind: "primary"; onClicked: page.answer(true, false) }
                        Btn { visible: !!page.ask && page.ask.lasting.length > 0; text: "Allow for this chat"; tip: page.ask && page.ask.rule ? "Stops asking about: " + page.ask.rule : page.ask && page.ask.edits ? "Stops asking about file changes" : "Stops asking about this folder"; onClicked: page.answer(true, true) }
                        Btn { text: "No"; onClicked: page.answer(false, false) }
                        Label { visible: (page.c.waiting || 0) > 1; text: "and " + (page.c.waiting - 1) + " more after this"; kind: "small"; height: 36; verticalAlignment: Text.AlignVCenter }
                    }
                }
            }
            RowLayout {
                visible: !!page.c.signin
                spacing: 12
                Label { text: "Claude Code is not signed in on this computer."; Layout.fillWidth: true }
                Btn { text: "Sign in"; onClicked: App.run("claude-login") }
            }
            RowLayout {
                visible: !!page.c.touched && !page.c.busy
                spacing: 12
                Icon { name: "hammer"; color: Theme.sky }
                Label { text: "Your config changed. Build it to see what is different; nothing is applied yet."; Layout.fillWidth: true }
                Btn { text: "Build my config"; enabled: !App.busy(["build", "apply"]); onClicked: App.run("build") }
            }

            Rectangle {     // where you type
                color: Theme.p1
                radius: Theme.radius
                border.width: box.activeFocus ? 2 : 1
                border.color: box.activeFocus ? Theme.sky : Theme.line
                Layout.fillWidth: true
                implicitHeight: typing.implicitHeight + 16
                ColumnLayout {
                    id: typing
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                    spacing: 4
                    C.ScrollView {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.min(180, box.implicitHeight)
                        C.TextArea {
                            id: box
                            placeholderText: "Ask Claude"
                            placeholderTextColor: "#8b93a1"
                            color: Theme.ink
                            font.family: Theme.sans
                            font.pixelSize: 15
                            wrapMode: TextEdit.Wrap
                            textFormat: TextEdit.PlainText
                            selectionColor: Theme.blue
                            background: null
                            Accessible.name: "Message to Claude"
                            onTextChanged: App.draft = text
                            Keys.onPressed: event => {
                                if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ShiftModifier)) { event.accepted = true; page.send(text) }
                                else if (event.key === Qt.Key_Escape && page.c.busy) { event.accepted = true; Engine.request("chat_stop", {}) }
                            }
                        }
                    }
                    RowLayout {
                        spacing: 2
                        Choice {
                            about: "What Claude may do without asking"
                            model: [{ key: "manual", text: "Ask first", about: "Asks before it changes or runs things" }, { key: "acceptEdits", text: "Edit freely", about: "Changes files, asks before most commands" }, { key: "auto", text: "Auto", about: "Decides by itself, blocks what looks risky" }]
                            currentIndex: Math.max(0, model.findIndex(m => m.key === page.c.mode))
                            onActivated: i => page.set("mode", model[i].key)
                        }
                        Choice {
                            about: "Model"
                            model: page.models
                            currentIndex: Math.max(0, model.findIndex(m => m.key === page.c.model))
                            onActivated: i => page.set("model", model[i].key)
                        }
                        Choice {
                            about: "Effort: how long it thinks"
                            model: [{ key: "", text: "Usual effort" }, { key: "low", text: "Low" }, { key: "medium", text: "Medium" }, { key: "high", text: "High" }]
                            currentIndex: Math.max(0, model.findIndex(m => m.key === page.c.effort))
                            onActivated: i => page.set("effort", model[i].key)
                        }
                        Item { Layout.fillWidth: true }
                        Btn { visible: !!page.c.busy; glyph: "square"; text: "Stop"; tip: "Esc"; onClicked: Engine.request("chat_stop", {}) }
                        Btn { visible: !page.c.busy; glyph: "arrow-up"; text: "Send"; tip: "Enter. Shift Enter makes a new line."; kind: "primary"; enabled: box.text.trim() !== "" && Engine.connected && page.c.installed !== false; onClicked: page.send(box.text) }
                    }
                }
            }
        }
    }

    // ── earlier chats ───────────────────────────────────────────────────────
    Fetch { id: past; call: "chats" }
    C.Popup {
        id: older
        parent: C.Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(560, page.width - 40)
        height: Math.min(520, page.height - 40)
        modal: true
        padding: 20
        C.Overlay.modal: Rectangle { color: "#a0000000" }
        background: Rectangle { color: Theme.p1; radius: 16; border.color: Theme.line }
        contentItem: ColumnLayout {
            spacing: 12
            Label { text: "Earlier chats"; kind: "title"; Layout.fillWidth: true }
            Label { text: "They also show up in Claude Code when you resume in the nixos-config folder."; kind: "small"; Layout.fillWidth: true }
            ListView {
                id: chats
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 2
                model: past.value || []
                C.ScrollBar.vertical: C.ScrollBar {}
                delegate: C.ItemDelegate {
                    id: chat
                    required property var modelData
                    width: chats.width
                    height: 52
                    enabled: !page.c.busy
                    onClicked: { Engine.request("chat_open", { session: modelData.session }); older.close() }
                    background: Rectangle { radius: 9; color: chat.modelData.session === page.c.session || chat.hovered ? Theme.p2 : "transparent" }
                    contentItem: RowLayout {
                        ColumnLayout {
                            spacing: 0
                            Layout.fillWidth: true
                            Label { text: chat.modelData.title; font.pixelSize: 14; Layout.fillWidth: true; wrapMode: Text.NoWrap; elide: Text.ElideRight }
                            Label { text: Theme.ago(chat.modelData.when); kind: "small" }
                        }
                        IconBtn { glyph: "trash-2"; tip: "Remove from this list"; onClicked: { Engine.request("chat_forget", { session: chat.modelData.session }); again.restart() } }
                    }
                }
                Timer { id: again; interval: 150; onTriggered: past.load() }
                Empty { fetch: past; empty: past.value && past.value.length === 0 ? "None yet." : ""; width: chats.width }
            }
        }
    }
}
