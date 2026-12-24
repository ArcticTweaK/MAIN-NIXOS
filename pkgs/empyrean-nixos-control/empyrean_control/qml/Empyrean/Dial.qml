import QtQuick
import QtQuick.Shapes

// The spheres: one ring per resource around a single centre.
Item {
    id: root
    property var rings: []     // [{name, value 0..100, tint, text}]
    property int hot: -1       // ring under the pointer or its legend row
    readonly property real thick: Math.max(9, width * 0.042)
    readonly property real step: thick * 1.62
    readonly property int busiest: {
        let best = 0
        // A full-ish disk is not activity, so rings marked `steady` never take the centre by themselves.
        for (let i = 1; i < rings.length; i++) if (!rings[i].steady && (rings[i].value || 0) > (rings[best].value || 0)) best = i
        return best
    }
    readonly property var shown: rings[hot >= 0 ? hot : busiest] || ({ name: "", value: 0 })
    implicitWidth: 300
    implicitHeight: width

    Repeater {
        model: root.rings.length
        Shape {
            id: ring
            required property int index
            readonly property var data_: root.rings[index] || ({ value: 0, tint: "#fff" })
            readonly property real r: root.width / 2 - root.thick / 2 - index * root.step
            property real sweep: 3.6 * Math.max(0.6, Math.min(99.9, data_.value || 0))
            Behavior on sweep { NumberAnimation { duration: Theme.slow; easing.type: Easing.OutCubic } }
            anchors.fill: parent
            opacity: root.hot < 0 || root.hot === index ? 1 : 0.35
            Behavior on opacity { NumberAnimation { duration: Theme.quick } }
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeColor: "#24242c"; strokeWidth: root.thick; fillColor: "transparent"
                PathAngleArc { centerX: root.width / 2; centerY: root.height / 2; radiusX: ring.r; radiusY: ring.r; startAngle: 0; sweepAngle: 360 }
            }
            ShapePath {
                strokeColor: ring.data_.tint; strokeWidth: root.thick; fillColor: "transparent"; capStyle: ShapePath.RoundCap
                PathAngleArc { centerX: root.width / 2; centerY: root.height / 2; radiusX: ring.r; radiusY: ring.r; startAngle: -90; sweepAngle: ring.sweep }
            }
        }
    }
    Column {
        anchors.centerIn: parent
        spacing: 0
        Label { anchors.horizontalCenter: parent.horizontalCenter; text: Theme.pct(root.shown.value); kind: "big"; font.pixelSize: Math.max(20, root.width * 0.1) }
        Label { anchors.horizontalCenter: parent.horizontalCenter; text: root.shown.name; kind: "small" }
    }
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        onExited: root.hot = -1
        onPositionChanged: mouse => {
            const d = Math.hypot(mouse.x - width / 2, mouse.y - height / 2)
            const i = Math.floor((width / 2 - d) / root.step)
            root.hot = i >= 0 && i < root.rings.length && d < width / 2 ? i : -1
        }
    }
    Accessible.role: Accessible.Chart
    Accessible.name: rings.map(r => r.name + " " + Theme.pct(r.value)).join(", ")
}
