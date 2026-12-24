import QtQuick
import QtQuick.Layouts

// One health check with its fix.
Line {
    id: root
    property var check: ({})
    title: check.title || ""
    detail: check.detail || ""
    lead: Mark { state_: root.check.state || "unknown"; size: 20 }
    Btn {
        visible: root.check.state !== "ok" && (!!root.check.action || !!root.check.page)
        text: root.check.action ? (root.check.label || App.action(root.check.action).title) : "Show"
        onClicked: root.check.action ? App.run(root.check.action) : App.go(root.check.page)
    }
}
