import QtQuick
import QtQuick.Layouts

// Nothing to show, loading, or an error: always a sentence, never a blank.
Label {
    property var fetch: null
    property string empty: ""
    color: fetch && fetch.error ? Theme.red : Theme.mute
    text: fetch && fetch.error ? fetch.error : fetch && fetch.value === null ? "Loading…" : empty
    visible: text !== ""
    Layout.fillWidth: true
}
