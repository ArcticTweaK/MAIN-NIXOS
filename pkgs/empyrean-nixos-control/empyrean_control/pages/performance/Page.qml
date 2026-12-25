import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Performance"
    intro: range === 0 ? "Right now, updated every two seconds." : "Averages from the history the engine keeps on this disk."
    property int range: 0
    property string order: "mem"
    readonly property var live: Engine.live || ({})
    readonly property bool has: !!live.cpu
    readonly property var h: range === 0 ? now : (past.value || ({}))
    property var rows: []
    readonly property var now: ({
        t: rows.map(r => r.t), cpu: rows.map(r => r.cpu), gpu: rows.map(r => r.gpu), mem: rows.map(r => r.memBytes),
        cpu_temp: rows.map(r => r.cpuTemp), gpu_temp: rows.map(r => r.gpuTemp), down: rows.map(r => r.down), up: rows.map(r => r.up)
    })
    function peak(list) { const v = (list || []).filter(x => x !== null && x !== undefined); return v.length ? Math.max(...v) : 0 }

    tools: Segments {
        value: page.range
        options: [{ key: 0, text: "Now" }, { key: 3600, text: "Hour" }, { key: 86400, text: "Day" }, { key: 604800, text: "Week" }, { key: 2592000, text: "Month" }]
        onPicked: key => page.range = key
    }

    Fetch { id: past; call: "history"; args: ({ seconds: page.range || 3600 }); active: page.range > 0 }
    Fetch { id: used; call: "top_apps"; args: ({ seconds: page.range || 3600 }); active: page.range > 0 }
    Fetch { call: "recent"; onReady: v => page.rows = v.concat(page.rows.filter(r => !v.length || r.t > v[v.length - 1].t)).slice(-300) }
    Timer { interval: 60000; repeat: true; running: page.range > 0; onTriggered: { past.load(); used.load() } }
    Connections {
        target: Engine
        function onLiveChanged() {
            const l = Engine.live
            if (!l.cpu) return
            page.rows = page.rows.slice(-300).concat([{ t: l.t, cpu: l.cpu.pct, gpu: l.gpu ? l.gpu.pct : null, memBytes: l.mem.used,
                cpuTemp: l.cpu.temp, gpuTemp: l.gpu ? l.gpu.temp : null, down: l.net.down, up: l.net.up }])
        }
    }

    GridLayout {
        columns: page.roomy ? 2 : 1
        columnSpacing: 24
        rowSpacing: 24
        Layout.fillWidth: true
        uniformCellWidths: true
        Panel {
            Chart {
                title: "How busy"; ceiling: 100; topText: "100%"; times: page.h.t || []; start: page.range ? page.h.from || 0 : 0; end: page.range ? page.h.to || 0 : 0
                series: [{ name: "Processor", color: String(Theme.sky), values: page.h.cpu || [], now: page.has ? Theme.pct(page.live.cpu.pct) : "" },
                         { name: "Graphics", color: String(Theme.ok), values: page.h.gpu || [], now: page.has && page.live.gpu ? Theme.pct(page.live.gpu.pct) : "" }]
            }
        }
        Panel {
            Chart {
                title: "Memory"; ceiling: page.has ? page.live.mem.total : 0; topText: page.has ? Theme.bytes(page.live.mem.total, 0) : ""; times: page.h.t || []; start: page.range ? page.h.from || 0 : 0; end: page.range ? page.h.to || 0 : 0
                series: [{ name: "In use", color: String(Theme.amber), values: page.h.mem || [], now: page.has ? Theme.bytes(page.live.mem.used) : "" }]
            }
        }
        Panel {
            Chart {
                title: "Heat"; ceiling: 100; topText: "100 °C"; times: page.h.t || []; start: page.range ? page.h.from || 0 : 0; end: page.range ? page.h.to || 0 : 0
                series: [{ name: "Processor", color: String(Theme.sky), values: page.h.cpu_temp || [], now: page.has && page.live.cpu.temp ? Math.round(page.live.cpu.temp) + " °C" : "" },
                         { name: "Graphics", color: String(Theme.ok), values: page.h.gpu_temp || [], now: page.has && page.live.gpu ? page.live.gpu.temp + " °C" : "" }]
            }
        }
        Panel {
            Chart {
                readonly property real most: Math.max(page.peak(page.h.down), page.peak(page.h.up), 65536) * 1.1
                title: "Network"; ceiling: most; topText: Theme.rate(most); times: page.h.t || []; start: page.range ? page.h.from || 0 : 0; end: page.range ? page.h.to || 0 : 0
                series: [{ name: "Down", color: String(Theme.violet), values: page.h.down || [], now: page.has ? Theme.rate(page.live.net.down) : "" },
                         { name: "Up", color: String(Theme.amber), values: page.h.up || [], now: page.has ? Theme.rate(page.live.net.up) : "" }]
            }
        }
    }

    Panel {
        visible: page.range === 0 && page.has
        title: "Processor threads"
        note: "One bar for each of the " + (page.has ? page.live.cpu.cores.length : 0) + " threads."
        RowLayout {
            spacing: 6
            Layout.fillWidth: true
            Repeater {
                model: page.has ? page.live.cpu.cores.length : 0
                Rectangle {
                    id: core
                    required property int index
                    readonly property real load: page.live.cpu.cores[index] || 0
                    color: Theme.p2; radius: 5; clip: true
                    Layout.fillWidth: true
                    implicitHeight: 64
                    Rectangle {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        height: parent.height * core.load / 100
                        radius: 5
                        color: core.load > 85 ? Theme.amber : Theme.sky
                        Behavior on height { NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic } }
                    }
                }
            }
        }
    }

    Fetch { id: start; call: "startup" }
    Panel {
        readonly property var stages: start.value ? start.value.stages : []
        readonly property real total: stages.reduce((sum, s) => sum + s.seconds, 0)
        readonly property var tints: ({ firmware: "#8b93a7", loader: "#e0c26b", kernel: "#5aa2ff", initrd: "#bb9af7", userspace: "#73daca" })
        id: boot
        visible: total > 0
        title: "Last start"
        note: total.toFixed(1) + " seconds from power button to ready."
        Row {
            id: strip
            Layout.fillWidth: true
            spacing: 3
            Repeater {
                model: boot.stages
                Rectangle {
                    required property var modelData
                    width: Math.max(4, (strip.width - (boot.stages.length - 1) * 3) * modelData.seconds / boot.total)
                    height: 22; radius: 5
                    color: boot.tints[modelData.id] || Theme.sky
                }
            }
        }
        Flow {
            Layout.fillWidth: true
            spacing: 20
            Repeater {
                model: boot.stages
                Row {
                    required property var modelData
                    spacing: 7
                    Rectangle { width: 10; height: 10; radius: 3; color: boot.tints[modelData.id] || Theme.sky; anchors.verticalCenter: parent.verticalCenter }
                    Label { text: modelData.title + " " + modelData.seconds.toFixed(1) + " s"; kind: "small" }
                }
            }
        }
        Label { visible: slow.count > 0; text: "Slowest services"; font.weight: Font.DemiBold; Layout.topMargin: 6 }
        Repeater {
            id: slow
            model: start.value ? start.value.slow.slice(0, 5) : []
            RowLayout {
                required property var modelData
                spacing: 12
                Layout.fillWidth: true
                Label { text: modelData.name; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                Label { text: modelData.seconds.toFixed(1) + " s" }
            }
        }
    }

    Panel {
        title: page.range === 0 ? "Apps right now" : "Apps in this period"
        note: page.range === 0 ? "Each app with everything it started. Processor is a share of the whole chip." : "Average share of the processor over the whole period, and average memory while running."
        tools: Segments { value: page.order; options: [{ key: "mem", text: "Memory" }, { key: "cpu", text: "Processor" }]; onPicked: key => page.order = key }
        Repeater {
            model: (page.range === 0 ? Engine.apps : used.value || []).slice().sort((a, b) => b[page.order] - a[page.order]).slice(0, 20)
            RowLayout {
                required property var modelData
                spacing: 12
                Layout.fillWidth: true
                Image { source: "image://theme/" + modelData.icon; sourceSize.width: 24; sourceSize.height: 24 }
                Label { text: modelData.name; Layout.fillWidth: true; elide: Text.ElideRight; wrapMode: Text.NoWrap }
                Label { visible: page.roomy; kind: "small"; Layout.preferredWidth: 170; horizontalAlignment: Text.AlignRight
                    text: page.range === 0 ? (modelData.vram > 0 ? Theme.bytes(modelData.vram) + " video memory" : "") : "open for " + Theme.span(modelData.seconds) }
                Label { text: modelData.cpu.toFixed(1) + "%"; Layout.preferredWidth: 64; horizontalAlignment: Text.AlignRight }
                Label { text: Theme.bytes(modelData.mem); Layout.preferredWidth: 84; horizontalAlignment: Text.AlignRight }
            }
        }
        Empty { fetch: page.range > 0 ? used : null; empty: page.range > 0 && used.value && used.value.length === 0 ? "No app history yet. It is written every five minutes." : "" }
    }
}
