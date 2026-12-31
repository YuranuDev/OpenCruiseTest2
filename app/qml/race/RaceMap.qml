// コースの図(北が上)。形はベストの周から作る。まだ無い間は、今の周で通った所を線にする。
// 赤い点 = 今いる所、白い輪 = ベストの周のゴースト、太い短い線 = スタート、小さい点 = 区間の境目。
import QtQuick
import OpenCruise

Item {
    id: root
    property color lineColor: Theme.textSecondary
    property color bandColor: Theme.mix(Theme.panelBorder, Theme.panel, 0.2)
    property bool showGhost: true
    readonly property var shape: race.outline
    property var trail: []
    readonly property var points: shape.length >= 6 ? shape : trail
    readonly property bool closed: shape.length >= 6
    // コースの座標 → 画面(枠に収まるように。上が北)
    readonly property var box: {
        let x0 = 0, x1 = 0, y0 = 0, y1 = 0
        for (let i = 0; i + 1 < points.length; i += 2) {
            x0 = Math.min(x0, points[i]); x1 = Math.max(x1, points[i])
            y0 = Math.min(y0, points[i + 1]); y1 = Math.max(y1, points[i + 1])
        }
        const pad = Math.max(10, Math.min(width, height) * 0.09)
        const k = Math.min((width - 2 * pad) / Math.max(60, x1 - x0), (height - 2 * pad) / Math.max(60, y1 - y0))
        return { k: Math.max(0.0001, k), cx: (x0 + x1) / 2, cy: (y0 + y1) / 2 }
    }
    function px(x) { return width / 2 + (x - box.cx) * box.k }
    function py(y) { return height / 2 - (y - box.cy) * box.k }
    readonly property real thick: Math.max(3, Math.min(width, height) * 0.022)

    Timer {
        interval: 500; repeat: true; triggeredOnStart: true
        running: root.visible && !root.closed && race.state === "running"
        onTriggered: root.trail = race.trail()
    }
    Connections {
        target: race
        function onStateChanged() { if (race.state !== "running") root.trail = [] }
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative
        readonly property var deps: [root.points, root.box, root.lineColor, root.bandColor, race.splitPoints]
        onDepsChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            const c = getContext("2d")
            c.reset()
            const p = root.points
            if (p.length < 4) return
            c.lineJoin = "round"; c.lineCap = "round"
            const path = () => {
                c.beginPath()
                c.moveTo(root.px(p[0]), root.py(p[1]))
                for (let i = 2; i + 1 < p.length; i += 2) c.lineTo(root.px(p[i]), root.py(p[i + 1]))
                if (root.closed) c.closePath()
            }
            c.strokeStyle = root.bandColor; c.lineWidth = root.thick * 2.4; path(); c.stroke()
            c.strokeStyle = root.lineColor; c.lineWidth = root.thick; path(); c.stroke()
            // スタートライン(進む向きと直角)
            const dx = p[2] - p[0], dy = p[3] - p[1], n = Math.max(0.001, Math.hypot(dx, dy)), h = root.thick * 2.6
            const sx = root.px(p[0]), sy = root.py(p[1])
            c.strokeStyle = Theme.accent; c.lineWidth = root.thick * 0.9
            c.beginPath(); c.moveTo(sx - dy / n * h, sy - dx / n * h); c.lineTo(sx + dy / n * h, sy + dx / n * h); c.stroke()
            const s = race.splitPoints
            c.fillStyle = Theme.warn
            for (let i = 0; i + 1 < s.length; i += 2) { c.beginPath(); c.arc(root.px(s[i]), root.py(s[i + 1]), root.thick * 1.1, 0, 2 * Math.PI); c.fill() }
        }
    }
    component Dot: Rectangle {
        property real mx: 0
        property real my: 0
        Behavior on mx { NumberAnimation { duration: 120 } }
        Behavior on my { NumberAnimation { duration: 120 } }
        x: root.px(mx) - width / 2
        y: root.py(my) - height / 2
        height: width
        radius: width / 2
    }
    Dot {
        visible: root.showGhost && race.hasGhost
        mx: race.ghostX; my: race.ghostY
        width: root.thick * 4
        color: "transparent"
        border.width: Math.max(2, root.thick * 0.7)
        border.color: Theme.mix(root.lineColor, "#ffffff", 0.7)
    }
    Dot {
        visible: race.hasPosition && root.points.length >= 4
        mx: race.posX; my: race.posY
        width: root.thick * 4
        color: Theme.error
        border.width: 2
        border.color: "#ffffff"
    }
    Text {
        anchors.centerIn: parent
        width: parent.width * 0.86
        visible: root.points.length < 4
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        font.family: Theme.fontFamily
        font.pixelSize: Math.max(11, 17 * Theme.uiScale)
        color: root.lineColor
        text: "1 周走ると、ここにコースの形が出ます"
    }
}
