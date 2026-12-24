import QtQuick
import QtQuick.Layouts
import Empyrean

Page {
    id: page
    title: "Security"
    intro: "What protects this computer, and which programs are listening."
    Fetch { id: ports; call: "ports" }
    Panel {
        title: "Protections"
        Repeater { model: Engine.health.filter(r => r.area === "security"); CheckLine { required property var modelData; check: modelData } }
    }
    Panel {
        title: "Listening programs"
        note: "“This computer only” cannot be reached from outside. The rest is still behind your firewall."
        tools: IconBtn { glyph: "refresh-cw"; tip: "Look again"; onClicked: ports.load() }
        Repeater {
            model: ports.value || []
            Line {
                required property var modelData
                title: modelData.name
                detail: modelData.local ? "This computer only" : modelData.address.startsWith("192.168.122.") ? "Virtual machines only" : "All networks, if the firewall allows it"
                Label { text: "port " + modelData.port; color: Theme.mute }
            }
        }
        Empty { fetch: ports; empty: ports.value && ports.value.length === 0 ? "Nothing is listening." : "" }
    }
}
