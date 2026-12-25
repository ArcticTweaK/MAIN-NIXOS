pragma Singleton
import QtQuick

// The config as the window knows it, plus the changes you made but did not save.
// It outlives the page, so going to another page or to the tray loses nothing.
QtObject {
    id: root
    property bool wanted: false          // nobody looked yet: ask the engine for nothing
    property var edits: []
    property var report: ({ files: [], errors: [], idle: [] })
    property bool saved: false           // saved, but not built yet
    property string failure: ""          // why the last save was refused
    property var target: null            // { file, option, key } the page should open
    readonly property var stale: ["save-config", "undo-save", "update", "undo-update", "commit", "claude"]
    readonly property bool working: App.busy(["build", "apply", "try", "boot", "update", "undo-update", "generation", "delete-generation", "save-config", "undo-save", "commit"])

    property Fetch map: Fetch { call: "blueprint"; active: root.wanted; after: root.stale }
    property Fetch options: Fetch { call: "options"; active: root.wanted; after: root.stale }
    readonly property var areas: map.value ? map.value.areas : []
    readonly property var packages: map.value ? map.value.packages : []
    readonly property var all: options.value || []
    readonly property string hostFile: map.value ? map.value.hostFile : ""
    readonly property var byName: { const out = {}; for (const o of all) out[o.name] = o; return out }
    readonly property var byFile: { const out = {}; for (const o of all) for (const f of o.declared) (out[f] = out[f] || []).push(o); return out }
    readonly property var modules: { const out = {}; for (const a of areas) for (const m of a.modules) out[m.file] = Object.assign({ area: a.id, areaTitle: a.title }, m); return out }
    readonly property var pending: { const out = {}; for (const e of edits) if (e.op === "option" || e.op === "reset") out[e.name] = e; return out }
    readonly property var touched: { const out = {}; for (const e of edits) { const f = e.file || (byName[e.name] ? byName[e.name].declared[0] : ""); if (f) out[f] = true } return out }

    function tint(area) {
        return ({ core: "#7aa2f7", security: "#73daca", network: "#7dcfff", disk: "#e0c26b", virt: "#bb9af7", base: "#a7aebb",
                  desktop: "#5aa2ff", apps: "#f7a8d0", gaming: "#9ece6a", look: "#c3a6ff", shell: "#4fd6be", dev: "#ff9e64", host: "#e6e9ef" })[area] || "#a7aebb"
    }
    readonly property var spelled: ({ ai: "AI", chatgpt: "ChatGPT", dotnet: ".NET", tls: "TLS", dns: "DNS", dhcp: "DHCP", mdns: "mDNS", llmnr: "LLMNR", dnssec: "DNSSEC", ssh: "SSH", gpg: "GPG", gpu: "GPU", cpu: "CPU",
        ssd: "SSD", usb: "USB", vm: "VM", vms: "VMs", gc: "Garbage collection", cli: "command line", clamav: "ClamAV", apparmor: "AppArmor", libreoffice: "LibreOffice", obs: "OBS", vr: "VR", ip: "IP", ipv6: "IPv6",
        mac: "MAC", tcp: "TCP", udp: "UDP", sddm: "SDDM", kde: "KDE", tmpfs: "tmpfs", nvidia: "NVIDIA", vscode: "VS Code", vpn: "VPN", hdr: "HDR", vrr: "VRR", localsend: "LocalSend", luks: "LUKS", tpm: "TPM", tpm2: "TPM2", uefi: "UEFI" })
    // hardenSysctl -> Harden sysctl
    function words(name) {
        const text = String(name).replace(/^"|"$/g, "").replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/([A-Z])([A-Z][a-z])/g, "$1 $2").replace(/_/g, " ")
        const list = text.split(" ").map(w => spelled[w.toLowerCase()] || (/^[A-Z0-9]{2,}$/.test(w) ? w : w.toLowerCase())), plain = list.join(" ")
        return /[A-Z]/.test(list[0]) ? plain : plain.charAt(0).toUpperCase() + plain.slice(1)
    }
    function label(option) {
        const parts = option.name.split(".").slice(1), last = parts[parts.length - 1]
        if (last === "enable" && parts.length > 1) return words(parts[parts.length - 2])
        return words(last)
    }
    function brief(text) { return String(text || "").replace(/^Whether to enable /, "").split(/\n\s*\n|\.\s/)[0].replace(/\s+/g, " ").replace(/[.:]$/, "").replace(/^./, c => c.toUpperCase()) }
    function show(v) { return v === null || v === undefined ? "not set" : typeof v === "object" && v.length !== undefined ? (v.length ? Array.from(v).join(", ") : "empty") : v === true ? "on" : v === false ? "off" : v === "" ? "empty" : String(v) }

    function valueOf(option) {
        const e = option ? pending[option.name] : null
        return !option ? undefined : !e ? option.value : e.op === "reset" ? option.default : e.code !== undefined ? e.code : e.value
    }
    // The setting that turns a whole file on, or null when it is always on.
    function mainSwitch(module) {
        if (module.gate && byName[module.gate] && byName[module.gate].kind === "bool") return byName[module.gate]
        const own = (byFile[module.file] || []).filter(o => o.kind === "bool" && /\.enable$/.test(o.name)).sort((a, b) => a.name.length - b.name.length)
        return own.length ? own[0] : null
    }
    function isOn(module) { const s = mainSwitch(module); return !s || valueOf(s) !== false }

    // ── changes ─────────────────────────────────────────────────────────────
    function identity(e) { return e.op === "option" || e.op === "reset" ? "o:" + e.name : e.op === "set" || e.op === "code" ? "v:" + e.file + ":" + e.key : "" }
    function put(edit) {
        failure = ""
        let rest = edits.slice()
        if (edit.op === "text") rest = rest.filter(e => (e.file || hostFile) !== edit.file)
        else if (edit.op === "add" || edit.op === "remove") {
            const other = edit.op === "add" ? "remove" : "add"
            const bare = t => String(t).replace(/^pkgs\./, "").replace(/^"|"$/g, "")
            const back = rest.findIndex(e => e.op === other && e.file === edit.file && e.key === edit.key && e.group === edit.group && bare(e.item) === bare(edit.item))
            if (back >= 0) { rest.splice(back, 1); edits = rest; return }
        } else {
            const same = rest.findIndex(e => identity(e) === identity(edit))
            if (same >= 0) { rest[same] = edit; edits = rest; return }
        }
        edits = rest.concat([edit])
    }
    function setOption(option, value) { put({ op: "option", name: option.name, value: value }) }
    function drop(index) { edits = edits.filter((e, i) => i !== index) }
    function dropOption(name) { edits = edits.filter(e => e.name !== name) }
    function clear() { edits = []; failure = "" }
    function save() { failure = ""; App.run("save-config", { edits: JSON.stringify(edits) }) }
    function describe(e) {
        const at = e.file ? (modules[e.file] ? modules[e.file].title : e.file) : ""
        const last = String(e.key || "").replace(/#\d+$/, "").split(".").pop()
        const o = byName[e.name]
        const name = o ? (words(o.name.split(".")[1]) + ": " + label(o)) : ""
        switch (e.op) {
            case "option": return name + " → " + (e.code !== undefined ? "new code" : show(e.value))
            case "reset": return name + " → default"
            case "set": return at + ": " + last + " → " + show(e.value)
            case "code": return at + ": " + last + " → new code"
            case "add": return at + ": add " + e.item
            case "remove": return at + ": remove " + String(e.item).replace(/^pkgs\./, "")
            default: return at + ": edited code"
        }
    }

    property int _wait: 0
    onEditsChanged: {
        if (!edits.length) { report = { files: [], errors: [], idle: [] }; _wait = 0 }
        else { saved = false; _wait = Engine.request("preview", { edits: edits }) }
    }
    property Connections _c: Connections {
        target: Engine
        function onReply(id, data, error) {
            if (!id || id !== root._wait) return
            root._wait = 0
            if (error !== "") { root.failure = error; return }
            root.report = data
            // Switching something on and off again is no change at all.
            if (data.idle.length) root.edits = root.edits.filter((e, i) => data.idle.indexOf(i) < 0)
        }
        function onJobUpdated(job) {
            if (job.state === "running") return
            if (job.action === "save-config") {
                if (job.state === "done") { root.edits = []; root.saved = true; root.failure = "" }
                else root.failure = job.summary
            } else if (job.action === "undo-save" && job.state === "done") root.saved = false
            else if (job.action === "build" && job.state === "done") root.saved = false
        }
    }
    // A file opens at a place: { file, option } or { file, key }.
    function open(where) { target = where; App.go("config") }
}
