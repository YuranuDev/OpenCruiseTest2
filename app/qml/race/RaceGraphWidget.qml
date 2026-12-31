// 加速計測の「加速グラフ」: 横 = 時間、縦 = 速度。今回の線(アクセント色)を、最速のときの線(紫)と重ねる。
// 縦の範囲は条件に合わせる(0 → 100 なら 0〜100 km/h)。計り終えた後は、次に計り始めるまでそのまま残る。
import QtQuick
import OpenCruise

WidgetBase {
    id: root
    readonly property real m: root.innerMargin
    readonly property bool showBest: config.showBest !== false
    readonly property color bestColor: Theme.night ? "#b98aff" : "#8f4fe0"

    RaceRangeData { id: d; active: root.onScreen; wantTrace: true; onUpdated: canvas.requestPaint() }

    readonly property var axis: {
        const r = d.range
        const last = l => l.length >= 2 ? l[l.length - 2] : 0
        const t = Math.max(2, last(d.now), showBest ? last(d.best) : 0, d.live.running ? d.live.elapsed : 0) * 1.04
        let lo = 0, hi = 100
        if (r && !r.distance) { lo = Math.min(r.from, r.to); hi = Math.max(r.from, r.to) }
        else {
            let v = 60
            for (const l of [d.now, d.best]) for (let i = 1; i < l.length; i += 2) v = Math.max(v, l[i])
            hi = Math.ceil(v / 20) * 20
        }
        const nice = span => { const raw = span / 4, p = Math.pow(10, Math.floor(Math.log(raw) / Math.LN10)); return [1, 2, 2.5, 5, 10].map(k => k * p).find(s => s >= raw - 1e-9) }
        return { t: t, lo: lo, hi: hi, tStep: Math.max(0.5, nice(t)), vStep: nice(hi - lo) }
    }

    Row {
        id: head
        anchors { left: parent.left; right: parent.right; top: parent.top; margins: root.m }
        height: root.titleBarHeight
        spacing: 6
        MaterialIcon { visible: root.titleVisible; anchors.verticalCenter: parent.verticalCenter; name: "show_chart"; size: root.titleBarHeight; color: Theme.accent }
        Text { visible: root.titleVisible; anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: root.titleFontSize; font.bold: true; color: Theme.textSecondary; text: root.titleText("加速グラフ") }
    }
    Row {
        anchors { right: parent.right; top: parent.top; margins: root.m }
        height: root.titleBarHeight
        spacing: 12 * Theme.uiScale
        component Legend: Row {
            property color tone: Theme.accent
            property string label: ""
            height: root.titleBarHeight
            spacing: 5
            Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 16 * Theme.uiScale; height: 4 * Theme.uiScale; radius: 2; color: parent.tone }
            Text { anchors.verticalCenter: parent.verticalCenter; font.family: Theme.fontFamily; font.pixelSize: root.titleFontSize * 0.92; color: Theme.textSecondary; text: parent.label }
        }
        Legend { tone: Theme.accent; label: d.live.running ? "計測中" : "前回" }
        Legend { visible: root.showBest; tone: root.bestColor; label: d.range && d.range.lastBest ? "前の最速" : "最速" }
    }
    Text {
        anchors.centerIn: canvas
        visible: d.now.length < 4 && d.best.length < 4
        font.family: Theme.fontFamily; font.pixelSize: root.detailFontSize; color: Theme.textSecondary
        text: "計ると、ここに線が出ます"
    }
    Canvas {
        id: canvas
        anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom; margins: root.m; topMargin: 4 }
        renderStrategy: Canvas.Cooperative
        readonly property var deps: [root.axis, root.showBest, Theme.night, Theme.accent, root.bestColor]
        onDepsChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const c = getContext("2d")
            c.reset()
            const a = root.axis, fs = Math.max(10, Math.round(12 * Theme.uiScale))
            const L = fs * 2.3, B = fs * 1.7, W = width - L - fs * 0.6, H = height - B - fs * 0.5, T = fs * 0.5
            if (W < 20 || H < 20) return
            const X = t => L + t / a.t * W, Y = v => T + (1 - (v - a.lo) / (a.hi - a.lo)) * H
            c.font = fs + "px '" + Theme.numberFontFamily + "'"
            c.fillStyle = Theme.textSecondary
            c.strokeStyle = Theme.panelBorder
            c.lineWidth = 1
            c.textAlign = "right"; c.textBaseline = "middle"
            for (let v = Math.ceil(a.lo / a.vStep) * a.vStep; v <= a.hi + 1e-6; v += a.vStep) {
                const y = Math.round(Y(v)) + 0.5
                c.beginPath(); c.moveTo(L, y); c.lineTo(L + W, y); c.stroke()
                c.fillText(String(Math.round(v)), L - fs * 0.45, y)
            }
            c.textAlign = "center"; c.textBaseline = "top"
            for (let t = 0; t <= a.t + 1e-6; t += a.tStep) {
                const x = X(t)
                if (x > L + W - fs * 1.2 && t > 0) continue   // 右端は「秒」を出す
                c.fillText(String(Number(t.toFixed(1))), x, T + H + fs * 0.35)
            }
            c.textAlign = "right"
            c.fillText("秒", L + W + fs * 0.5, T + H + fs * 0.35)
            c.lineJoin = "round"; c.lineCap = "round"
            const line = (l, color, w) => {
                if (l.length < 4) return
                c.strokeStyle = color; c.lineWidth = w
                c.beginPath(); c.moveTo(X(l[0]), Y(l[1]))
                for (let i = 2; i + 1 < l.length; i += 2) c.lineTo(X(l[i]), Y(Math.max(a.lo, Math.min(a.hi, l[i + 1]))))
                c.stroke()
            }
            if (root.showBest) line(d.best, root.bestColor, 2.5 * Theme.uiScale)
            line(d.now, Theme.accent, 3.6 * Theme.uiScale)
            const n = d.now
            if (d.live.running && n.length >= 2) {
                c.fillStyle = Theme.accent
                c.beginPath(); c.arc(X(n[n.length - 2]), Y(Math.max(a.lo, Math.min(a.hi, n[n.length - 1]))), 5.5 * Theme.uiScale, 0, 2 * Math.PI); c.fill()
            }
        }
    }
}
