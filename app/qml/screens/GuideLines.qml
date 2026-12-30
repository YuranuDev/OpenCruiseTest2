// バックカメラのアシスト線(距離の目安の線)。地面の上の線を、映像の見え方(遠近)に合わせて描く。
//  - 合わせ方(reverseCamera.guide): 地面の長方形(幅 markWidth、バンパーから near〜far m)の 4 つの角が、映像のどこに見えるか。
//    この対応から、地面の座標 → 映像の座標の変換(射影変換)を求める。合わせていれば、距離・幅は実際の長さになる
//  - 舵角が分かるとき(motion.steerAvailable)は、線そのものが、今のハンドルで下がる道すじに曲がる(自転車モデル。
//    後輪の車軸の中心が曲がりの基準)。分からないときはまっすぐ
//  - 色は、下がる距離で 赤(0.5 m まで)・黄(1 m まで)・緑(それより先)。区切りに横線と距離を出す
//    左右の線は、区切りで切らずに 1 本につなげて描く(区切りごとに縁を付けると、縁が重なってつなぎ目が目立つため)
// 地面の座標: x = 車の右向き [m]、y = バンパーからの後ろ向き [m]。映像は鏡像(映像の右 = 車の右)で映っている前提。
import QtQuick
import OpenCruise

Item {
    id: root
    property var guide: reverseCamera.guide
    property rect videoRect: Qt.rect(0, 0, width, height)   // 映像が描かれている範囲(はみ出しも含む)
    property real curvature: 0          // 右が正 [1/m]
    property bool showLabels: true

    // ---- 射影変換(地面 → 映像 0..1)。解けない形なら null ----
    readonly property var h: {
        const g = guide, q = g.quad
        if (!q || q.length !== 8) return null
        const w = g.markWidth / 2
        const src = [[-w, g.near], [w, g.near], [w, g.far], [-w, g.far]]
        const m = []
        for (let i = 0; i < 4; ++i) {
            const x = src[i][0], y = src[i][1], u = Number(q[i * 2]), v = Number(q[i * 2 + 1])
            m.push([x, y, 1, 0, 0, 0, -u * x, -u * y, u])
            m.push([0, 0, 0, x, y, 1, -v * x, -v * y, v])
        }
        for (let c = 0; c < 8; ++c) {   // 掃き出し法
            let p = c
            for (let r = c + 1; r < 8; ++r) if (Math.abs(m[r][c]) > Math.abs(m[p][c])) p = r
            if (Math.abs(m[p][c]) < 1e-9) return null
            const t = m[c]; m[c] = m[p]; m[p] = t
            for (let r = 0; r < 8; ++r) {
                if (r === c) continue
                const f = m[r][c] / m[c][c]
                for (let k = c; k < 9; ++k) m[r][k] -= f * m[c][k]
            }
        }
        return m.map((row, i) => row[8] / row[i])
    }
    // 四角がねじれていない(凸で、向きがそろっている)か
    readonly property bool valid: {
        const q = guide.quad
        if (!h || !q) return false
        let sign = 0
        for (let i = 0; i < 4; ++i) {
            const a = i * 2, b = ((i + 1) % 4) * 2, c = ((i + 2) % 4) * 2
            const z = (q[b] - q[a]) * (q[c + 1] - q[b + 1]) - (q[b + 1] - q[a + 1]) * (q[c] - q[b])
            if (Math.abs(z) < 1e-5) return false
            if (sign === 0) sign = z > 0 ? 1 : -1
            else if ((z > 0 ? 1 : -1) !== sign) return false
        }
        return true
    }
    // 地面(x, y)→ この項目の px。地平線より向こうは null
    function toScreen(x, y) {
        const w = h[6] * x + h[7] * y + 1
        const w0 = h[7] * guide.near + 1        // 手前の目印と同じ側(正の側)か
        if (w * w0 <= 0 || Math.abs(w) < Math.abs(w0) * 0.05) return null
        return [videoRect.x + (h[0] * x + h[1] * y + h[2]) / w * videoRect.width,
                videoRect.y + (h[3] * x + h[4] * y + h[5]) / w * videoRect.height]
    }
    // 車の点(x0: 右向き、バンパーの位置)が、s m 下がったときの地面の位置
    function along(x0, s) {
        const k = curvature, oh = guide.overhang
        if (Math.abs(k) < 1e-4) return [x0, s]
        const r = 1 / k, a = -s * k
        const dx = x0 - r, dy = oh
        return [r + dx * Math.cos(a) - dy * Math.sin(a), dx * Math.sin(a) + dy * Math.cos(a) - oh]
    }

    readonly property var bands: {
        const max = guide.maxDist, out = [{ a: 0, b: Math.min(0.5, max), color: "#ff3b30" }]
        if (max > 0.5) out.push({ a: 0.5, b: Math.min(1, max), color: "#ffcc00" })
        for (let d = 1; d < max - 1e-6; d += 1) out.push({ a: d, b: Math.min(d + 1, max), color: "#34c759" })
        return out
    }

    // 描き直すのは、見た目が変わるときだけ(舵角の細かい揺れでは描き直さない)
    readonly property string key: [width, height, videoRect.x, videoRect.y, videoRect.width, videoRect.height, valid, visible,
                                   (Math.round(curvature * 400) / 400).toFixed(4), JSON.stringify(guide), showLabels].join("|")
    onKeyChanged: if (visible) canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            if (width <= 0 || height <= 0 || !root.valid) return
            const half = root.guide.carWidth / 2
            const lw = Math.max(3, height * 0.0085)
            // 線の並びを、まとめて 1 回で描く(半透明の色でも、重なったところが濃くならない)
            const stroke = (lines, color, w) => {
                ctx.strokeStyle = color
                ctx.lineWidth = w
                ctx.lineCap = "round"
                ctx.lineJoin = "round"
                ctx.beginPath()
                for (const pts of lines) {
                    if (pts.length < 2) continue
                    ctx.moveTo(pts[0][0], pts[0][1])
                    for (let i = 1; i < pts.length; ++i) ctx.lineTo(pts[i][0], pts[i][1])
                }
                ctx.stroke()
            }
            const at = (x0, s) => { const p = root.along(x0, s); return root.toScreen(p[0], p[1]) }
            const line = (x0, a, b) => {
                const n = Math.max(2, Math.ceil((b - a) / 0.12)), pts = []
                for (let i = 0; i <= n; ++i) {
                    const p = at(x0, a + (b - a) * i / n)
                    if (!p) break
                    pts.push(p)
                }
                return pts
            }
            // 区切りの横線(車幅いっぱい)
            const cross = (s) => {
                const pts = []
                for (let i = 0; i <= 8; ++i) { const p = at(-half + 2 * half * i / 8, s); if (p) pts.push(p) }
                return pts
            }
            const bands = root.bands
            // 暗い縁を先に描いて、明るい映像の上でも見えるように(線と横線をまとめて 1 回で)
            const end = bands[bands.length - 1].b
            stroke([line(-half, 0, end), line(half, 0, end)].concat(bands.map(b => cross(b.b))), "rgba(0,0,0,0.55)", lw * 2)
            // 色ごとに、手前の端(0 m)からその色の終わりまでを、遠い色から順に重ねる。下に前の色が続いているので、
            // 色の変わり目にすき間や段が出ない
            const colors = []
            for (const b of bands) if (colors.indexOf(b.color) < 0) colors.push(b.color)
            for (const c of colors.reverse()) {
                const own = bands.filter(b => b.color === c)
                const to = own[own.length - 1].b
                stroke([line(-half, 0, to), line(half, 0, to)].concat(own.map(b => cross(b.b))), c, lw)
            }
            if (!root.showLabels) return
            ctx.font = "bold " + Math.round(Math.max(13, height * 0.03)) + "px sans-serif"
            ctx.textBaseline = "middle"
            for (const b of root.bands) {
                const p = at(half, b.b)
                if (!p) continue
                const text = (b.b < 1 ? b.b.toFixed(1) : String(Number(b.b.toFixed(1)))) + " m"
                const x = Math.min(p[0] + lw * 3, width - ctx.measureText(text).width - 6)
                ctx.lineWidth = Math.max(3, lw * 0.8)
                ctx.strokeStyle = "rgba(0,0,0,0.7)"
                ctx.strokeText(text, x, p[1])
                ctx.fillStyle = b.color
                ctx.fillText(text, x, p[1])
            }
        }
    }
}
