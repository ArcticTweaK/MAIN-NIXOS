import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as C
import Empyrean
import EmpyreanNative

// A small box for longer text or a piece of Nix. Nothing counts until "Use this".
ColumnLayout {
    id: root
    property string text: ""
    property bool nix: true
    signal done(string text)
    spacing: 8
    Layout.fillWidth: true
    C.TextArea {
        id: area
        Layout.fillWidth: true
        text: root.text
        color: Theme.codeInk
        font.family: Theme.mono
        font.pixelSize: 13
        padding: 12
        wrapMode: TextEdit.Wrap
        selectByMouse: true
        selectionColor: Theme.blue
        Accessible.name: root.nix ? "Nix code" : "Text"
        background: Rectangle { color: Theme.code; radius: 9; border.width: area.activeFocus ? 2 : 1; border.color: area.activeFocus ? Theme.sky : Theme.line }
        NixColors { document: root.nix ? area.textDocument : null }
    }
    RowLayout {
        visible: area.text !== root.text
        spacing: 8
        Btn { text: "Use this"; kind: "primary"; onClicked: root.done(area.text) }
        Btn { text: "Cancel"; onClicked: area.text = root.text }
    }
}
