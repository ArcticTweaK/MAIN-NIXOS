import QtQuick
import "Icons.js" as Icons

Text {
    property string name: ""
    property int size: 18
    text: Icons.codes[name] ? String.fromCodePoint(Icons.codes[name]) : ""
    font.family: "lucide"
    font.pixelSize: size
    color: Theme.mute
    width: size
    height: size
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    Accessible.ignored: true
}
