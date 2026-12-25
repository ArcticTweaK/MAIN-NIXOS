import QtQuick

// kind: body, small, title, big, mono
Text {
    property string kind: "body"
    font.family: kind === "mono" ? Theme.mono : Theme.sans
    font.pixelSize: ({ body: 15, small: 13, title: 18, big: 30, mono: 13 })[kind] ?? 15
    font.weight: kind === "title" || kind === "big" ? Font.DemiBold : Font.Normal
    font.features: ({ "liga": 0, "calt": 0 })
    color: kind === "small" ? Theme.mute : Theme.ink
    wrapMode: Text.Wrap
    // Not a binding: lineHeight can change lineCount, which Qt reports as a loop.
    onLineCountChanged: lineHeight = wrapMode === Text.NoWrap || lineCount < 2 ? 1 : kind === "big" ? 1.08 : 1.2
    textFormat: Text.PlainText
}
