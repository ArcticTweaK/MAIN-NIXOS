import QtQuick

// A state as shape AND colour, so it reads without colour vision.
Icon {
    property string state_: "ok"
    name: ({ ok: "circle-check", note: "info", warn: "triangle-alert", bad: "circle-alert", unknown: "info",
             running: "refresh-cw", done: "circle-check", warning: "triangle-alert", failed: "circle-alert", stopped: "square" })[state_] ?? "info"
    color: Theme.state(state_)
}
