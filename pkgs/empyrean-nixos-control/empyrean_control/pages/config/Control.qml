import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean

// The right control for a value. Shows `value`; asks for another through picked().
RowLayout {
    id: root
    property string kind: "string"
    property var value
    property var choices: []
    property bool optional: false
    property var low: null
    property var high: null
    property string name: ""
    signal picked(var value)
    readonly property bool unset: value === null || value === undefined
    readonly property bool whole: kind === "int"
    spacing: 8

    function number(text) {
        const n = Number(String(text).replace(",", "."))
        if (text === "" || isNaN(n)) return null
        const fit = Math.min(high === null ? n : high, Math.max(low === null ? n : low, n))
        return whole ? Math.round(fit) : fit
    }

    Toggle { visible: root.kind === "bool" && !root.optional; on: root.value === true; name: root.name; onAsked: v => root.picked(v) }
    Segments {
        visible: root.kind === "bool" && root.optional
        value: root.unset ? "none" : root.value ? "on" : "off"
        options: [{ key: "none", text: "Not set" }, { key: "off", text: "Off" }, { key: "on", text: "On" }]
        onPicked: key => root.picked(key === "none" ? null : key === "on")
    }
    C.ComboBox {
        id: combo
        visible: root.kind === "enum"
        readonly property var rows: (root.optional ? ["not set"] : []).concat(root.choices)
        model: visible ? rows : []
        currentIndex: Math.max(0, rows.indexOf(root.unset ? "not set" : root.value))
        implicitWidth: 200
        implicitHeight: 36
        Accessible.name: root.name
        onActivated: index => { const v = rows[index]; root.picked(v === "not set" && root.optional ? null : v); currentIndex = Qt.binding(() => Math.max(0, rows.indexOf(root.unset ? "not set" : root.value))) }
        background: Rectangle { radius: 9; color: Theme.p2; border.width: combo.visualFocus ? 2 : 1; border.color: combo.visualFocus ? Theme.amber : Theme.line }
        contentItem: Label { text: combo.displayText; leftPadding: 12; verticalAlignment: Text.AlignVCenter; font.pixelSize: 14; wrapMode: Text.NoWrap; elide: Text.ElideRight }
        indicator: Icon { name: "chevron-down"; size: 15; x: combo.width - 25; y: (combo.height - height) / 2 }
        delegate: C.ItemDelegate {
            id: choice
            required property var modelData
            required property int index
            width: combo.width - 8
            height: 34
            background: Rectangle { radius: 7; color: choice.hovered || combo.highlightedIndex === choice.index ? Theme.p2 : "transparent" }
            contentItem: Label { text: choice.modelData; font.pixelSize: 14; wrapMode: Text.NoWrap; verticalAlignment: Text.AlignVCenter; color: combo.currentIndex === choice.index ? Theme.sky : Theme.ink }
        }
        popup: C.Popup {
            y: combo.height + 4
            width: combo.width
            padding: 4
            implicitHeight: Math.min(contentItem.implicitHeight + 8, 300)
            background: Rectangle { color: Theme.rail; radius: 10; border.color: Theme.line }
            contentItem: ListView { clip: true; implicitHeight: contentHeight; model: combo.popup.visible ? combo.delegateModel : null; currentIndex: combo.highlightedIndex }
        }
    }
    RowLayout {
        visible: root.kind === "int" || root.kind === "number"
        spacing: 4
        IconBtn { glyph: "minus"; tip: "Less"; enabled: !root.unset && (root.low === null || root.value > root.low); onClicked: root.picked(root.number(String(+(root.value - (root.whole ? 1 : 0.05)).toFixed(4)))) }
        Field {
            id: digits
            implicitWidth: 84
            implicitHeight: 36
            horizontalAlignment: Text.AlignHCenter
            leftPadding: 6; rightPadding: 6
            font.pixelSize: 14
            placeholderText: "not set"
            Accessible.name: root.name
            text: root.unset ? "" : String(root.value)
            onEditingFinished: {
                const v = text.trim() === "" && root.optional ? null : root.number(text.trim())
                if (v !== null || (text.trim() === "" && root.optional)) { if (v !== root.value) root.picked(v) }
                text = Qt.binding(() => root.unset ? "" : String(root.value))
            }
        }
        IconBtn { glyph: "plus"; tip: "More"; enabled: !root.unset && (root.high === null || root.value < root.high); onClicked: root.picked(root.number(String(+(root.value + (root.whole ? 1 : 0.05)).toFixed(4)))) }
    }
    Rectangle {
        visible: root.kind === "string" && /^#[0-9a-fA-F]{6}$/.test(root.value || "")
        implicitWidth: 28; implicitHeight: 28; radius: 7; border.color: Theme.line
        color: visible ? root.value : "transparent"
    }
    Field {
        id: line
        visible: root.kind === "string"
        implicitWidth: 230
        implicitHeight: 36
        font.pixelSize: 14
        placeholderText: root.optional ? "not set" : "empty"
        Accessible.name: root.name
        text: root.unset ? "" : String(root.value)
        onActiveFocusChanged: if (!activeFocus) cursorPosition = 0
        onEditingFinished: {
            const v = text === "" && root.optional ? null : text
            if (v !== root.value && !(v === null && root.unset)) root.picked(v)
            text = Qt.binding(() => root.unset ? "" : String(root.value))
            cursorPosition = 0
        }
        Component.onCompleted: cursorPosition = 0
    }
}
