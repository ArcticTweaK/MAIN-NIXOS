import QtQuick
import QtQuick.Layouts
import Empyrean

// The order to go through EMPYREAN in, chosen 2026-12-25. Blocks and times are
// the ones in 1-run/empyrean-operating-schedule.html: change them there first.
ColumnLayout {
    id: path
    property var groups: []
    property bool roomy: true
    signal open(string url)
    spacing: 28
    Layout.fillWidth: true

    readonly property var steps: [
        { file: "3-cores/core-3-self-operation.html", title: "Core III · Self-Operation", size: "B01–B02 · 1h 36m", gives: "How to learn, focus and run yourself. Begin with §1 and its three questions." },
        { file: "0-root/empyrean-constitution.html", title: "Constitution, once through", size: "About 30m", gives: "What the system is, and its rules" },
        { file: "3-cores/core-1-reasoning.html", title: "Core I · Reasoning", size: "B03–B06 · 2h 28m", gives: "How to think and spot bad arguments" },
        { file: "3-cores/core-2-money.html", title: "Core II · Money", size: "B07–B09 · 2h 00m", gives: "Money, debt, taxes, investing" },
        { file: "3-cores/core-4-practical-life.html", title: "Core IV · Practical Life", size: "B10–B18 · 5h 43m", gives: "Health, car, home, everyday life" },
        { file: "3-cores/core-5-language-and-law.html", title: "Core V · Language & Law", size: "B19–B21 · 2h 25m", gives: "Writing clearly, and how law works. This completes the Foundation." },
        { file: "3-cores/computational-floor.html", title: "Computational Floor", size: "Your pace", gives: "Mental math, useful before computer science" }
    ]
    readonly property var done: Prefs.steps
    readonly property int now: steps.findIndex(s => !done.includes(s.file))
    readonly property int count: steps.filter(s => done.includes(s.file)).length
    function url(file) {
        for (const g of groups) for (const p of g.pages) if (p.file === file) return p.url
        return ""
    }

    Panel {
        title: "Your path"
        note: path.now < 0 ? "All seven done. Next: computer science, starting with CS D1." : path.count + " of " + path.steps.length + " done. Go in this order, about three blocks a week."
        Repeater {
            model: path.steps
            Line {
                id: step
                required property var modelData
                required property int index
                readonly property bool finished: path.done.includes(modelData.file)
                readonly property bool current: index === path.now
                readonly property string url: path.url(modelData.file)
                title: modelData.title
                detail: modelData.size + " · " + modelData.gives
                lead: Rectangle {
                    implicitWidth: 28; implicitHeight: 28; radius: 14
                    color: step.current ? Theme.blue : Theme.p2
                    Icon { visible: step.finished; anchors.centerIn: parent; name: "check"; size: 16; color: Theme.ok }
                    Label { visible: !step.finished; anchors.centerIn: parent; text: step.index + 1; font.pixelSize: 14; font.weight: Font.DemiBold; color: step.current ? "#ffffff" : Theme.mute }
                }
                Btn { text: step.finished ? "Not done" : "Done"; tip: step.finished ? "Take the tick away" : "Tick this step off"; onClicked: Prefs.markStep(step.modelData.file, !step.finished) }
                Btn { text: step.current ? "Start here" : "Open"; kind: step.current ? "primary" : "plain"; enabled: step.url !== ""; onClicked: path.open(step.url) }
            }
        }
        Label { kind: "small"; Layout.fillWidth: true; text: "These ticks live in this app only. The Day Card keeps its own marks." }
    }

    component Points: Repeater {
        id: points
        property bool numbered: false
        delegate: RowLayout {
            id: point
            required property string modelData
            required property int index
            spacing: 10
            Layout.fillWidth: true
            Label { text: points.numbered ? (point.index + 1) + "." : "•"; color: Theme.mute; Layout.alignment: Qt.AlignTop }
            Label { text: point.modelData; Layout.fillWidth: true }
        }
    }
    GridLayout {
        columns: path.roomy ? 2 : 1
        columnSpacing: 28; rowSpacing: 28
        Layout.fillWidth: true
        Panel {
            title: "How to do a block"
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: 1
            Points { numbered: true; model: ["Read the section.", "Answer its check questions out loud before you reveal the answers.", "Mark each one: K fluent, R stalled, N nothing there.", "Stop when the block ends."] }
        }
        Panel {
            title: "Along the way"
            Layout.alignment: Qt.AlignTop
            Layout.preferredWidth: 1
            Points { model: ["Computer science can start on Saturdays once Self-Operation is solid.", "After step 6, answer the 197 Core questions again from time to time, without rereading.", "Leave for later: Framework, Web Model, Philosophy, Chess.", "Only look things up in: Operating Schedule, Year Card.", "The Universal Baseline is a test you already took."] }
        }
    }
}
