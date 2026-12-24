import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Gaming"
    intro: "The graphics card, what is running, and what you played."
    readonly property var gpu: Engine.live && Engine.live.gpu ? Engine.live.gpu : null
    readonly property var known: ["steam", "sober", "vinegar", "roblox", "cellar", "prism", "minecraft", "lutris", "heroic", "bottles", "wine", "proton", "unity", "gamescope"]
    function isGame(name) { const n = name.toLowerCase(); return known.some(k => n.includes(k)) && !n.includes("proton ") }
    Fetch { id: week; call: "top_apps"; args: ({ seconds: 604800 }) }

    Panel {
        title: page.gpu ? page.gpu.name : "Graphics card"
        note: page.gpu ? "Driver " + page.gpu.driver : "No NVIDIA card answered."
        GridLayout {
            visible: !!page.gpu
            columns: page.roomy ? 4 : 2
            columnSpacing: 24; rowSpacing: 16
            uniformCellWidths: true
            Layout.fillWidth: true
            Repeater {
                model: !page.gpu ? [] : [
                    { name: "Load", text: Theme.pct(page.gpu.pct), value: page.gpu.pct / 100, tint: Theme.ok },
                    { name: "Video memory", text: Theme.bytes(page.gpu.vram_used) + " of " + Theme.bytes(page.gpu.vram_total, 0), value: page.gpu.vram_used / page.gpu.vram_total, tint: Theme.violet },
                    { name: "Heat", text: page.gpu.temp + " °C", value: page.gpu.temp / 100, tint: page.gpu.temp > 83 ? Theme.amber : Theme.sky },
                    { name: "Power", text: Math.round(page.gpu.power || 0) + " W" + (page.gpu.fan !== null ? ", fan " + page.gpu.fan + "%" : ""), value: (page.gpu.power || 0) / 320, tint: Theme.amber }
                ]
                ColumnLayout {
                    required property var modelData
                    spacing: 6
                    Layout.fillWidth: true
                    Label { text: modelData.name; kind: "small" }
                    Label { text: modelData.text; font.pixelSize: 17; font.weight: Font.DemiBold; wrapMode: Text.NoWrap }
                    Meter { value: modelData.value; tint: modelData.tint; Layout.fillWidth: true }
                }
            }
        }
    }
    Panel {
        title: "Start"
        Flow {
            spacing: 10
            Layout.fillWidth: true
            Repeater {
                model: [{ id: "cellar", name: "Cellar" }, { id: "org.vinegarhq.Sober", name: "Roblox (Sober)" }, { id: "steam", name: "Steam" }, { id: "org.prismlauncher.PrismLauncher", name: "Minecraft" }, { id: "org.vinegarhq.Vinegar", name: "Roblox Studio" }]
                Btn { required property var modelData; glyph: "play"; text: modelData.name; onClicked: if (!Desk.launch(modelData.id)) App.toast(modelData.name + " could not be started.", "bad") }
            }
        }
    }
    Panel {
        title: "Running now"
        Repeater {
            model: Engine.apps.filter(a => page.isGame(a.name))
            Line {
                id: game
                required property var modelData
                title: modelData.name
                detail: modelData.cpu.toFixed(1) + "% processor, " + Theme.bytes(modelData.mem) + " memory" + (modelData.vram ? ", " + Theme.bytes(modelData.vram) + " video memory" : "")
                lead: Image { source: "image://theme/" + game.modelData.icon; sourceSize.width: 26; sourceSize.height: 26 }
            }
        }
        Label { visible: Engine.apps.filter(a => page.isGame(a.name)).length === 0; text: "No game or launcher is open."; color: Theme.mute }
    }
    Panel {
        title: "This week"
        note: "How long each one was open. Counting began when you installed this app."
        Repeater {
            model: (week.value || []).filter(a => page.isGame(a.name)).sort((a, b) => b.seconds - a.seconds)
            Line { id: past; required property var modelData; title: modelData.name; lead: Image { source: "image://theme/" + past.modelData.icon; sourceSize.width: 26; sourceSize.height: 26 } Label { text: Theme.span(modelData.seconds) } }
        }
        Empty { fetch: week; empty: week.value && week.value.filter(a => page.isGame(a.name)).length === 0 ? "Nothing recorded yet." : "" }
    }
}
