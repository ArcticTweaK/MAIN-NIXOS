import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Storage"
    intro: over.value ? Theme.bytes(over.value.free) + " free of " + Theme.bytes(over.value.total) + "." : ""
    property var path: null
    readonly property var o: over.value
    tools: Btn { glyph: "refresh-cw"; text: page.o && page.o.when ? "Measure again" : "Measure folders"; enabled: !App.busy(["scan"]); onClicked: App.run("scan") }
    Fetch { id: over; call: "storage"; after: ["scan", "trash", "empty-trash", "clear-cache", "clean", "optimise"] }
    Fetch { id: dir; call: "folder"; args: ({ path: page.path }); after: ["scan"] }
    Fetch { id: big; call: "big_files"; after: ["scan", "trash"] }

    Panel {
        title: "The whole disk"
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 34
            radius: 9
            color: Theme.p2
            clip: true
            Row {
                anchors.fill: parent
                Repeater {
                    model: whole.parts
                    Rectangle { required property var modelData; width: page.o ? parent.width * modelData.size / page.o.total : 0; height: 34; color: modelData.tint }
                }
            }
        }
        Flow {
            id: whole
            readonly property var parts: !page.o ? [] : page.o.when ? [
                { name: "Home folder", size: page.o.home, tint: Theme.sky },
                { name: "Nix store", size: page.o.store, tint: Theme.violet },
                { name: "Everything else", size: Math.max(0, page.o.used - page.o.home - page.o.store), tint: Theme.amber }
            ] : [{ name: "Used", size: page.o.used, tint: Theme.sky }]
            spacing: 22
            Layout.fillWidth: true
            Repeater {
                model: whole.parts.concat(page.o ? [{ name: "Free", size: page.o.free, tint: Theme.p2 }] : [])
                Row {
                    required property var modelData
                    spacing: 8
                    Rectangle { width: 11; height: 11; radius: 3; color: modelData.tint; border.color: Theme.line; anchors.verticalCenter: parent.verticalCenter }
                    Label { text: modelData.name; font.pixelSize: 14 }
                    Label { text: Theme.bytes(modelData.size); color: Theme.mute; font.pixelSize: 14 }
                }
            }
        }
        Label { visible: !!page.o && !page.o.when; text: "Measure your folders to see what is inside. It runs quietly in the background."; color: Theme.mute; Layout.fillWidth: true }
    }

    Panel {
        visible: !!dir.value
        title: "Folders"
        note: dir.value ? "Measured " + Theme.ago(dir.value.when) + ". Folders over 50 MB, three levels deep." : ""
        tools: [
            Btn { visible: !!dir.value && dir.value.path !== dir.value.home; glyph: "chevron-left"; text: "Up"; onClicked: page.path = dir.value.path.replace(/\/[^/]+$/, "") },
            IconBtn { glyph: "folder"; tip: "Open in Dolphin"; onClicked: Desk.openFolder(dir.value.path) }
        ]
        Label { text: dir.value ? dir.value.path.replace(dir.value.home, "Home").replace(/\//g, "  ›  ") : ""; color: Theme.mute; Layout.fillWidth: true }
        Repeater {
            model: dir.value ? dir.value.rows.slice(0, 16) : []
            RowLayout {
                id: entry
                required property var modelData
                spacing: 12
                Layout.fillWidth: true
                Icon { name: "folder"; color: entry.modelData.open ? Theme.sky : Theme.mute }
                Label { text: entry.modelData.name; Layout.preferredWidth: Math.min(280, page.wide * 0.32); elide: Text.ElideRight; wrapMode: Text.NoWrap }
                Meter { value: dir.value && dir.value.total ? entry.modelData.size / dir.value.total : 0; Layout.fillWidth: true; implicitHeight: 8 }
                Label { text: Theme.bytes(entry.modelData.size); Layout.preferredWidth: 80; horizontalAlignment: Text.AlignRight }
                IconBtn { glyph: "chevron-right"; tip: "Look inside"; opacity: entry.modelData.open ? 1 : 0; enabled: entry.modelData.open; onClicked: page.path = entry.modelData.path }
            }
        }
    }

    Panel {
        visible: !!big.value && big.value.length > 0
        title: "Biggest files"
        note: "Moving one to the Trash can be undone. Space comes back when you empty the Trash."
        Repeater {
            model: (big.value || []).slice(0, 15)
            Line {
                id: file
                required property var modelData
                title: modelData.path.split("/").pop()
                detail: modelData.path.replace(/\/[^/]+$/, "").replace(/^\/home\/[^/]+/, "Home") + ", " + Theme.ago(modelData.time)
                Label { text: Theme.bytes(file.modelData.size) }
                IconBtn { glyph: "folder"; tip: "Open its folder"; onClicked: Desk.openFolder(file.modelData.path) }
                IconBtn { glyph: "trash-2"; tip: "Move to Trash"; onClicked: App.run("trash", { path: file.modelData.path }, file.modelData.path.split("/").pop() + " (" + Theme.bytes(file.modelData.size) + ") goes to the Trash. You can restore it from there.") }
            }
        }
    }

    Panel {
        title: "Get space back"
        Line {
            title: "Trash"
            detail: page.o ? Theme.plural(page.o.trash.count, "item") + ", " + Theme.bytes(page.o.trash.size) : ""
            lead: Icon { name: "trash-2" }
            Btn { text: "Empty"; kind: "danger"; enabled: !!page.o && page.o.trash.count > 0; onClicked: App.run("empty-trash") }
        }
        Line {
            title: "Old generations"
            detail: "Systems beyond the number you keep."
            lead: Icon { name: "layers" }
            Btn { text: "Clean"; onClicked: App.run("clean") }
        }
        Repeater {
            model: page.o ? page.o.caches : []
            Line {
                id: cache
                required property var modelData
                title: modelData.name + ", " + Theme.bytes(modelData.size)
                detail: modelData.effect
                lead: Icon { name: "eraser" }
                Btn { text: "Clear"; onClicked: App.run("clear-cache", { id: cache.modelData.id }, "Deletes " + Theme.bytes(cache.modelData.size) + " in " + cache.modelData.path + ". " + cache.modelData.effect) }
            }
        }
        Empty { fetch: over }
    }
}
