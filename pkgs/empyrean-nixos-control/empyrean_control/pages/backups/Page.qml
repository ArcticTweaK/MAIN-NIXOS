import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Backups"
    intro: "Your files, encrypted on this computer, then copied to Proton Drive once a day."
    readonly property var b: got.value || ({})
    readonly property bool working: App.busy(["backup-run", "backup-test"])
    function when(text) { const t = Date.parse(text); return isNaN(t) ? "never" : Theme.ago(t / 1000) }
    Fetch { id: got; call: "backup"; after: ["backup-run", "backup-test", "backup-setup", "backup-login", "apply"] }
    Timer { interval: 10000; repeat: true; running: !!got.value && !page.b.ready; onTriggered: got.load() }

    Panel {
        visible: !!got.value && !page.b.ready
        title: "Set up, once"
        Label { visible: !page.b.installed; text: "The backup tool arrives with your next build. Build and apply your config, then come back here."; Layout.fillWidth: true }
        Label { visible: !!page.b.installed; Layout.fillWidth: true; text: "A terminal opens, and your browser so you can sign in to Proton. Then it shows your backup password. Write it on paper: without it nobody can open the backup, you included." }
        Btn { text: page.b.installed ? "Set up backups" : "Go to System"; kind: "primary"; onClicked: page.b.installed ? App.run("backup-setup") : App.go("system") }
    }
    Panel {
        visible: !!page.b.ready
        title: "Status"
        tools: Btn { glyph: "cloud-upload"; text: "Back up now"; kind: "primary"; enabled: !page.working; onClicked: App.run("backup-run") }
        Line { title: "Snapshot on this disk"; detail: page.when(page.b.last_snapshot); lead: Mark { state_: page.b.last_snapshot ? "ok" : "warn" } }
        Line {
            title: "Copy on Proton Drive"
            detail: page.b.upload === "signed-out" ? "Signed out. Last copy " + page.when(page.b.last_upload) + "." : page.when(page.b.last_upload)
            lead: Mark { state_: page.b.upload === "ok" ? "ok" : "warn" }
            Btn { visible: page.b.upload === "signed-out"; text: "Sign in"; onClicked: App.run("backup-login") }
        }
        Line {
            title: "Restore test"
            detail: page.b.last_test ? "Passed " + page.when(page.b.last_test) + "." : "Never done. A backup is only proven when a restore works."
            lead: Mark { state_: page.b.last_test ? "ok" : "note" }
            Btn { text: "Test now"; enabled: !page.working; onClicked: App.run("backup-test", {}, "This downloads the whole backup (" + Theme.bytes(page.b.repo_bytes || 0) + ") to check it, then deletes the download.") }
        }
        Label { visible: !!page.b.error; text: page.b.error || ""; color: Theme.red; Layout.fillWidth: true }
    }
    Panel {
        visible: !!page.b.ready && !!page.b.last_summary
        title: "Last snapshot"
        Line { title: "Files"; Label { text: page.b.last_summary ? Number(page.b.last_summary.total_files_processed).toLocaleString(Qt.locale(), "f", 0) : "" } }
        Line { title: "New or changed"; Label { text: page.b.last_summary ? Theme.bytes(page.b.last_summary.data_added) : "" } }
        Line { title: "Backup size"; Label { text: Theme.bytes(page.b.repo_bytes || 0) } }
    }
    Panel {
        title: "Getting files back"
        Label { Layout.fillWidth: true; text: "Restores go into a new folder, so nothing you have now is overwritten. In a terminal:" }
        Label { kind: "mono"; Layout.fillWidth: true; text: "empyrean-backup restore ~/Restored ~/Documents"; wrapMode: Text.WrapAnywhere }
        Label { kind: "small"; Layout.fillWidth: true; text: "Leave out the second folder to restore everything. On a new disk, run Set up backups: it finds the backup on Proton Drive and asks for your paper password." }
    }
}
