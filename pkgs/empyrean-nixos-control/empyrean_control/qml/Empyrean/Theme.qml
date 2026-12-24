pragma Singleton
import QtQuick

// The Empyrean Theme, from ~/EMPYREAN/0-root/empyrean-theme.css.
QtObject {
    readonly property color bg: "#101013"
    readonly property color rail: "#16161a"
    readonly property color p1: "#1c1c21"
    readonly property color p2: "#25252d"
    readonly property color line: "#34343f"
    readonly property color ink: "#e6e9ef"
    readonly property color mute: "#a7aebb"
    readonly property color blue: "#0072ff"
    // The hero band. A shade under `blue` so white text on it passes 4.5:1.
    readonly property color band: "#0060dc"
    readonly property color bandInk: "#ffffff"
    readonly property color bandMute: "#dce9ff"
    readonly property color sky: "#5aa2ff"
    readonly property color amber: "#fdbc4b"
    readonly property color red: "#ff5c7c"
    readonly property color ok: "#71f79f"
    readonly property color violet: "#bb9af7"
    readonly property color code: "#1a1b26"
    readonly property color codeInk: "#c0caf5"

    readonly property string sans: "Noto Sans"
    readonly property string mono: "JetBrainsMono Nerd Font"
    readonly property int radius: 12
    readonly property int quick: Prefs.motion ? 140 : 0
    readonly property int slow: Prefs.motion ? 500 : 0

    function state(name) {
        return { ok: ok, note: sky, warn: amber, bad: red, unknown: mute, running: sky, done: ok,
                 warning: amber, failed: red, stopped: mute }[name] ?? mute
    }

    // ── numbers for people ──────────────────────────────────────────────────
    function bytes(value, digits) {
        if (value === null || value === undefined || isNaN(value)) return "–"
        const units = ["B", "KiB", "MiB", "GiB", "TiB"]
        let n = value, i = 0
        while (Math.abs(n) >= 1024 && i < units.length - 1) { n /= 1024; i++ }
        const places = digits !== undefined ? digits : (i < 2 || Math.abs(n) >= 100) ? 0 : 1
        return n.toFixed(places) + " " + units[i]
    }
    function rate(value) { return value < 1024 ? "0 KiB/s" : bytes(value) + "/s" }
    function pct(value) { return value === null || value === undefined ? "–" : Math.round(value) + "%" }
    function span(seconds) {
        const m = Math.floor(seconds / 60), h = Math.floor(m / 60), d = Math.floor(h / 24)
        if (d > 0) return d + (d === 1 ? " day " : " days ") + (h % 24) + " h"
        if (h > 0) return h + " h " + (m % 60) + " min"
        return m > 0 ? m + " min" : Math.floor(seconds) + " s"
    }
    function ago(stamp) {
        if (!stamp) return "never"
        const s = Date.now() / 1000 - stamp
        if (s < 60) return "just now"
        if (s < 3600) return Math.floor(s / 60) + " min ago"
        if (s < 86400) return Math.floor(s / 3600) + " h ago"
        const days = Math.floor(s / 86400)
        return days === 1 ? "yesterday" : days + " days ago"
    }
    function until(stamp) {
        const s = stamp - Date.now() / 1000
        return !stamp ? "not planned" : s <= 0 ? "now" : "in " + span(s)
    }
    function day(stamp) { return Qt.formatDateTime(new Date(stamp * 1000), "d MMM yyyy, HH:mm") }
    function plural(n, word) { return n + " " + word + (n === 1 ? "" : "s") }
}
