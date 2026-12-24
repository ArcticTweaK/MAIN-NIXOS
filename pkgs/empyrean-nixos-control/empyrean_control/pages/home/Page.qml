import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    readonly property var live: Engine.live || ({})
    readonly property bool has: !!live.cpu
    readonly property var need: Engine.health.filter(r => r.state === "bad" || r.state === "warn")
    readonly property var notes: Engine.health.filter(r => r.state === "note" || r.state === "unknown")
    readonly property var rings: !has ? [] : [
        { name: "Processor", value: live.cpu.pct, tint: Theme.sky, text: live.cpu.temp ? Math.round(live.cpu.temp) + " °C" : "" },
        { name: "Graphics", value: live.gpu ? live.gpu.pct : 0, tint: Theme.ok, text: live.gpu ? live.gpu.temp + " °C, " + Math.round(live.gpu.power || 0) + " W" : "not found" },
        { name: "Memory", value: 100 * live.mem.used / live.mem.total, tint: Theme.amber, text: Theme.bytes(live.mem.used) + " of " + Theme.bytes(live.mem.total, 0) },
        { name: "Video memory", value: live.gpu ? 100 * live.gpu.vram_used / live.gpu.vram_total : 0, tint: Theme.violet, text: live.gpu ? Theme.bytes(live.gpu.vram_used) + " of " + Theme.bytes(live.gpu.vram_total, 0) : "" },
        { name: "Disk", value: 100 * (1 - live.disk.free / live.disk.total), tint: Theme.mute, steady: true, text: Theme.bytes(live.disk.free, 0) + " free" }
    ]

    banner: Rectangle {
        color: Theme.band
        Layout.fillWidth: true
        implicitHeight: hero.implicitHeight + 56
        GridLayout {
            id: hero
            columns: page.roomy ? 2 : 1
            columnSpacing: 40
            rowSpacing: 18
            width: Math.min(parent.width, 1180 + 64) - 64
            anchors.centerIn: parent
            ColumnLayout {
                spacing: 6
                Layout.fillWidth: true
                Label {
                    kind: "big"; font.pixelSize: 36; color: Theme.bandInk; Layout.fillWidth: true
                    text: !Engine.connected ? "Waiting for the engine" : Engine.healthTime === 0 ? "Taking a look around"
                        : page.need.length === 0 ? "Everything is running well"
                        : page.need.length === 1 ? "One thing needs you" : page.need.length + " things need you"
                }
                Label {
                    color: Theme.bandMute; Layout.fillWidth: true
                    text: Engine.healthTime === 0 ? "" : page.need.length === 0
                        ? Theme.plural(Engine.health.length, "check") + " passed or need nothing from you. Last look " + Theme.ago(Engine.healthTime) + "."
                        : page.need.map(r => r.title).join(", ") + ". Last look " + Theme.ago(Engine.healthTime) + "."
                }
            }
            RowLayout {
                spacing: 10
                Btn { kind: "band"; glyph: "hammer"; text: Engine.candidate ? "Review the build" : "Build my config"; onClicked: Engine.candidate ? App.go("system") : App.run("build"); enabled: !App.busy(["build", "apply", "update"]) }
            }
        }
    }

    GridLayout {
        columns: page.roomy ? 2 : 1
        columnSpacing: 48
        rowSpacing: 28
        Layout.fillWidth: true
        RowLayout {
            spacing: 28
            Layout.alignment: Qt.AlignTop
            Dial { id: dial; rings: page.rings; Layout.preferredWidth: 256; Layout.preferredHeight: 256 }
            ColumnLayout {
                spacing: 4
                Layout.preferredWidth: 180
                Repeater {
                    model: page.rings.length
                    Rectangle {
                        id: key
                        required property int index
                        readonly property var ring: page.rings[index] || ({})
                        color: dial.hot === index ? Theme.p1 : "transparent"
                        radius: 9
                        implicitWidth: 184
                        implicitHeight: 48
                        HoverHandler { onHoveredChanged: dial.hot = hovered ? key.index : -1 }
                        Rectangle { width: 10; height: 10; radius: 5; color: key.ring.tint || Theme.mute; x: 10; y: 11 }
                        Label { x: 30; y: 4; text: (key.ring.name || "") + "  " + Theme.pct(key.ring.value); font.pixelSize: 14; font.weight: Font.Medium }
                        Label { x: 30; y: 25; text: key.ring.text || ""; kind: "small" }
                    }
                }
            }
        }
        ColumnLayout {
            spacing: 14
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            Label { kind: "title"; text: page.need.length ? "Needs you" : "Worth knowing"; visible: page.need.length + page.notes.length > 0 }
            Repeater { model: page.need; CheckLine { required property var modelData; check: modelData } }
            Label { kind: "title"; text: "Worth knowing"; visible: page.need.length > 0 && page.notes.length > 0; Layout.topMargin: 8 }
            Repeater { model: page.notes.slice(0, 4); CheckLine { required property var modelData; check: modelData } }
            Label { visible: Engine.healthTime > 0 && page.need.length + page.notes.length === 0; text: "Nothing to do. Enjoy your computer."; color: Theme.mute }
        }
    }

    Panel {
        title: "The last 15 minutes"
        Chart {
            id: chart
            property var rows: []
            title: "How busy"
            ceiling: 100
            topText: "100%"
            times: rows.map(r => r.t)
            series: [
                { name: "Processor", color: String(Theme.sky), values: rows.map(r => r.cpu), now: page.has ? Theme.pct(page.live.cpu.pct) : "" },
                { name: "Graphics", color: String(Theme.ok), values: rows.map(r => r.gpu), now: page.has && page.live.gpu ? Theme.pct(page.live.gpu.pct) : "" },
                { name: "Memory", color: String(Theme.amber), values: rows.map(r => r.mem), now: page.has ? Theme.pct(100 * page.live.mem.used / page.live.mem.total) : "" }
            ]
            Fetch { id: recent; call: "recent"; onReady: v => chart.rows = v.filter(r => r.t > Date.now() / 1000 - 900) }
            Connections {
                target: Engine
                function onLiveChanged() {
                    const l = Engine.live
                    if (!l.cpu || !chart.rows.length) return
                    chart.rows = chart.rows.filter(r => r.t > l.t - 900).concat([{ t: l.t, cpu: l.cpu.pct, gpu: l.gpu ? l.gpu.pct : null, mem: 100 * l.mem.used / l.mem.total }])
                }
            }
        }
    }

    Panel {
        title: "Using the most memory"
        tools: Btn { text: "All apps"; onClicked: App.go("performance") }
        Repeater {
            model: Engine.apps.slice(0, 5)
            RowLayout {
                required property var modelData
                spacing: 12
                Layout.fillWidth: true
                Image { source: "image://theme/" + modelData.icon; sourceSize.width: 24; sourceSize.height: 24 }
                Label { text: modelData.name; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                Meter { value: page.has ? modelData.mem / page.live.mem.total : 0; tint: Theme.amber; Layout.preferredWidth: page.roomy ? 220 : 90 }
                Label { text: Theme.bytes(modelData.mem); Layout.preferredWidth: 80; horizontalAlignment: Text.AlignRight }
            }
        }
        Label { visible: Engine.apps.length === 0; text: "Loading…"; color: Theme.mute }
    }
}
