import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Health"
    intro: Engine.healthTime ? "Checked " + Theme.ago(Engine.healthTime) + ". It runs by itself every five minutes." : "Checking…"
    tools: Btn { glyph: "refresh-cw"; text: "Check now"; onClicked: { Engine.request("check", {}); logs.load() } }
    Fetch { id: logs; call: "errors"; after: ["reset-failed"] }

    Panel {
        title: "All checks"
        tools: Btn { visible: Engine.health.some(r => r.id.startsWith("units-") && r.state === "bad"); text: "Clear failed markers"; onClicked: App.run("reset-failed") }
        Repeater { model: Engine.health; CheckLine { required property var modelData; check: modelData } }
    }
    GridLayout {
        columns: page.roomy ? 2 : 1
        columnSpacing: 24; rowSpacing: 24
        uniformCellWidths: true
        Layout.fillWidth: true
        Panel {
            title: "Crashes this week"
            Layout.alignment: Qt.AlignTop
            Repeater {
                model: logs.value ? logs.value.crashes : []
                Line { required property var modelData; title: modelData.name; Label { text: Theme.plural(modelData.count, "time"); color: Theme.mute } }
            }
            Empty { fetch: logs; empty: logs.value && logs.value.crashes.length === 0 ? "None. Good." : "" }
        }
        Panel {
            title: "Scheduled jobs"
            Layout.alignment: Qt.AlignTop
            Repeater {
                model: logs.value ? logs.value.timers : []
                Line { required property var modelData; title: modelData.unit; detail: "Last ran " + Theme.ago(modelData.last); Label { text: Theme.until(modelData.next); kind: "small"; wrapMode: Text.NoWrap } }
            }
            Empty { fetch: logs }
        }
    }
    Panel {
        title: "Errors in the last 24 hours"
        note: "Grouped, most frequent first. Many are harmless noise from desktop programs."
        Repeater {
            model: logs.value ? logs.value.errors.slice(0, 25) : []
            Line { required property var modelData; title: modelData.message; code: true; detail: modelData.source + ", last " + Theme.ago(modelData.last); Label { text: modelData.count + "×"; color: Theme.mute; Layout.alignment: Qt.AlignTop } }
        }
        Empty { fetch: logs; empty: logs.value && logs.value.errors.length === 0 ? "None." : "" }
    }
}
