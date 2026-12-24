"""A small line graph. Draws only when its data changes, so an idle page costs nothing."""

from PySide6.QtCore import Property, QPointF, QRectF, Qt, Signal
from PySide6.QtGui import QColor, QLinearGradient, QPainter, QPainterPath, QPen
from PySide6.QtQuick import QQuickPaintedItem


class Graph(QQuickPaintedItem):
    """series: [{"values": [..numbers or null..], "color": "#hex"}], times: [seconds], ceiling: 0 = automatic"""

    changed = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setAntialiasing(True)
        self._series, self._times, self._ceiling = [], [], 0.0
        self._from = self._to = 0.0

    def _set(self, name, value):
        setattr(self, name, value)
        self.changed.emit()
        self.update()

    series = Property("QVariant", lambda s: s._series, lambda s, v: s._set("_series", _plain(v) or []), notify=changed)
    times = Property("QVariant", lambda s: s._times, lambda s, v: s._set("_times", _plain(v) or []), notify=changed)
    ceiling = Property(float, lambda s: s._ceiling, lambda s, v: s._set("_ceiling", v), notify=changed)
    start = Property(float, lambda s: s._from, lambda s, v: s._set("_from", v), notify=changed)
    end = Property(float, lambda s: s._to, lambda s, v: s._set("_to", v), notify=changed)

    def _top(self):
        if self._ceiling > 0:
            return self._ceiling
        return max((v for s in self._series for v in s.get("values", []) if v is not None), default=0) * 1.1 or 1.0

    def paint(self, painter: QPainter):
        width, height = self.width(), self.height()
        painter.setPen(QPen(QColor("#26262e"), 1))
        for fraction in (0.0, 0.25, 0.5, 0.75, 1.0):
            y = 1 + (height - 2) * fraction
            painter.drawLine(QPointF(0, y), QPointF(width, y))
        times = self._times
        if len(times) < 2 or width < 4:
            return
        first = self._from or times[0]
        span = max(1.0, (self._to or times[-1]) - first)
        # A hole in the record (computer off) must look like a hole, not a line.
        steps = sorted(b - a for a, b in zip(times, times[1:], strict=False))
        gap = max(steps[len(steps) // 2] * 3.5, 30)
        top = self._top()
        for index, line in enumerate(self._series):
            color = QColor(line.get("color", "#5aa2ff"))
            path, fill, last, begun = QPainterPath(), QPainterPath(), None, None
            for when, value in zip(times, line.get("values", []), strict=False):
                if value is None or when < first:
                    last = None if value is None else last
                    continue
                x = (when - first) / span * width
                y = 1 + (height - 2) * (1 - max(0.0, min(1.0, value / top)))
                if last is None or when - last[0] > gap:
                    if begun is not None:
                        fill.lineTo(last[1], height)
                        fill.closeSubpath()
                    path.moveTo(x, y)
                    fill.moveTo(x, height)
                    fill.lineTo(x, y)
                    begun = x
                else:
                    path.lineTo(x, y)
                    fill.lineTo(x, y)
                last = (when, x)
            if begun is not None and last:
                fill.lineTo(last[1], height)
                fill.closeSubpath()
            if index == 0:
                shade = QLinearGradient(0, 0, 0, height)
                tint = QColor(color)
                tint.setAlpha(70)
                shade.setColorAt(0, tint)
                tint.setAlpha(0)
                shade.setColorAt(1, tint)
                painter.fillPath(fill, shade)
            pen = QPen(color, 2)
            pen.setJoinStyle(Qt.PenJoinStyle.RoundJoin)
            painter.setPen(pen)
            painter.setBrush(Qt.BrushStyle.NoBrush)
            painter.setClipRect(QRectF(0, 0, width, height))
            painter.drawPath(path)


def _plain(value):
    """QML hands over JS arrays as QJSValue; unwrap them once."""
    return value.toVariant() if hasattr(value, "toVariant") else value
