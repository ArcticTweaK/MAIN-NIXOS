import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Sandbox"
    intro: "A separate account for programs you do not trust. It cannot read your files, reach your local servers or use your password."
    Fetch { id: got; call: "accounts" }
    Timer { interval: 5000; repeat: true; running: true; onTriggered: got.load() }
    Repeater {
        model: got.value || []
        Panel {
            id: account
            required property var modelData
            title: modelData.name
            note: modelData.active ? "Logged in now" : "Not logged in"
            tools: Btn { visible: account.modelData.name === "sandbox"; glyph: "rotate-ccw"; text: "Reset"; kind: "danger"
                onClicked: App.run("reset-sandbox", {}, "A terminal opens and asks for your password, then asks you to type sandbox. After that everything in " + account.modelData.home + " is deleted, including its Roblox login.") }
            Line { title: "Memory in use"; Label { text: account.modelData.active ? Theme.bytes(account.modelData.memory) : "none"; color: Theme.mute } }
            Line { title: "Programs and threads"; Label { text: account.modelData.tasks; color: Theme.mute } }
            Line { title: "Its files are private from you too"; Label { text: account.modelData.private ? "yes" : "no"; color: Theme.mute } }
        }
    }
    Empty { fetch: got; empty: got.value && got.value.length === 0 ? "There is no other account on this computer." : "" }
    Panel {
        title: "How to use it"
        Label { Layout.fillWidth: true; text: "Switch User from the lock screen or the start menu, then log in as sandbox. Reset it whenever something feels off, or every few days as a habit." }
        Label { Layout.fillWidth: true; color: Theme.mute; text: "Never type your own password while you are inside it." }
    }
}
