import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

Page {
    id: page
    title: "System"
    intro: "Build first, read what would change, then apply. Building never touches the running system."
    readonly property var s: sys.value || ({ generations: [], inputs: [], repo: null })
    readonly property var cand: Engine.candidate
    readonly property var pkgs: s.inputs.find(i => i.name === "nixpkgs")
    readonly property bool working: App.busy(["build", "apply", "try", "boot", "update", "undo-update", "generation", "delete-generation", "save-config", "undo-save", "commit", "push", "clean", "emergency-clean"])
    property int comparing: 0
    Fetch { id: sys; call: "system"; after: ["build", "apply", "try", "boot", "update", "undo-update", "generation", "delete-generation", "save-config", "undo-save", "commit", "push", "clean", "emergency-clean"] }
    Fetch { id: cmp; call: "compare"; active: page.comparing > 0; args: { const now = page.s.generations.find(g => g.current); return { older: page.comparing, newer: now ? now.number : 0 } } }

    Panel {
        title: page.cand ? "Your build is ready" : "Build"
        note: page.cand ? "Built " + Theme.ago(page.cand.built) + ". This is what changes compared with the running system." : ""
        tools: Btn { glyph: "hammer"; text: page.cand ? "Build again" : "Build my config"; kind: page.cand ? "plain" : "primary"; enabled: !page.working; onClicked: App.run("build") }
        Label { visible: !page.cand; Layout.fillWidth: true; color: Theme.mute; text: App.busy(["build"]) ? "Building. You can keep using the computer." : "No build is waiting. Build after you change your config or get updates." }
        ChangeList { visible: !!page.cand; changes: page.cand ? page.cand.changes : null }
        RowLayout {
            visible: !!page.cand
            spacing: 8
            Layout.topMargin: 6
            Btn { text: "Apply"; glyph: "check"; kind: "primary"; enabled: !page.working; onClicked: App.run("apply"); tip: "Switch now and make it the boot default" }
            Btn { text: "Try until restart"; enabled: !page.working; onClicked: App.run("try"); tip: "A restart brings the old system back" }
            Btn { text: "Use at next start"; enabled: !page.working; onClicked: App.run("boot"); tip: "Changes nothing until you restart" }
        }
    }

    GridLayout {
        columns: page.roomy ? 2 : 1
        columnSpacing: 24; rowSpacing: 28
        uniformCellWidths: true
        Layout.fillWidth: true
        Panel {
            title: "Your config"
            Layout.alignment: Qt.AlignTop
            tools: IconBtn { glyph: "folder"; tip: "Open the folder"; onClicked: Desk.openFolder(page.s.repo.path); enabled: !!page.s.repo }
            Empty { fetch: sys; visible: !sys.value; empty: "" }
            Label { visible: !!sys.value && !page.s.repo; text: "Your config folder is not a git repository."; color: Theme.mute; Layout.fillWidth: true }
            Label { visible: !!page.s.repo; color: Theme.mute; Layout.fillWidth: true
                text: !page.s.repo ? "" : page.s.repo.changes.length === 0 ? "Everything is committed." : Theme.plural(page.s.repo.changes.length, "file") + " changed since the last commit." }
            Repeater {
                model: page.s.repo ? page.s.repo.changes.slice(0, 8) : []
                Label { required property var modelData; text: modelData.file; kind: "mono"; Layout.fillWidth: true; elide: Text.ElideMiddle; wrapMode: Text.NoWrap }
            }
            Label { visible: !!page.s.repo && page.s.repo.changes.length > 8; kind: "small"; text: page.s.repo ? "and " + (page.s.repo.changes.length - 8) + " more" : "" }
            RowLayout {
                visible: !!page.s.repo && page.s.repo.changes.length > 0
                spacing: 8
                Field { id: message; placeholderText: "What changed?"; Layout.fillWidth: true; onAccepted: commit.clicked() }
                Btn { id: commit; text: "Commit"; enabled: message.text.trim() !== "" && !page.working; onClicked: { App.run("commit", { message: message.text }); message.text = "" } }
            }
            RowLayout {
                spacing: 8
                Btn { visible: !!page.s.repo && page.s.repo.changes.length > 0; text: "View changes"; onClicked: { diff.load(); diffBox.open() } }
                Btn { visible: !!page.s.repo && page.s.repo.ahead > 0; glyph: "upload"; text: page.s.repo ? "Push " + Theme.plural(page.s.repo.ahead, "commit") : ""; enabled: !page.working; onClicked: App.run("push") }
            }
        }
        Panel {
            title: "Packages"
            Layout.alignment: Qt.AlignTop
            Line {
                title: page.pkgs ? "From " + Theme.day(page.pkgs.date).split(",")[0] : "Unknown"
                detail: page.pkgs ? "NixOS packages, " + Theme.ago(page.pkgs.date) + ", revision " + page.pkgs.rev : ""
                Btn { glyph: "download"; text: "Get updates"; enabled: !page.working; onClicked: App.run("update") }
            }
            Line {
                visible: !!page.s.can_undo_update
                title: "An update can be undone"
                detail: "The package list from before it is saved."
                Btn { text: "Undo"; enabled: !page.working; onClicked: App.run("undo-update") }
            }
            Repeater {
                model: page.s.inputs.filter(i => i.name !== "nixpkgs")
                Line { required property var modelData; title: modelData.name; Label { kind: "small"; text: Theme.ago(modelData.date) } }
            }
        }
    }

    Panel {
        title: "Generations"
        note: "Every system you applied that is still on disk." + (page.s.keep ? " Weekly cleanup keeps the newest " + page.s.keep + "." : "")
        tools: Btn { glyph: "eraser"; text: "Clean old"; enabled: !page.working; onClicked: App.run("clean") }
        Repeater {
            model: page.s.generations
            ColumnLayout {
                id: gen
                required property var modelData
                spacing: 10
                Layout.fillWidth: true
                Line {
                    title: "Generation " + gen.modelData.number + (gen.modelData.current ? ", running now" : gen.modelData.booted ? ", started at boot" : "") + (gen.modelData.default && !gen.modelData.current ? ", starts next" : "")
                    detail: Theme.day(gen.modelData.created) + "   kernel " + gen.modelData.kernel + "   " + gen.modelData.version
                    lead: Icon { name: gen.modelData.current ? "circle-check" : "history"; color: gen.modelData.current ? Theme.ok : Theme.mute }
                    Btn { visible: !gen.modelData.current; text: page.comparing === gen.modelData.number ? "Hide" : "Compare"; onClicked: page.comparing = page.comparing === gen.modelData.number ? 0 : gen.modelData.number }
                    Btn { visible: !gen.modelData.current; text: "Go back"; enabled: !page.working
                        onClicked: App.run("generation", { number: gen.modelData.number }, "Your computer switches to generation " + gen.modelData.number + " from " + Theme.day(gen.modelData.created) + " and starts with it from now on. Your files are not touched.") }
                    Btn { visible: !gen.modelData.current && !gen.modelData.default; text: "Delete"; glyph: "trash-2"; enabled: !page.working
                        onClicked: App.run("delete-generation", { number: gen.modelData.number }, "Generation " + gen.modelData.number + " from " + Theme.day(gen.modelData.created) + " leaves this list and the boot menu. You cannot go back to it."
                            + (gen.modelData.booted ? " This is the one your computer last started with, so it is known to work." : "") + (page.s.generations.length === 2 ? " After this there is no older system left to go back to." : "")) }
                }
                ColumnLayout {
                    visible: page.comparing === gen.modelData.number
                    Layout.leftMargin: 30
                    Label { kind: "small"; text: "From this generation to the running one:" }
                    Empty { fetch: cmp; visible: cmp.loading || cmp.error !== "" }
                    ChangeList { visible: !cmp.loading && !!cmp.value; changes: cmp.loading ? null : cmp.value }
                }
            }
        }
        Empty { fetch: sys }
    }

    Panel {
        title: "Recent actions"
        Fetch { id: past; call: "job_history"; after: Engine.actions.map(a => a.id) }
        Repeater {
            model: (past.value || []).slice(0, 8)
            Line {
                id: job
                required property var modelData
                title: modelData.title
                detail: modelData.summary || ""
                lead: Mark { state_: job.modelData.state }
                Label { kind: "small"; text: Theme.ago(job.modelData.started); wrapMode: Text.NoWrap }
                IconBtn { glyph: "terminal"; tip: "Show output"; visible: Engine.jobs.some(j => j.id === job.modelData.id); onClicked: App.showJob(job.modelData.id) }
            }
        }
        Empty { fetch: past; empty: past.value && past.value.length === 0 ? "Nothing yet." : "" }
        RowLayout {
            spacing: 8
            Btn { glyph: "terminal"; text: "Open the manage script"; onClicked: App.run("manage") }
            Btn { text: "Emergency clean"; kind: "danger"; enabled: !page.working; onClicked: App.run("emergency-clean") }
        }
    }

    Fetch { id: diff; call: "diff"; active: false; function load() { active = true; loading = true; _wait = Engine.request("diff", {}) } }
    C.Popup {
        id: diffBox
        anchors.centerIn: C.Overlay.overlay
        width: Math.min(1000, page.width - 40)
        height: Math.min(700, page.height - 20)
        modal: true
        padding: 18
        C.Overlay.modal: Rectangle { color: "#a0000000" }
        background: Rectangle { color: Theme.code; radius: 14; border.color: Theme.line }
        contentItem: ColumnLayout {
            RowLayout {
                Label { text: "Changes since the last commit"; kind: "title"; Layout.fillWidth: true }
                IconBtn { glyph: "x"; tip: "Close"; onClicked: diffBox.close() }
            }
            ListView {
                Layout.fillWidth: true; Layout.fillHeight: true
                clip: true
                model: diff.value === null ? ["Loading…"] : diff.value === "" ? ["No changes."] : diff.value.split("\n")
                C.ScrollBar.vertical: C.ScrollBar {}
                delegate: Label {
                    required property string modelData
                    width: ListView.view.width - 14
                    text: modelData; kind: "mono"; wrapMode: Text.WrapAnywhere
                    color: modelData.startsWith("+") ? Theme.ok : modelData.startsWith("-") ? Theme.red : modelData.startsWith("@@") ? Theme.violet : Theme.codeInk
                }
            }
        }
    }
}
