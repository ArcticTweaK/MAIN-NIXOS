pragma Singleton
import QtQuick

// How any page asks the window for something. Main.qml listens.
QtObject {
    signal openPage(string id)
    signal wants(string action, var params, var note)
    signal toast(string text, string state)
    signal showJob(int id)

    // Run an action from the engine's list. Main.qml handles confirmation.
    function run(action, params, note) { wants(action, params || {}, note || "") }
    function go(page) { openPage(page) }
    // What you were typing to Claude, kept while you look at other pages.
    property string draft: ""
    property string from: ""       // the page you were on before Claude's
    function ask(text) { draft = text; openPage("claude") }
    function action(id) { return Engine.actions.find(a => a.id === id) || { id: id, title: id, about: "" } }
    // Is a job of this kind running? Reads Engine.jobs so bindings follow it.
    function busy(ids) { return Engine.jobs.some(j => j.state === "running" && ids.indexOf(j.action) >= 0) }
}
