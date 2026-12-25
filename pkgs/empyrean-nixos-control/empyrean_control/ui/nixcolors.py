"""Colours for Nix code while you type. The read-only view gets its colours from the engine."""

import re

from PySide6.QtCore import Property, QObject, Signal
from PySide6.QtGui import QColor, QSyntaxHighlighter, QTextCharFormat
from PySide6.QtQuick import QQuickTextDocument

RULES = [
    (r"\b(let|in|with|rec|inherit|if|then|else|assert|or)\b", "#bb9af7"),
    (r"\b(true|false|null|\d+(\.\d+)?)\b", "#ff9e64"),
    (r"[\w'\"-]+(\.[\w'\"-]+)*(?=\s*=(?!=))", "#7dcfff"),
    (r'"(?:[^"\\]|\\.)*"', "#9ece6a"),
    (r"(?<!\S)#.*$|^\s*#.*$", "#7f88ad"),
]


class Painter(QSyntaxHighlighter):
    def __init__(self, document):
        super().__init__(document)
        self.rules = []
        for pattern, colour in RULES:
            look = QTextCharFormat()
            look.setForeground(QColor(colour))
            self.rules.append((re.compile(pattern), look))
        self.string = self.rules[3][1]

    def highlightBlock(self, text):
        for pattern, look in self.rules:
            for match in pattern.finditer(text):
                self.setFormat(match.start(), match.end() - match.start(), look)
        # '' strings run over several lines; state 1 means one is still open.
        inside, start = self.previousBlockState() == 1, 0
        for match in re.finditer(r"''(?!['$\\])", text):
            if inside:
                self.setFormat(start, match.end() - start, self.string)
            inside, start = not inside, match.start()
        if inside:
            self.setFormat(start, len(text) - start, self.string)
        self.setCurrentBlockState(1 if inside else 0)


class NixColors(QObject):
    changed = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._document = self._painter = None

    def _set(self, document):
        self._document = document
        if self._painter:
            self._painter.setDocument(None)
        self._painter = Painter(document.textDocument()) if document else None
        self.changed.emit()

    document = Property(QQuickTextDocument, lambda s: s._document, _set, notify=changed)
