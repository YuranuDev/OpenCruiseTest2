// オープニング「ナイトドライブ」(キャラクターなし)。中央のロゴが地平線の 1 点へ縮み、夕暮れの道が現れて、街灯と車線が流れていく。
// 前を走る車が現れ、空に文字だけの「OpenCruise」が出て終わる。終わったあとも、道は流れ続ける。
//  - 街灯と車線は、消失点(vp)を中心に大きさを変えるだけで、奥から手前へ来るように見せる(大きさ = 1 / 距離)
//  - 夜の絵なので、昼夜では変わらない。画像は、この映像用に描いたもの(resources/images/opening/night_*.png ほか)
//  - 動きの作り方の決まりは OpeningBase
import QtQuick
import OpenCruise

OpeningBase {
    id: root
    sources: [bg, dashImg, lampImg, carImg, word]
    statusColor: "#a9a4c4"
    // 場面の時刻(ms)。dot: ロゴが縮む / road: 道が現れる / car: 前の車 / word: 文字
    readonly property var times: shortVersion ? { dot: 150, road: 330, car: 900, word: 1450 } : { dot: 300, road: 520, car: 1700, word: 2700 }
    readonly property real k: height / 720                     // 絵の大きさ(高さに合わせる)
    readonly property real vx: width / 2                       // 消失点
    readonly property real vy: height * 0.46

    Item { id: clock }
    component Wait: ScaleAnimator { target: clock; from: 0; to: 1 }
    component Pic: Image { asynchronous: true; smooth: true; mipmap: true }

    // 距離 far から near まで一定の速さで近づくときの、大きさ 1 / 距離 の曲線(0〜1 にそろえる。easing.bezierCurve 用)
    readonly property real far: 30
    readonly property real near: 0.42
    readonly property var comeCurve: {
        const s = t => (1 / (far - (far - near) * t) - 1 / far) / (1 / near - 1 / far)
        const d = t => (far - near) / Math.pow(far - (far - near) * t, 2) / (1 / near - 1 / far)
        const ts = [0, 0.4, 0.65, 0.8, 0.89, 0.94, 0.97, 0.985, 1], out = []
        for (let i = 1; i < ts.length; ++i) {
            const a = ts[i - 1], b = ts[i], h = (b - a) / 3
            out.push(a + h, s(a) + d(a) * h, b - h, s(b) - d(b) * h, b, i === ts.length - 1 ? 1 : s(b))
        }
        return out
    }

    // ---- 景色 ----
    Item {
        id: scene
        anchors.fill: parent
        opacity: 0
        OpacityAnimator on opacity {
            running: root.running; from: 0; to: 1; duration: root.times.road + 600
            easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.road, 600)
        }
        Pic {
            id: bg
            // 絵の中の消失点(横の中央・高さの 46%)が、画面の消失点に重なるように置く
            height: Math.max(root.height, root.width * 900 / 1600); width: height * 1600 / 900
            x: root.vx - width / 2; y: root.vy - height * 0.46
            source: root.img + "night_bg.png"
        }

        // 奥から手前へ流れる部品(大きさ 0 の部品を消失点に置き、その中の絵を、距離 1 のときの位置に描く)
        component Coming: Item {
            id: come
            property int order: 0
            property int count: 1
            property int period: 1500
            x: root.vx; y: root.vy; width: 0; height: 0
            scale: 0
            SequentialAnimation {
                running: root.running
                ScaleAnimator { target: come; from: 0; to: 0; duration: Math.max(1, root.times.road - 200 + come.period * come.order / come.count) }
                ScaleAnimator { target: come; from: 1 / root.far; to: 1 / root.near; duration: come.period; loops: Animation.Infinite
                                easing.type: Easing.BezierSpline; easing.bezierCurve: root.comeCurve }
            }
        }
        Repeater {
            model: 12
            Coming {
                required property int index
                order: index; count: 12
                Pic { x: 110 * root.k; y: 170 * root.k; width: 110 * root.k; height: 134 * root.k; source: root.img + "night_dash.png" }
                Pic { x: -220 * root.k; y: 170 * root.k; width: 110 * root.k; height: 134 * root.k; source: root.img + "night_dash.png"; mirror: true }
            }
        }
        Repeater {
            model: 6
            Coming {
                required property int index
                order: index; count: 6
                Pic { x: 250 * root.k; y: -460 * root.k; width: 510 * root.k; height: 770 * root.k; source: root.img + "night_lamp.png" }
                Pic { x: -760 * root.k; y: -460 * root.k; width: 510 * root.k; height: 770 * root.k; source: root.img + "night_lamp.png"; mirror: true }
            }
        }
        Pic { id: dashImg; visible: false; source: root.img + "night_dash.png" }
        Pic { id: lampImg; visible: false; source: root.img + "night_lamp.png" }

        // ---- 前を走る車(右うしろから追い越して、前に入る) ----
        Item {
            id: carX
            width: root.width; height: root.height
            x: root.width * 1.2
            Item {
                id: carZ
                width: 345 * root.k; height: 240 * root.k
                x: root.vx - width / 2; y: root.vy + 205 * root.k - height * 0.70
                Pic {
                    id: carImg
                    width: parent.width; height: parent.height; source: root.img + "night_car.png"
                    SequentialAnimation {
                        running: root.running; loops: Animation.Infinite
                        YAnimator { target: carImg; from: 0; to: -1.6 * root.k; duration: 260; easing.type: Easing.InOutSine }
                        YAnimator { target: carImg; from: -1.6 * root.k; to: 0; duration: 260; easing.type: Easing.InOutSine }
                    }
                }
            }
        }
        ParallelAnimation {
            running: root.running
            SequentialAnimation { Wait { duration: root.times.car } XAnimator { target: carX; from: root.width * 1.2; to: 0; duration: root.shortVersion ? 900 : 1300; easing.type: Easing.OutCubic } }
            SequentialAnimation { Wait { duration: root.times.car } YAnimator { target: carX; from: root.height * 0.34; to: 0; duration: root.shortVersion ? 900 : 1300; easing.type: Easing.OutCubic } }
            SequentialAnimation { Wait { duration: root.times.car } ScaleAnimator { target: carZ; from: 3.2; to: 1; duration: root.shortVersion ? 900 : 1300; easing.type: Easing.OutCubic } }
        }
    }

    // ---- 文字だけのロゴ(地平線の方から、空へ) ----
    Item {
        id: wordBox
        width: Math.min(root.width * 0.70, root.height * 1.24); height: width * 300 / 1400
        x: (root.width - width) / 2; y: root.height * 0.20 - height / 2
        opacity: 0
        OpacityAnimator on opacity {
            running: root.running; from: 0; to: 1; duration: root.times.word + 700
            easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.word, 700)
        }
        SequentialAnimation {
            running: root.running
            ScaleAnimator { target: wordBox; from: 0.7; to: 0.7; duration: root.times.word }
            ScaleAnimator { target: wordBox; from: 0.7; to: 1; duration: 1100; easing.type: Easing.OutCubic }
        }
        Pic { id: word; anchors.fill: parent; source: root.img + "wordmark.png" }
    }

    // ---- 始まりのロゴ(地平線の 1 点へ遠ざかる) ----
    Item {
        id: firstBox
        width: root.width; height: root.height
        BootLogo {
            id: firstLogo
            SequentialAnimation {
                running: root.running
                Wait { duration: root.times.dot }
                ScaleAnimator { target: firstLogo; from: 1; to: 0; duration: 480; easing.type: Easing.InCubic }
            }
        }
        SequentialAnimation {
            running: root.running
            Wait { duration: root.times.dot }
            YAnimator { target: firstBox; from: 0; to: root.vy - root.height / 2; duration: 480; easing.type: Easing.InCubic }
        }
    }
}
