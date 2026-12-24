import QtQuick

// Asks the engine once, keeps the answer, and asks again when it may be stale.
QtObject {
    id: root
    property string call: ""
    property var args: ({})
    property var after: []          // action ids that make the answer stale
    property bool active: true
    property var value: null
    property string error: ""
    property bool loading: false
    property int _wait: 0
    signal ready(var value)

    function load() {
        if (!Engine.connected || !active || call === "") return
        loading = true
        _wait = Engine.request(call, args)
    }
    onArgsChanged: if (_wait) load()
    onActiveChanged: if (active && value === null) load()
    Component.onCompleted: load()
    property Connections _c: Connections {
        target: Engine
        function onReply(id, data, error) {
            if (id !== root._wait || !id) return
            root.loading = false
            root.error = error
            if (error === "") { root.value = data; root.ready(data) }
        }
        function onConnectedChanged() { root.load() }
        function onSomethingChanged(action) { if (root.after.indexOf(action) >= 0) root.load() }
    }
}
