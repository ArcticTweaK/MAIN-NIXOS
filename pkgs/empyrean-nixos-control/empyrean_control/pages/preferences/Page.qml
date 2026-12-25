import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Preferences"
    property bool auto: Prefs.autostart()
    Panel {
        title: "This app"
        Line { title: "Start when I log in"; detail: "Starts hidden, in the tray."; Toggle { on: page.auto; name: "Start when I log in"; onAsked: v => { Prefs.setAutostart(v); page.auto = Prefs.autostart() } } }
        Line { title: "Keep in the tray"; detail: "Closing the window hides it. The tray icon shows a coloured dot when something needs you."; Toggle { on: Prefs.tray; name: "Keep in the tray"; onAsked: v => Prefs.tray = v } }
        Line { title: "Animations"; detail: "Turn off for less movement."; Toggle { on: Prefs.motion; name: "Animations"; onAsked: v => Prefs.motion = v } }
    }
    Panel {
        title: "Your own pages"
        note: "A page is a folder with page.json and Page.qml. It runs with the same rights as this app, so only switch on pages you wrote or read."
        tools: Btn { glyph: "refresh-cw"; text: "Look again"; onClicked: Prefs.rescan() }
        Repeater {
            model: Prefs.plugins
            Line { id: plug; required property var modelData; title: modelData.title; detail: modelData.about; lead: Icon { name: plug.modelData.icon } Toggle { on: plug.modelData.enabled; name: plug.modelData.title; onAsked: v => Prefs.enablePlugin(plug.modelData.id, v) } }
        }
        Label { visible: Prefs.plugins.length === 0; text: "None yet. They go in " + Prefs.pluginFolder; color: Theme.mute; Layout.fillWidth: true }
    }
    Panel {
        title: "Assistants"
        Line { title: "Claude"; detail: "Uses the Claude Code account on this computer. What you write, and the files and facts it reads to answer, go to Anthropic."; Btn { glyph: "sparkles"; text: "Open"; onClicked: App.go("claude") } }
        Line { visible: Desk.hasAssistant(); title: "Empyrean AI"; detail: "Your own local model. Nothing leaves this computer."; Btn { text: "Open"; onClicked: if (!Desk.assistant()) App.toast("It could not be started.", "bad") } }
    }
    Panel {
        title: "About"
        Line { title: "Empyrean Control Center " + (Engine.version || ""); detail: "Everything it records stays in ~/.local/share/empyrean-control. The window has no network access."; lead: Image { source: "image://theme/empyrean-nixos-control"; sourceSize.width: 40; sourceSize.height: 40 } }
        Line { title: "Admin actions"; detail: Engine.admin ? "Available. Each one asks for your password." : "Not available, because this copy runs from its source folder." }
        Line { title: "Keys"; detail: "Ctrl K searches. Ctrl 1 to Ctrl 9 open pages. Ctrl L opens Claude. Ctrl J shows or hides output." }
    }
}
