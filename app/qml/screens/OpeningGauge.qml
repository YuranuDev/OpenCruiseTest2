// オープニング「メーター」(キャラクターなし)。中央のロゴが 1 点に縮み、そこからメーターが灯って、針がいっぱいまで振れて戻る。
// メーターはうしろへ下がって暗くなり、手前に文字だけの「OpenCruise」が出て終わる。
//  - 背景はいつも黒(昼夜で変わらない)。画像は、この映像用に描いたもの(resources/images/opening/gauge_*.png ほか)
//  - 動きの作り方の決まりは OpeningBase
import QtQuick
import OpenCruise

OpeningBase {
    id: root
    sources: [face, needle, trail, hub, digitsImg, word, flare]
    // 場面の時刻(ms)。dot: ロゴが縮む / dial: メーターが灯る / sweep: 針が振れる(up かけて上がり、down かけて戻る)/ word: 文字
    readonly property var times: shortVersion ? { dot: 150, dial: 420, sweep: 600, up: 620, hold: 60, down: 520, word: 1600 }
                                              : { dot: 250, dial: 620, sweep: 900, up: 1050, hold: 150, down: 850, word: 2750 }
    readonly property real size: Math.round(height * 0.92)     // メーターの大きさ
    readonly property real a0: -135                            // 目盛りの 0 と 8 の角度
    readonly property real a1: 135
    // 針が割合 p の所を通る時刻(InOutCubic の逆算)。目盛りと数字は、針が通るときに灯す
    function passAt(p) {
        const u = p < 0.5 ? Math.cbrt(p / 4) : 1 - Math.cbrt((1 - p) / 4)
        return times.sweep + times.up * u
    }

    Item { id: clock }
    component Wait: ScaleAnimator { target: clock; from: 0; to: 1 }
    component Pic: Image { asynchronous: true; smooth: true; mipmap: true }

    // ---- 始まりのロゴ(縮んで光の点になる) ----
    BootLogo {
        id: firstLogo
        SequentialAnimation {
            running: root.running
            Wait { duration: root.times.dot }
            ScaleAnimator { target: firstLogo; from: 1; to: 0; duration: 300; easing.type: Easing.InBack }
        }
    }
    Pic {
        id: spark
        anchors.centerIn: parent
        width: root.width * 0.9; height: width * 120 / 900
        source: root.img + "flare.png"; scale: 0
        SequentialAnimation {
            running: root.running
            Wait { duration: root.times.dot + 250 }
            ScaleAnimator { target: spark; from: 0; to: 1; duration: 130; easing.type: Easing.OutQuad }
            ScaleAnimator { target: spark; from: 1; to: 0; duration: 330; easing.type: Easing.InQuad }
        }
    }

    // ---- メーター ----
    Item {
        id: dim                 // 文字が出るとき、うしろへ下がって暗くなる
        anchors.centerIn: parent
        width: root.size; height: root.size
        OpacityAnimator on opacity {
            running: root.running; from: 1; to: 0.26; duration: root.times.word + 500
            easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.word - 100, 600)
        }
        SequentialAnimation {
            running: root.running
            Wait { duration: root.times.word - 150 }
            ScaleAnimator { target: dim; from: 1; to: 1.5; duration: 900; easing.type: Easing.InOutCubic }
        }

        Item {
            id: dial
            anchors.fill: parent
            opacity: 0
            OpacityAnimator on opacity {
                running: root.running; from: 0; to: 1; duration: root.times.dial + 380
                easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.dial, 380)
            }
            SequentialAnimation {
                running: root.running
                ScaleAnimator { target: dial; from: 0.8; to: 0.8; duration: root.times.dial }
                ScaleAnimator { target: dial; from: 0.8; to: 1; duration: 520; easing.type: Easing.OutCubic }
            }
            // 文字盤・目盛り・針・中央の丸を、1 枚の絵にまとめる(layer)。まとめずに外側の dial・dim で薄くすると、
            // 透明度が部品ごとにかかって、中央の丸の下にある針が透けて見える。
            // layer を付けたものの opacity は動かさない(薄くするのは、外側の dial・dim)
            Item {
                id: body
                anchors.fill: parent
                layer.enabled: true
                layer.smooth: true
                layer.textureSize: Qt.size(Math.ceil(root.size * 1.5), Math.ceil(root.size * 1.5))   // 最後に 1.5 倍に広げても、ぼやけないように
                Pic { id: face; anchors.fill: parent; source: root.img + "gauge_face.png" }

                // 目盛り(5 つおきに太く長い。6.6 から先は赤)
                Repeater {
                    model: 41
                    Item {
                        id: tick
                        required property int index
                        readonly property bool major: index % 5 === 0
                        readonly property bool red: index >= 33
                        anchors.fill: parent
                        rotation: root.a0 + (root.a1 - root.a0) * index / 40
                        Rectangle {
                            id: mark
                            width: (tick.major ? 0.0105 : 0.005) * root.size; height: (tick.major ? 0.062 : 0.036) * root.size
                            x: (parent.width - width) / 2; y: root.size * 0.052
                            radius: width / 2; antialiasing: true
                            color: tick.red ? "#ff5548" : tick.major ? "#f2f6ff" : "#8fa3c8"
                            scale: 0
                            SequentialAnimation {
                                running: root.running
                                Wait { duration: root.passAt(tick.index / 40) }
                                ScaleAnimator { target: mark; from: 0; to: 1.5; duration: 90; easing.type: Easing.OutQuad }
                                ScaleAnimator { target: mark; from: 1.5; to: 1; duration: 220; easing.type: Easing.OutQuad }
                            }
                        }
                    }
                }
                // 数字(0〜8。1 枚の画像から切り出す)
                Pic { id: digitsImg; visible: false; source: root.img + "gauge_digits.png" }
                Repeater {
                    model: 9
                    Pic {
                        id: digit
                        required property int index
                        readonly property real rad: (root.a0 + (root.a1 - root.a0) * index / 8) * Math.PI / 180
                        source: root.img + "gauge_digits.png"
                        sourceClipRect: Qt.rect(index * 110, 0, 110, 110)
                        width: root.size * 0.105; height: width
                        x: root.size * (0.5 + 0.335 * Math.sin(rad)) - width / 2
                        y: root.size * (0.5 - 0.335 * Math.cos(rad)) - height / 2
                        scale: 0
                        SequentialAnimation {
                            running: root.running
                            Wait { duration: root.passAt(digit.index / 8) }
                            ScaleAnimator { target: digit; from: 0; to: 1; duration: 260; easing.type: Easing.OutBack }
                        }
                    }
                }
                // 針(光の尾は、上がっていく間だけ)
                Item {
                    id: hand
                    anchors.fill: parent
                    rotation: root.a0
                    SequentialAnimation {
                        running: root.running
                        Wait { duration: root.times.sweep }
                        RotationAnimator { target: hand; from: root.a0; to: root.a1; duration: root.times.up; easing.type: Easing.InOutCubic; direction: RotationAnimator.Numerical }
                        Wait { duration: root.times.hold }
                        RotationAnimator { target: hand; from: root.a1; to: root.a0 + 30; duration: root.times.down; easing.type: Easing.InOutCubic; direction: RotationAnimator.Numerical }
                        SequentialAnimation {       // アイドリングのように、わずかにゆれる
                            loops: Animation.Infinite
                            RotationAnimator { target: hand; from: root.a0 + 30; to: root.a0 + 31.5; duration: 420; easing.type: Easing.InOutSine; direction: RotationAnimator.Numerical }
                            RotationAnimator { target: hand; from: root.a0 + 31.5; to: root.a0 + 30; duration: 420; easing.type: Easing.InOutSine; direction: RotationAnimator.Numerical }
                        }
                    }
                    Item {
                        anchors.fill: parent
                        opacity: 0
                        OpacityAnimator on opacity {
                            running: root.running; from: 0; to: 1; duration: root.times.sweep + root.times.up * 0.35
                            easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.sweep + root.times.up * 0.1, root.times.up * 0.25)
                        }
                        Pic {
                            id: trail
                            anchors.fill: parent; source: root.img + "gauge_trail.png"
                            OpacityAnimator on opacity {
                                running: root.running; from: 1; to: 0; duration: root.times.sweep + root.times.up
                                easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.sweep + root.times.up * 0.62, root.times.up * 0.38)
                            }
                        }
                    }
                    Pic { id: needle; width: root.size * 0.1; height: root.size * 0.517; x: (parent.width - width) / 2; y: root.size * 0.022; source: root.img + "gauge_needle.png" }
                }
                Pic { id: hub; anchors.centerIn: parent; width: root.size * 0.17; height: width; source: root.img + "gauge_hub.png" }
            }
        }
    }

    // ---- 文字だけのロゴと、下の赤い線 ----
    Item {
        id: wordBox
        anchors.centerIn: parent
        width: Math.min(root.width * 0.74, root.height * 1.32); height: width * 300 / 1400
        opacity: 0
        OpacityAnimator on opacity {
            running: root.running; from: 0; to: 1; duration: root.times.word + 520
            easing.type: Easing.BezierSpline; easing.bezierCurve: root.lateCurve(root.times.word + 80, 440)
        }
        SequentialAnimation {
            running: root.running
            ScaleAnimator { target: wordBox; from: 0.82; to: 0.82; duration: root.times.word + 80 }
            ScaleAnimator { target: wordBox; from: 0.82; to: 1; duration: 750; easing.type: Easing.OutCubic }
        }
        Pic { id: word; anchors.fill: parent; source: root.img + "wordmark.png" }
        Rectangle {
            id: line
            anchors.horizontalCenter: parent.horizontalCenter; y: parent.height * 0.93
            width: parent.width * 0.62; height: Math.max(2, 3 * root.unit); radius: height / 2; color: "#ff4a3d"; scale: 0
            SequentialAnimation {
                running: root.running
                Wait { duration: root.times.word + 260 }
                ScaleAnimator { target: line; from: 0; to: 1; duration: 480; easing.type: Easing.OutCubic }
            }
        }
    }
    // 線の上を、光が左から右へ 1 回通る
    Item {
        id: flareMove
        width: root.width * 0.34; height: width * 120 / 900
        x: -width; y: wordBox.y + wordBox.height * 0.93 + line.height / 2 - height / 2
        Pic { id: flare; anchors.fill: parent; source: root.img + "flare.png" }
        SequentialAnimation {
            running: root.running
            Wait { duration: root.times.word + 420 }
            XAnimator { target: flareMove; from: -flareMove.width; to: root.width; duration: 1100; easing.type: Easing.InOutQuad }
        }
    }
}
